import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_native/src/core.dart';
import 'package:folio_native/src/workspace_file_commands.dart';
import 'package:leak_tracker/leak_tracker.dart' show forceGC;
import 'desktop_workflow.dart';

Future<List<WeakReference<Object>>> _roundTrip(
  DesktopWorkflow app,
  bool spreadsheet,
) async {
  await app.command(WorkspaceFileCommand.newTab);
  final screen = app.screen;
  await app.drive(() => screen.filesReady);
  if (spreadsheet) await app.drive(() => screen.switchMode(true));
  final references = [
    for (final part in <Object>[
      app.host.current,
      screen,
      screen.model,
      screen.editor,
      screen.sheetKey.currentState!,
      screen.model.snapshot,
    ])
      WeakReference(part),
  ];
  await app.command(WorkspaceFileCommand.closeTab);
  expect(screen.mounted, isFalse);
  expect(app.host.tabs, hasLength(1));
  return references;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(CoreBridge.initialize);

  testWidgets(
    'Closed editor trees are collectible with accessibility enabled',
    (tester) async {
      final app = DesktopWorkflow(tester);
      await app.start();
      expect(tester.binding.semanticsEnabled, isTrue);
      final refs = [
        ...await _roundTrip(app, false),
        ...await _roundTrip(app, true),
      ];
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => forceGC(fullGcCycles: 2, timeout: const Duration(seconds: 30)),
      );
      expect([
        for (final ref in refs)
          if (ref.target != null) ref.target.runtimeType,
      ], isEmpty);
      expect(app.host.current.id, 'main');
      expect(find.byKey(const Key('zoom-slider')), findsOneWidget);
    },
  );

  testWidgets(
    'Closing the first tab releases its data and protects its replacement and other files',
    (tester) async {
      final app = DesktopWorkflow(tester);
      await app.start();
      final first = app.host.current.model;
      app.type('Budget discussion');
      final saved = File('${app.root.path}/Report.docx');
      app.picked = saved.path;
      await app.command(WorkspaceFileCommand.save);
      final bytes = saved.readAsBytesSync();
      final originalId = first.workspace['id'];
      await app.command(WorkspaceFileCommand.newTab);
      final other = app.screen;
      await app.drive(() => other.filesReady);
      app.type('Keep this draft');
      await app.drive(other.flush);
      final recovery = File(other.model.recoveryPath);
      final kept = recovery.readAsBytesSync();
      await app.select(0);
      await app.command(WorkspaceFileCommand.closeTab);
      expect(app.host.tabs, hasLength(1));
      expect(app.screen, same(other));
      expect(first.snapshot, isEmpty);
      expect(File(first.recoveryPath).existsSync(), isTrue);
      expect(recovery.readAsBytesSync(), kept);
      expect(saved.readAsBytesSync(), bytes);
      expect(
        app.screen.editor.document.toPlainText(),
        startsWith('Keep this draft'),
      );
      expect(other.model.canUndo, isTrue);

      await app.command(WorkspaceFileCommand.newTab);
      final replacement = app.screen;
      await app.drive(() => replacement.filesReady);
      expect(app.host.current.id, 'main');
      expect(replacement.model.workspace['id'], isNot(originalId));
      expect(replacement.model.snapshot['blankWorkspace'], isTrue);
      app.type('Fresh');
      await app.drive(replacement.flush);
      await app.drive(first.core.close);
      await expectLater(
        first.core.call({'op': 'new', 'blank': true}),
        throwsStateError,
      );
      final current = await app.drive(
        () => replacement.model.core.call({'op': 'get'}),
      );
      expect(current['workspace'], replacement.model.workspace);
      expect(current['canUndo'], isTrue);
      expect(recovery.readAsBytesSync(), kept);
      expect(saved.readAsBytesSync(), bytes);
      await app.stop();
      await app.launch();
      expect(app.host.tabs, hasLength(2));
      expect(app.screen.editor.document.toPlainText(), startsWith('Fresh'));
      await app.select(0);
      expect(
        app.screen.editor.document.toPlainText(),
        startsWith('Keep this draft'),
      );
    },
  );
}
