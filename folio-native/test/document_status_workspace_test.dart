import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart' as q;
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_native/src/core.dart';
import 'package:folio_native/src/document_notes.dart';
import 'package:folio_native/src/document_page_index.dart';
import 'package:folio_native/src/document_status.dart';
import 'package:folio_native/src/document_view.dart';
import 'package:folio_native/src/workspace_file_commands.dart';

import 'desktop_workflow.dart';
import 'document_page_layout_test.dart' show paragraph, section, snapshot;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(CoreBridge.initialize);
  Finder key(String name) => find.byKey(Key(name));

  testWidgets(
    'navigate print pages by click and keyboard, validate and cancel without editing',
    (t) async {
      final app = DesktopWorkflow(t);
      await app.start();
      final source = File('test/fixtures/page-preview.docx');
      final saved = source.copySync('${app.root.path}/Pages.docx');
      app.picked = saved.path;
      await app.command(WorkspaceFileCommand.open);
      final screen = app.screen;
      final revision = screen.model.revision;
      final start = screen.editor.selection;
      final before = screen.editor.document.toDelta();
      final page = key('status-page');
      String pageLabel() => t
          .widget<Text>(find.descendant(of: page, matching: find.byType(Text)))
          .data!;
      await t.pump(const Duration(milliseconds: 700));
      await app.until(() => pageLabel() != 'Page …');
      expect(pageLabel(), startsWith('Page 1 of '));
      final total = int.parse(pageLabel().split(' ').last);
      expect(total, greaterThan(2));
      await t.tap(page);
      await t.pumpAndSettle();
      expect(find.text('Go to page'), findsOneWidget);
      final input = key('page-number-input');
      for (final value in ['0', '${total + 1}', '']) {
        await t.enterText(input, value);
        await t.pumpAndSettle();
        expect(find.text('Enter a number from 1 to $total.'), findsOneWidget);
        expect(t.widget<FilledButton>(key('page-go')).onPressed, isNull);
      }
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(input, findsNothing);
      expect(screen.editor.selection, start);

      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyG);
      await t.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await t.pumpAndSettle();
      expect(input, findsOneWidget);
      await t.enterText(input, '2');
      await t.pumpAndSettle();
      await t.testTextInput.receiveAction(TextInputAction.go);
      await t.pumpAndSettle();
      expect(input, findsNothing);
      expect(screen.editor.selection.isCollapsed, isTrue);
      expect(screen.editor.selection.start, greaterThan(0));
      expect(pageLabel(), 'Page 2 of $total');
      final second = screen.editor.selection;
      await t.tap(key('status-preview'));
      await app.until(() => key('page-preview-count').evaluate().isNotEmpty);
      expect(
        t.widget<Text>(key('page-preview-count')).data,
        'Page 2 of $total',
      );
      await t.tap(key('page-preview-close'));
      await t.pumpAndSettle();
      await t.tap(page);
      await t.pumpAndSettle();
      await t.enterText(input, '1');
      await t.pumpAndSettle();
      await t.tap(key('page-open-preview'));
      await app.until(() => key('page-preview-count').evaluate().isNotEmpty);
      expect(
        t.widget<Text>(key('page-preview-count')).data,
        'Page 1 of $total',
      );
      await t.tap(key('page-preview-close'));
      await t.pumpAndSettle();
      expect(screen.editor.selection, second);
      expect(screen.model.revision, revision);
      expect(screen.editor.document.toDelta(), before);
      expect(saved.readAsBytesSync(), source.readAsBytesSync());
    },
  );

  testWidgets(
    'select and count, switch views, zoom, show marks and keep proofing language after restart',
    (t) async {
      final app = DesktopWorkflow(t);
      await app.start();
      final screen = app.screen;
      app.type('The first pair and two more.');
      await app.drive(screen.flush);
      final before = screen.editor.document.toDelta();
      final revision = screen.model.revision;
      const selection = TextSelection(baseOffset: 14, extentOffset: 4);
      screen.editor.updateSelection(selection, q.ChangeSource.local);
      await t.pumpAndSettle();
      expect(find.text('2 of 6 words'), findsOneWidget);
      await t.tap(key('status-word-count'));
      await app.until(() => key('word-count-words').evaluate().isNotEmpty);
      expect(t.widget<Text>(key('word-count-words')).data, '2');
      expect(key('word-count-include-notes'), findsNothing);
      await t.tap(key('word-count-close'));
      await t.pumpAndSettle();
      bool draft() => t.widget<DocumentView>(find.byType(DocumentView)).draft;
      expect(draft(), isFalse);
      await t.tap(key('status-draft'));
      await t.pumpAndSettle();
      expect(draft(), isTrue);
      expect(screen.editor.selection, selection);
      await t.tap(key('zoom-in'));
      await t.pumpAndSettle();
      expect(screen.documentZoom.value, 125);
      expect(draft(), isTrue);
      await t.tap(key('document-formatting-marks'));
      await t.pumpAndSettle();
      expect(key('formatting-marks'), findsOneWidget);
      await t.tap(key('zoom-percent'));
      await t.pumpAndSettle();
      await t.tap(key('zoom-page-width'));
      await t.pumpAndSettle();
      expect(draft(), isFalse);
      expect(screen.editor.selection, selection);
      await t.tap(key('status-language'));
      await t.pumpAndSettle();
      await t.tap(key('proofing-en-GB'));
      await app.until(() => screen.proofreading.language == 'en-GB');
      await app.drive(screen.flush);
      expect(find.text('en-GB'), findsOneWidget);
      expect(screen.editor.selection, selection);
      expect(screen.editor.document.toDelta(), before);
      expect(screen.model.revision, revision);
      await app.stop();
      await app.launch();
      await app.until(() => app.screen.proofreading.language == 'en-GB');
      expect(find.text('en-GB'), findsOneWidget);
      expect(app.screen.editor.document.toDelta(), before);
    },
  );

  testWidgets(
    'Word Count includes a newly typed note before export and follows Undo',
    (t) async {
      final app = DesktopWorkflow(t);
      await app.start();
      final screen = app.screen;
      app.type('Body text');
      await app.drive(screen.flush);
      screen.editor.replaceText(
        9,
        0,
        q.Embeddable(
          'folioNote',
          jsonEncode(newNote('footnote', 'Two more\nOne')),
        ),
        const TextSelection.collapsed(offset: 10),
      );
      await app.drive(screen.flush);
      Future<void> openCount() async {
        await t.tap(key('status-word-count'));
        await app.until(() => key('word-count-words').evaluate().isNotEmpty);
      }

      String words() => t.widget<Text>(key('word-count-words')).data!;
      final revision = screen.model.revision;
      expect(find.text('2 words'), findsOneWidget);
      await openCount();
      expect(words(), '5');
      expect(t.widget<Text>(key('word-count-paragraphs')).data, '3');
      await t.tap(key('word-count-include-notes'));
      await t.pumpAndSettle();
      expect(words(), '2');
      await t.tap(key('word-count-close'));
      await t.pumpAndSettle();
      expect(screen.model.revision, revision);
      await app.drive(() => screen.history(false));
      await openCount();
      expect(words(), '2');
      await t.tap(key('word-count-close'));
      await t.pumpAndSettle();
    },
  );

  testWidgets(
    'old page reads never replace a new revision or open above another dialog',
    (t) async {
      final editor = q.QuillController.basic();
      addTearDown(editor.dispose);
      final pending = <Completer<DocumentPageIndex?>>[];
      final jumps = <int>[];
      final previews = <int>[];
      final input = snapshot([paragraph('One')], [section(0, 0)]);
      final index = DocumentPageIndex.build(input, input['document']);
      Widget build(int version, {bool active = true}) => MaterialApp(
        home: Scaffold(
          bottomNavigationBar: SizedBox(
            height: 32,
            child: DocumentStatus(
              editor: editor,
              version: version,
              active: active,
              draft: false,
              words: 1,
              revision: version,
              language: 'en-US',
              readPages: (_) {
                final c = Completer<DocumentPageIndex?>();
                pending.add(c);
                return c.future;
              },
              onLanguage: (_) {},
              onDraft: (_) {},
              onJump: jumps.add,
              onPreview: previews.add,
              onCount: () {},
              zoom: const SizedBox(width: 110),
            ),
          ),
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => const AlertDialog(title: Text('Other dialog')),
              ),
              child: const Text('Other'),
            ),
          ),
        ),
      );
      await t.pumpWidget(build(1));
      await t.pump(const Duration(milliseconds: 400));
      expect(pending, isEmpty);
      await t.pump(const Duration(milliseconds: 300));
      expect(pending, hasLength(1));
      await t.pumpWidget(build(2));
      await t.pump(const Duration(seconds: 1));
      expect(pending, hasLength(2));
      pending[1].complete(index);
      await t.pumpAndSettle();
      pending[0].complete(null);
      await t.pumpAndSettle();
      expect(find.text('Page 1 of 1'), findsOneWidget);
      editor.updateSelection(
        const TextSelection.collapsed(offset: 0),
        q.ChangeSource.local,
      );
      await t.pump(const Duration(seconds: 1));
      expect(pending, hasLength(2));
      await t.pumpWidget(build(3));
      await t.tap(key('status-page'));
      await t.tap(find.text('Other'));
      await t.pumpAndSettle();
      pending.last.complete(index);
      await t.pumpAndSettle();
      expect(find.text('Go to page'), findsNothing);
      expect(find.text('Other dialog'), findsOneWidget);
      expect(previews, isEmpty);
      expect(jumps, isEmpty);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      await t.pumpWidget(build(4, active: false));
      await t.pump(const Duration(seconds: 1));
      expect(pending, hasLength(3));
      await t.pumpWidget(const SizedBox.shrink());
    },
  );
}
