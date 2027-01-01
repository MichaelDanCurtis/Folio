// D09.05–07. Run alone on disposable generated inputs. Flutter's test shell
// substitutes OS panels and test time. Timings are diagnostic, never a
// packaged first-paint, power-loss, VoiceOver or input latency measurement.
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_native/src/core.dart';
import 'package:folio_native/src/document_page_layout.dart';
import 'package:folio_native/src/workspace_file_commands.dart';
import 'desktop_fonts.dart';
import 'desktop_workflow.dart';

const _edit = 'Checked. ';
const _limit = Duration(minutes: 2);

String _hash(File file) => sha256.convert(file.readAsBytesSync()).toString();
int _rss() => ProcessInfo.currentRss;

Future<void> _fonts(WidgetTester tester) async {
  await tester.runAsync(() async {
    for (final (name, path) in [
      ('Arial', DesktopFonts.sans),
      ('Aptos', DesktopFonts.sans),
      ('.AppleSystemUIFont', DesktopFonts.system),
      ('Roboto', DesktopFonts.system),
      ('MaterialIcons', DesktopFonts.icons),
    ]) {
      await (FontLoader(name)..addFont(
            Future.value(ByteData.sublistView(File(path).readAsBytesSync())),
          ))
          .load();
    }
  });
}

Future<void> _check(DesktopWorkflow app, String kind, bool edited) async {
  final model = app.screen.model;
  if (kind == 'xlsx') {
    expect(app.screen.spreadsheet, isTrue);
    expect(model.sheets, hasLength(20));
    for (var i = 0; i < 20; i++) {
      final sheet = model.sheets[i];
      final values = model.snapshot['calculated'][sheet['id']];
      expect(sheet['name'], 'Sheet ${i + 1}');
      expect(sheet['cells'], hasLength(5000));
      final first = edited && i == 0 ? 4001 : 1;
      expect(sheet['cells']['A1'], '$first');
      expect(sheet['cells']['B1'], '=A1*2');
      expect(values['B1'], first * 2);
      expect(values['B2500'], 5000);
    }
  } else {
    expect(app.screen.spreadsheet, isFalse);
    final body = model.workspace['document']['content'] as List;
    expect(body.where((n) => n['type'] == 'table'), hasLength(50));
    expect(app.screen.editor.document.toPlainText().startsWith(_edit), edited);
    final preview = await app.drive(
      () => model.core.call({'op': 'documentPagePreview'}),
      timeout: _limit,
    );
    final layout = DocumentPageLayout.build(preview);
    try {
      expect(layout.converged, isTrue);
      expect(layout.pages, hasLength(50));
      for (var i = 0; i < 50; i++) {
        final text = layout.pages[i].visibleText.replaceAll(
          RegExp(r'\s+'),
          ' ',
        );
        final n = (i + 1).toString().padLeft(2, '0');
        expect(text, contains('Quarterly operations review $n'));
        expect(text, contains('Packaging'));
      }
    } finally {
      layout.dispose();
    }
  }
}

