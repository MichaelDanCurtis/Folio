import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_native/src/core.dart';
import 'package:folio_native/src/working_files.dart';
import 'package:folio_native/src/workspace_file_commands.dart';
import 'desktop_workflow.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(CoreBridge.initialize);

  testWidgets(
    'add a sheet from the tabs, undo, redo and reopen the named sheet',
    (tester) async {
      final app = DesktopWorkflow(tester);
      await app.start();
      final screen = app.screen;
      final model = screen.model;
      await app.drive(() => screen.switchMode(true));
      await app.cell('A1', 'Original');
      final first = screen.sheetId;
      final revision = model.revision;
      final add = find.byTooltip('Add sheet');
      await tester.tap(add);
      await app.until(() => screen.sheetId != first);
      expect(model.revision, revision + 1);
      expect(model.sheets.map((s) => s['name']), ['Sheet 1', 'Sheet 2']);
      expect(model.sheets.last['cells'], isEmpty);
      final second = screen.sheetId;
      expect(second, model.sheets.last['id']);
      await app.drive(() => screen.history(false));
      expect(model.sheets, hasLength(1));
      expect(screen.sheetId, first);
      expect(model.sheets.first['cells']['A1'], 'Original');
      await app.drive(() => screen.history(true));
      expect(model.sheets.last['id'], second);
      await tester.tap(find.byKey(ValueKey('sheet-tab-$second')));
      await app.until(() => screen.sheetId == second);
      await app.cell('A1', 'New sheet');
      final path = '${app.root.path}/Two.xlsx';
      app.picked = path;
      await app.command(WorkspaceFileCommand.saveAs);
      await app.command(WorkspaceFileCommand.closeTab);
      app.picked = path;
      await app.command(WorkspaceFileCommand.open);
      final reopened = app.screen.model;
      expect(reopened.sheets.map((s) => s['name']), ['Sheet 1', 'Sheet 2']);
      expect(reopened.sheets.map((s) => s['cells']['A1']), [
        'Original',
        'New sheet',
      ]);
      expect(app.screen.activeWorkingFile?.kind, WorkingFileKind.xlsx);
      expect(await app.drive(app.host.prepareCloseAll), isTrue);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'export calculated values from the selected sheet without marking it saved',
    (tester) async {
      final app = DesktopWorkflow(tester);
      await app.start();
      final screen = app.screen;
      final model = screen.model;
      await app.drive(() => screen.switchMode(true));
      await app.cell('A1', 'Other sheet');
      await tester.tap(find.byTooltip('Add sheet'));
      await app.until(
        () =>
            model.sheets.length == 2 &&
            screen.sheetId == model.sheets.last['id'],
      );
      await app.drive(
        () => model.mutate({
          'op': 'cells',
          'cells': [
            for (final entry in {
              'A1': 'Café, "Q1"',
              'B1': '=TRUE()',
              'C1': '=10+5',
              'A2': '大阪;Q2',
              'B2': '=FALSE()',
              'C2': '-8',
              'D2': '@handle',
            }.entries)
              {
                'sheetId': screen.sheetId,
                'address': entry.key,
                'value': entry.value,
              },
          ],
        }),
      );
      await app.drive(screen.flush);
      final revision = model.revision;
      final file = screen.activeWorkingFile;
      expect(app.host.current.hasChanges, isTrue);
      final dir = app.root.path;
      Future<void> run({
        String? separator,
        bool cancel = false,
        bool raw = false,
      }) async {
        final operation = screen.fileCommand(WorkspaceFileCommand.exportCsv);
        await app.until(
          () => find.byKey(const Key('export-delimited')).evaluate().isNotEmpty,
        );
        expect(
          find.textContaining('including hidden and filtered rows'),
          findsOneWidget,
        );
        if (separator != null) {
          await tester.tap(find.byKey(const Key('csv-delimiter')));
          await tester.pumpAndSettle();
          await tester.tap(find.text(separator).last);
          await tester.pumpAndSettle();
        }
        if (raw) {
          await tester.tap(find.byKey(const Key('csv-encoding')));
          await tester.tap(find.byKey(const Key('csv-text')));
          await tester.pumpAndSettle();
          expect(find.textContaining('untrusted text'), findsOneWidget);
        }
        final button = cancel
            ? find.text('Cancel')
            : find.byKey(const Key('export-delimited'));
        await tester.ensureVisible(button);
        await tester.tap(button);
        await app.drive(() => operation);
        expect(model.revision, revision);
        expect(screen.activeWorkingFile, same(file));
        expect(app.host.current.hasChanges, isTrue);
      }

      app.picked = '$dir/Cancelled.csv';
      await run(cancel: true);
      expect(File(app.picked!).existsSync(), isFalse);
      app.picked = null;
      await run();
      app.picked = '$dir/Amounts.csv';
      await run();
      final bytes = File(app.picked!).readAsBytesSync();
      expect(bytes.take(3), [239, 187, 191]);
      expect(
        utf8.decode(bytes),
        '"Café, ""Q1""",TRUE,15,\r\n大阪;Q2,FALSE,-8,\'@handle',
      );
      app.picked = '$dir/Tab';
      await run(separator: 'Tab (.tsv)', raw: true);
      expect(
        utf8.decode(File('$dir/Tab.tsv').readAsBytesSync()),
        '"Café, ""Q1"""\tTRUE\t15\t\r\n大阪;Q2\tFALSE\t-8\t@handle',
      );
      expect(File('$dir/Tab.tsv').readAsBytesSync().first, isNot(239));
      app.picked = '$dir/Euro.csv';
      await run(separator: 'Semicolon (.csv)');
      expect(
        File(app.picked!).readAsStringSync(),
        contains('"大阪;Q2";FALSE;-8;'),
      );
      // Export is not a workbook edit. Undo still targets the cell batch.
      await app.drive(() => screen.history(false));
      expect(model.sheets.last['cells'], isEmpty);
      expect(model.sheets.first['cells']['A1'], 'Other sheet');
      await app.drive(screen.flush);
      final output = Platform.environment['FOLIO_CSV_OUTPUT'];
      if (output != null && output.isNotEmpty) {
        expect(Directory(output).existsSync(), isFalse);
        Directory(output).createSync(recursive: true);
        for (final name in ['Amounts.csv', 'Euro.csv', 'Tab.tsv']) {
          File('$dir/$name').copySync('$output/$name');
        }
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}
