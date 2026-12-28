import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart' as q;
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_native/src/core.dart';
import 'package:folio_native/src/document_codec.dart';
import 'package:folio_native/src/proofreading.dart';
import 'package:folio_native/src/workspace_file_commands.dart';
import 'desktop_workflow.dart';
import 'proofreading_test.dart' show editorFor, resultFor;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(CoreBridge.initialize);

  testWidgets(
    'the caret paragraph is ready before the rest and Ignore once survives the scan',
    (tester) async {
      final editor = editorFor('We recieved it.\nI recieved it.');
      final plain = editor.document.toPlainText();
      final last = plain.lastIndexOf('recieved');
      editor.updateSelection(
        TextSelection.collapsed(offset: last + 2),
        q.ChangeSource.local,
      );
      final calls = <String>[];
      final slow = Completer<Map<String, dynamic>>();
      final controller = ProofreadingController(
        editor,
        check: (r) async {
          final text = r['text'] as String;
          calls.add(text);
          if (text.startsWith('We')) return slow.future;
          return resultFor(text);
        },
      );
      addTearDown(editor.dispose);
      addTearDown(controller.dispose);
      await tester.pump(const Duration(milliseconds: 200));
      expect(calls, ['I recieved it.', 'We recieved it.']);
      expect(controller.busy, isTrue);
      expect(controller.issues.single.start, last);
      expect(controller.isCurrent(), isTrue);
      controller.ignore(controller.issues.single);
      slow.complete(resultFor('We recieved it.'));
      await tester.pump();
      expect(controller.busy, isFalse);
      expect(controller.issues.single.start, 3);
      await controller.configure(language: 'en-GB');
      await controller.checkNow();
      expect(
        calls,
        hasLength(4),
        reason: 'The new dialect must not reuse the US cache.',
      );
      expect(controller.issues.map((i) => i.start), [3, last]);
      expect(
        controller.atSelection(
          TextSelection(baseOffset: 0, extentOffset: last + 8),
        ),
        isNull,
      );
    },
  );

  test(
    'proofread at the end of a long document beyond the background boundary',
    () async {
      final editor = editorFor('${'x' * 100100}\nWe recieved it.');
      final last = editor.document.toPlainText().lastIndexOf('recieved');
      final controller = ProofreadingController(
        editor,
        check: (r) async => resultFor(r['text']),
      );
      addTearDown(editor.dispose);
      addTearDown(controller.dispose);
      await controller.checkNow();
      expect(controller.partial, isTrue);
      expect(controller.issues, isEmpty);
      editor.updateSelection(
        TextSelection.collapsed(offset: last + 3),
        q.ChangeSource.local,
      );
      expect(controller.busy, isTrue);
      await controller.checkNow();
      expect(controller.issues.single.start, last);
      controller.ignore(controller.issues.single);
      editor.updateSelection(
        TextSelection.collapsed(offset: last + 4),
        q.ChangeSource.local,
      );
      expect(controller.busy, isFalse);
      expect(controller.issues, isEmpty);
    },
    timeout: const Timeout(Duration(seconds: 8)),
  );

  test(
    'hide addresses, links and adjacent code lines at exact UTF-16 offsets',
    () {
      const email = 'first.last+inbox@sub.example.com';
      final editor = editorFor(
        '😀 <$email> We recieved.\ncode one\ncode two\nwww.site.org tail',
      );
      addTearDown(editor.dispose);
      final plain = editor.document.toPlainText();
      final code = plain.indexOf('code one');
      editor.formatText(
        code,
        'code one\ncode two'.length,
        q.Attribute.codeBlock,
      );
      final masked = ProofreadingController.checkableText(editor.document);
      expect(masked.length, plain.length);
      expect(masked.contains('code'), isFalse);
      expect(masked.contains('@'), isFalse);
      expect(masked.contains('www'), isFalse);
      expect(masked.indexOf('tail'), plain.indexOf('tail'));
      expect(masked.indexOf('recieved'), plain.indexOf('recieved'));
      expect(masked.split('\n').length, plain.split('\n').length);
    },
  );

  test(
    'shared dictionary serializes writes from different tabs and retains the old file on failure',
    () async {
      final dir = await Directory.systemTemp.createTemp('folio-shared-words-');
      addTearDown(() => dir.delete(recursive: true));
      final path = '${dir.path}/words.json';
      final saved = File(path)
        ..writeAsStringSync('{"words":["FirstWord"],"language":"en-CA"}');
      final shared = ProofreadingSettings(path);
      addTearDown(shared.dispose);
      await Future.wait([
        shared.update(learn: 'Folio'),
        shared.update(learn: 'SheetName'),
        shared.update(style: true),
      ]);
      expect(shared.language, 'en-CA');
      expect(
        shared.words,
        unorderedEquals(['firstword', 'folio', 'sheetname']),
      );
      final good = saved.readAsBytesSync();
      final obstruction = Directory('$path.tmp')..createSync();
      await expectLater(
        shared.update(learn: 'Uncommitted'),
        throwsA(isA<FileSystemException>()),
      );
      expect(saved.readAsBytesSync(), good);
      expect(shared.words, isNot(contains('uncommitted')));
      obstruction.deleteSync();
      await shared.update(forget: 'FIRSTWORD');
      expect(jsonDecode(saved.readAsStringSync())['words'], [
        'folio',
        'sheetname',
      ]);
      final invalid = File('${dir.path}/broken.json')
        ..writeAsStringSync('invalid');
      final blocked = ProofreadingSettings(invalid.path);
      addTearDown(blocked.dispose);
      await expectLater(blocked.update(learn: 'replacement'), throwsStateError);
      expect(invalid.readAsStringSync(), 'invalid');
    },
  );

  testWidgets(
    'F7 and Shift+F10 expose keyboard corrections without changing a word on Escape',
    (tester) async {
      final app = DesktopWorkflow(tester);
      await app.start();
      final screen = app.screen;
      app.type('We recieved it.');
      screen.editor.updateSelection(
        const TextSelection.collapsed(offset: 7),
        q.ChangeSource.local,
      );
      await app.drive(screen.flush);
      await app.checkWriting(app.screen.proofreading);
      final before = screen.model.workspace['document'];
      await tester.sendKeyEvent(LogicalKeyboardKey.f7);
      await tester.pump();
      // Flutter's usual popup reveals one command at a time. The last
      // spelling command must already be visible in the first menu frame.
      final menu = find.byKey(const Key('keyboard-correction-0'));
      expect(menu, findsOneWidget);
      final route = ModalRoute.of(tester.element(menu))!;
      expect(route.animation!.value, 1);
      expect(find.text('Spelling & grammar').hitTestable(), findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.text('received'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('received'), findsNothing);
      expect(screen.model.workspace['document'], before);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.f10);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
      final choices = screen.proofreading.issues
          .firstWhere((i) => i.text == 'recieved')
          .suggestions;
      final index = choices.indexOf('received');
      expect(index, greaterThanOrEqualTo(0));
      for (var i = 0; i <= index; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      await app.drive(screen.flush);
      expect(nodeText(screen.model.workspace['document']), 'We received it.');
      await app.drive(() => screen.history(false));
      expect(screen.model.workspace['document'], before);
      await app.drive(screen.flush);
    },
    variant: TargetPlatformVariant({TargetPlatform.macOS}),
  );

  testWidgets(
    'add to dictionary, undo and restart share words without editing either file',
    (tester) async {
      final app = DesktopWorkflow(tester);
      await app.start();
      app.type('We recieved mail.');
      await app.drive(app.screen.flush);
      final first = app.screen;
      final before = first.model.revision;
      await app.command(WorkspaceFileCommand.newTab);
      final second = app.screen;
      app.type('They recieved mail.');
      await app.drive(second.flush);
      final secondRev = second.model.revision;
      await app.checkWriting(app.screen.proofreading);
      final raw = tester.state<q.QuillRawEditorState>(
        find.byType(q.QuillRawEditor),
      );
      final rect = raw.renderEditor.getLocalRectForCaret(
        const TextPosition(offset: 8),
      );
      await tester.tapAt(
        raw.renderEditor.localToGlobal(rect.center),
        buttons: kSecondaryMouseButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      final learn = find.text('Add to dictionary');
      final divider = find.byKey(const Key('proofreading-menu-divider'));
      expect(
        tester.getRect(learn).bottom,
        lessThan(tester.getRect(divider).top),
      );
      await tester.tap(learn, kind: PointerDeviceKind.mouse);
      await app.until(() => first.proofreading.words.contains('recieved'));
      expect(second.proofreading.words, contains('recieved'));
      await app.checkWriting(app.screen.proofreading);
      expect(
        second.proofreading.issues.map((i) => i.text),
        isNot(contains('recieved')),
      );
      await tester.tap(
        find.descendant(of: find.byType(SnackBar), matching: find.text('Undo')),
      );
      await app.until(() => !first.proofreading.words.contains('recieved'));
      await app.checkWriting(app.screen.proofreading);
      expect(
        second.proofreading.issues.map((i) => i.text),
        contains('recieved'),
      );
      await app.drive(
        () => Future.wait([
          first.proofreading.learn('Folio'),
          second.proofreading.learn('Quill'),
        ]),
      );
      expect(first.model.revision, before);
      expect(second.model.revision, secondRev);
      await app.drive(first.flush);
      await app.drive(second.flush);
      await app.stop();
      await app.launch();
      await app.drive(app.screen.proofreading.flushSettings);
      expect(
        app.screen.proofreading.words,
        unorderedEquals(['folio', 'quill']),
      );
      await app.select(0);
      expect(
        app.screen.proofreading.words,
        unorderedEquals(['folio', 'quill']),
      );
    },
    variant: TargetPlatformVariant({TargetPlatform.macOS}),
  );
}