Future<Map<String, dynamic>> _cycle(
  DesktopWorkflow app,
  File input,
  String kind,
  Directory out,
  int cycle,
  bool verify,
) async {
  final output = File('${app.root.path}/${input.uri.pathSegments.last}');
  input.copySync(output.path);
  app.picked = output.path;
  final record = <String, dynamic>{
    'kind': kind,
    'cycle': cycle,
    'startRss': _rss(),
  };
  Future<void> time(String op, Future<void> Function() command) async {
    final watch = Stopwatch()..start();
    await app.drive(command, timeout: _limit);
    watch.stop();
    record['${op}Ms'] = watch.elapsedMicroseconds / 1000;
    record['${op}Rss'] = _rss();
  }

  await time(
    'open',
    () => app.screen.fileCommand(WorkspaceFileCommand.openInNewTab),
  );
  expect(app.host.tabs, hasLength(2));
  expect(app.screen.activeWorkingFile?.path, output.path);
  expect(app.host.current.hasChanges, isFalse);
  if (verify) await _check(app, kind, false);
  final screen = app.screen;
  await time('edit', () async {
    if (kind == 'docx') {
      app.type(_edit);
    } else {
      final grid = screen.sheetKey.currentState!;
      if (!await grid.select(0, 0)) throw StateError('Cannot select A1');
      grid.edit('4001');
    }
    await screen.flush();
  });
  expect(app.host.current.hasChanges, isTrue);
  await time('save', () => app.screen.fileCommand(WorkspaceFileCommand.save));
  expect(app.host.current.hasChanges, isFalse);
  expect(app.screen.activeWorkingFile?.fingerprint, _hash(output));
  expect(_hash(output), isNot(_hash(input)));
  final saved = File('${out.path}/Edited.$kind');
  if (verify) {
    await _check(app, kind, true);
    output.copySync(saved.path);
  } else {
    expect(
      _hash(output),
      _hash(saved),
      reason: 'Saved files differ between cycles.',
    );
  }
  record['savedBytes'] = output.lengthSync();
  record['savedSha256'] = _hash(output);
  await time(
    'close',
    () => app.screen.fileCommand(WorkspaceFileCommand.closeTab),
  );
  expect(app.host.tabs, hasLength(1));
  expect(app.host.current.hasChanges, isFalse);
  expect(app.host.current.model.snapshot['blankWorkspace'], true);
  output.deleteSync();
  record['closedRss'] = _rss();
  record['maxRss'] = ProcessInfo.maxRss;
  return record;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final folder = Platform.environment['FOLIO_FILE_WORKLOAD'];
  final output = Platform.environment['FOLIO_FILE_RESULTS'];
  final count = int.parse(Platform.environment['FOLIO_FILE_CYCLES'] ?? '20');
  final warm = int.parse(Platform.environment['FOLIO_FILE_WARMUP'] ?? '3');
  final enabled = folder != null;
  if (enabled) setUpAll(CoreBridge.initialize);
  testWidgets(
    'Open, edit, save and close the standard report and workbook in disposable tabs',
    (tester) async {
      expect(count, inInclusiveRange(1, 100));
      expect(warm, inInclusiveRange(1, 20));
      if (output == null) {
        fail('Set FOLIO_FILE_RESULTS to a fresh results directory.');
      }
      final source = Directory(folder!).absolute,
          out = Directory(output).absolute;
      expect(
        out.existsSync(),
        isFalse,
        reason: 'Use a fresh results directory.',
      );
      final inputs =
          jsonDecode(File('${source.path}/inputs.json').readAsStringSync())
              as Map;
      final files = <String, File>{
        'docx': File('${source.path}/Report.docx'),
        'xlsx': File('${source.path}/Budget.xlsx'),
      };
      for (final e in files.entries) {
        expect(_hash(e.value), inputs[e.key]['sha256']);
      }
      out.createSync(recursive: true);
      final log = File('${out.path}/records.jsonl');
      void emit(Map<String, dynamic> row) {
        final json = jsonEncode(row);
        log.writeAsStringSync('$json\n', mode: FileMode.append, flush: true);
        // ignore: avoid_print
        print('FILE_WORKLOAD $json');
      }

      await _fonts(tester);
      final app = DesktopWorkflow(tester);
      await app.start();
      final bridge = Platform.environment['FOLIO_CORE_PATH'];
      if (bridge == null) fail('Set FOLIO_CORE_PATH to the measured build.');
      emit({
        'schema': 1,
        'warmupPairs': warm,
        'pairs': count,
        'inputs': inputs,
        'os': Platform.operatingSystemVersion,
        'dart': Platform.version,
        'engineSha256': _hash(File(bridge)),
        'sansSha256': _hash(File(DesktopFonts.sans)),
        'systemSha256': _hash(File(DesktopFonts.system)),
        'blankRss': _rss(),
      });
      for (var i = 1 - warm; i <= count; i++) {
        for (final file in files.entries) {
          final record = await _cycle(
            app,
            file.value,
            file.key,
            out,
            i,
            i == 1 - warm,
          );
          emit(record);
        }
        // Give real background work a chance to release per-tab state.
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 250)),
        );
        await tester.pumpAndSettle();
        emit({'afterPair': i, 'rss': _rss(), 'peak': ProcessInfo.maxRss});
      }
      for (final e in files.entries) {
        expect(_hash(e.value), inputs[e.key]['sha256']);
        app.picked = '${out.path}/Edited.${e.key}';
        await app.drive(
          () => app.screen.fileCommand(WorkspaceFileCommand.openInNewTab),
          timeout: _limit,
        );
        expect(app.screen.activeWorkingFile?.path, app.picked);
        await _check(app, e.key, true);
        await app.drive(
          () => app.screen.fileCommand(WorkspaceFileCommand.closeTab),
          timeout: _limit,
        );
      }
      expect(await app.prepareQuit(), isTrue);
      await app.stop();
      emit({'verified': true, 'pairs': count});
    },
    skip: !enabled,
    timeout: const Timeout(Duration(hours: 2)),
    variant: TargetPlatformVariant({TargetPlatform.macOS}),
  );
}
