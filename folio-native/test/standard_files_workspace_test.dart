import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:folio_native/src/core.dart';
import 'package:folio_native/src/working_files.dart';
import 'package:folio_native/src/workspace_file_commands.dart';

import 'desktop_workflow.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(CoreBridge.initialize);

  testWidgets(
    'Save As, restart and conflict recovery without Apple bookmarks',
    (tester) async {
      final app = DesktopWorkflow(tester, desktopHost: DesktopHost.standard);
      await app.start();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <String>[];
      messenger.setMockMethodCallHandler(fileAccessChannel, (call) async {
        calls.add(call.method);
        throw StateError('Unexpected AppKit file access');
      });

      final original = File('${app.root.path}/Original.docx');
      final working = File('${app.root.path}/Edited.docx');
      final separate = File('${app.root.path}/Local.docx');
      app.type('April totals');
      app.picked = original.path;
      await app.command(WorkspaceFileCommand.save);
      final bytes = original.readAsBytesSync();
      expect(bytes, isNotEmpty);
      expect(app.screen.activeWorkingFile!.bookmark, isNull);
      app.type('Checked ');
      app.picked = working.path;
      await app.command(WorkspaceFileCommand.saveAs);
      expect(original.readAsBytesSync(), bytes);
      final edited = working.readAsBytesSync();
      expect(edited, isNot(bytes));
      app.type('Team ');
      app.picked = null;
      await app.command(WorkspaceFileCommand.save);
      expect(working.readAsBytesSync(), isNot(edited));
      expect(app.screen.activeWorkingFile!.path, working.path);

      await app.stop();
      await app.launch();
      expect(app.screen.activeWorkingFile!.path, working.path);
      expect(app.screen.activeWorkingFile!.bookmark, isNull);
      expect(app.screen.fileSaveStatus, startsWith('Saved ·'));
      // Another writer restored an earlier but valid document on disk.
      working.writeAsBytesSync(bytes, flush: true);
      app.type('Local ');
      Future<void> conflict(String choice) async {
        final done = Completer<void>();
        unawaited(
          app.screen
              .fileCommand(WorkspaceFileCommand.save)
              .then((_) => done.complete(), onError: done.completeError),
        );
        await app.until(
          () => find
              .text('This file changed outside Folio')
              .evaluate()
              .isNotEmpty,
        );
        await tester.tap(find.text(choice).last);
        await app.drive(() => done.future);
        expect(working.readAsBytesSync(), bytes);
        expect(original.readAsBytesSync(), bytes);
      }

      await conflict('Cancel');
      expect(app.screen.fileSaveStatus, startsWith('Changes saved locally'));
      expect(app.screen.activeWorkingFile!.path, working.path);
      app.picked = separate.path;
      await conflict('Save As…');
      expect(app.screen.activeWorkingFile!.path, separate.path);
      expect(app.screen.fileSaveStatus, startsWith('Saved ·'));
      expect(separate.readAsBytesSync(), isNot(bytes));

      await app.command(WorkspaceFileCommand.newWorkspace);
      app.picked = separate.path;
      await app.command(WorkspaceFileCommand.open);
      expect(
        app.screen.editor.document.toPlainText(),
        startsWith('Local Team Checked April totals'),
      );
      expect(app.screen.activeWorkingFile!.bookmark, isNull);
      expect(calls, isEmpty);
    },
  );
}
