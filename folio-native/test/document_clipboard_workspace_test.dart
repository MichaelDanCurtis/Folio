// ignore_for_file: experimental_member_use
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_quill/flutter_quill.dart' as q;
import 'package:folio_native/src/core.dart';
import 'package:folio_native/src/document_clipboard.dart';
import 'package:folio_native/src/document_codec.dart';
import 'package:folio_native/src/document_tables.dart';
import 'package:folio_native/src/sheet_clipboard.dart';

import 'desktop_workflow.dart';
import 'document_pictures_render_test.dart' show sample;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(CoreBridge.initialize);
  final mac = TargetPlatformVariant({TargetPlatform.macOS});
  Map<String, dynamic>? item;
  var count = 0;
  var fail = false;
  Completer<void>? block;
  var calls = <String>[];
  Future<DesktopWorkflow> start(WidgetTester t) async {
    item = null;
    count = 0;
    fail = false;
    block = null;
    calls = [];
    final app = DesktopWorkflow(t, documentClipboard: DocumentClipboard());
    await app.start();
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(DocumentClipboard.channel, (call) async {
      calls.add(call.method);
      final input = call.arguments;
      if (block != null) await block!.future;
      if (fail) {
        throw PlatformException(
          code: 'clipboard',
          message: 'Clipboard is busy.',
        );
      }
      if (call.method == 'writeDocument') {
        item = {...Map<String, dynamic>.from(input), 'generation': ++count};
        return count;
      }
      if (call.method == 'readDocument') {
        if (input['plain'] == true) return {'text': item?['text']};
        return item;
      }
      if (call.method == 'read') return item;
      throw MissingPluginException();
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(DocumentClipboard.channel, null),
    );
    app.screen.documentKey.currentState!.requestEditorFocus();
    await t.pumpAndSettle();
    return app;
  }

  void select(q.QuillController editor, int start, int end) =>
      editor.updateSelection(
        TextSelection(baseOffset: start, extentOffset: end),
        q.ChangeSource.local,
      );

  Future<void> shortcut(
    WidgetTester t,
    LogicalKeyboardKey key, {
    bool shift = false,
  }) async {
    await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    if (shift) await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyEvent(key);
    if (shift) await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await t.pumpAndSettle();
  }

  testWidgets(
    'private picture copy, Undo before Paste, external image and bad input',
    (t) async {
      final app = await start(t);
      final s = app.screen;
      final e = s.editor as FolioDocumentController;
      final png = (await t.runAsync(() => sample(const Color(0xff005ca1))))!;
      app.type('North South');
      await app.drive(s.flush);
      final initial = s.model.revision;
      select(e, 6, 11);
      item = {
        'picture': Uint8List.fromList([1, 2, 3]),
        'generation': ++count,
      };
      expect(await app.drive(e.clipboardPaste), false);
      await app.drive(s.flush);
      expect(s.model.revision, initial);
      expect(e.document.toPlainText(), 'North South\n');
      expect(e.selection, const TextSelection(baseOffset: 6, extentOffset: 11));
      item = {'picture': png, 'generation': ++count};
      expect(await app.drive(e.clipboardPaste), true);
      await app.drive(s.flush);
      expect(s.model.revision, initial + 1);
      expect(e.document.toPlainText(), 'North \uFFFC\n');
      final attrs =
          s.model.workspace['document']['content'][0]['content'][1]['attrs'];
      expect(attrs['width'], 4);
      expect(attrs['height'], 2);
      select(e, 6, 7);
      expect(e.clipboardSelection(true), true);
      await app.drive(() => e.clipboardReady);
      expect(item!['picture'], png);
      expect(item!['text'], '[Image]');
      expect(item!['html'], isNot(contains('word/media')));
      await app.drive(() => s.history(false));
      await app.drive(s.flush);
      expect(e.document.toPlainText(), 'North South\n');
      select(e, 5, 5);
      expect(await app.drive(e.clipboardPaste), true);
      await app.drive(s.flush);
      expect(e.document.toPlainText(), 'North\uFFFC South\n');
      final stored = await app.drive(
        () => s.model.core.call({'op': 'documentImage', 'src': attrs['src']}),
      );
      expect(base64Decode(stored['base64']), png);
      select(e, 5, 6);
      expect(e.clipboardSelection(true), true);
      await app.drive(() => e.clipboardReady);
      select(e, 6, 6);
      expect(await app.drive(e.clipboardPaste), true);
      await app.drive(s.flush);
      expect(e.document.toPlainText(), 'North\uFFFC\uFFFC South\n');
      await app.drive(() => s.history(false));
      expect(e.document.toPlainText(), 'North\uFFFC South\n');
      await app.drive(() => s.history(false));
      await app.drive(s.flush);
      expect(e.document.toPlainText(), 'North South\n');
    },
    variant: mac,
  );

  testWidgets(
    'A caret offers adjacent paste commands and no nonfunctional Cut or Copy',
    (t) async {
      final app = await start(t);
      app.type('April');
      await app.drive(app.screen.flush);
      final raw = t.state<q.QuillRawEditorState>(find.byType(q.QuillRawEditor));
      final rect = raw.renderEditor.getLocalRectForCaret(
        const TextPosition(offset: 2),
      );
      await t.tapAt(
        raw.renderEditor.localToGlobal(rect.center),
        buttons: kSecondaryMouseButton,
        kind: PointerDeviceKind.mouse,
      );
      await t.pumpAndSettle();
      expect(app.screen.editor.selection.isCollapsed, isTrue);
      expect(find.text('Cut'), findsNothing);
      expect(find.text('Copy'), findsNothing);
      final paste = find.text('Paste'),
          plain = find.text('Paste as Plain Text');
      expect(paste, findsOneWidget);
      expect(plain, findsOneWidget);
      final distance = t.getCenter(plain).dy - t.getCenter(paste).dy;
      expect(distance, inInclusiveRange(12, 36));
      item = {'text': ' edit', 'html': '<strong>other</strong>'};
      await t.tap(plain, kind: PointerDeviceKind.mouse);
      await t.pumpAndSettle();
      await app.drive(app.screen.flush);
      expect(calls, ['readDocument']);
      expect(app.screen.editor.document.toPlainText(), contains(' edit'));
    },
    variant: mac,
  );

  testWidgets(
    'Copying the last heading carries its style to a whole line only',
    (t) async {
      final app = await start(t);
      final screen = app.screen,
          editor = screen.editor as FolioDocumentController;
      app.type('Body\n\nApril');
      editor.formatText(6, 0, q.Attribute.h2);
      await app.drive(screen.flush);
      select(editor, 6, 11);
      await shortcut(t, LogicalKeyboardKey.keyC);
      expect(item!['text'], 'April');
      expect(item!['html'], contains('<h2>April</h2>'));
      select(editor, 5, 5);
      await shortcut(t, LogicalKeyboardKey.keyV);
      await app.drive(screen.flush);
      final nodes = screen.model.workspace['document']['content'] as List;
      expect(nodes.map((n) => n['type']), ['paragraph', 'heading', 'heading']);
      expect(nodes[1]['attrs']['level'], 2);
      expect(editor.document.toPlainText(), 'Body\nApril\nApril\n');
      select(editor, 4, 4);
      await shortcut(t, LogicalKeyboardKey.keyV);
      await app.drive(screen.flush);
      expect(editor.document.toPlainText(), 'BodyApril\nApril\nApril\n');
      expect(
        screen.model.workspace['document']['content'][0]['type'],
        'paragraph',
      );
      select(editor, 16, 20);
      await shortcut(t, LogicalKeyboardKey.keyC);
      expect(item!['text'], 'Apri');
      expect(item!['html'], isNot(contains('<h2')));
      select(editor, 17, 21);
      await shortcut(t, LogicalKeyboardKey.keyC);
      expect(item!['text'], 'pril');
      expect(item!['html'], isNot(contains('<h2')));
    },
    variant: mac,
  );

  testWidgets(
    'Command X waits for the board, Command V restores rich text, Undo and Redo keep both edits',
    (t) async {
      final app = await start(t);
      final screen = app.screen,
          editor = screen.editor as FolioDocumentController;
      app.type('April 🧭 and May');
      editor.formatText(0, 5, q.Attribute.bold);
      await app.drive(screen.flush);
      final before = jsonEncode(screen.model.workspace['document']);
      select(editor, 8, 0);
      await t.pumpAndSettle();
      await shortcut(t, LogicalKeyboardKey.keyX);
      await app.drive(screen.flush);
      expect(calls, ['writeDocument']);
      expect(item!['text'], 'April 🧭');
      expect(item!['html'], contains('<strong>April</strong>'));
      expect(item!['token'], isNotEmpty);
      expect(jsonEncode(item!), isNot(contains('May')));
      expect(editor.document.toPlainText(), ' and May\n');
      expect(editor.selection.baseOffset, 0);
      await shortcut(t, LogicalKeyboardKey.keyV);
      await app.drive(screen.flush);
      expect(jsonEncode(screen.model.workspace['document']), before);
      await app.drive(() => screen.history(false));
      expect(editor.document.toPlainText(), ' and May\n');
      await app.drive(() => screen.history(true));
      expect(jsonEncode(screen.model.workspace['document']), before);
      await app.drive(screen.flush);
      expect(t.takeException(), isNull);
    },
    variant: mac,
  );

  testWidgets(
    'Clipboard failures, changed targets and read-only edits do not delete selected text',
    (t) async {
      final app = await start(t);
      final screen = app.screen,
          editor = screen.editor as FolioDocumentController;
      app.type('North South');
      await app.drive(screen.flush);
      final before = screen.model.revision;
      select(editor, 0, 5);
      fail = true;
      expect(editor.clipboardSelection(false), isTrue);
      await app.drive(() => editor.clipboardReady);
      expect(editor.document.toPlainText(), 'North South\n');
      expect(find.text('Clipboard is busy.'), findsOneWidget);
      fail = false;
      block = Completer<void>();
      expect(editor.clipboardSelection(false), isTrue);
      select(editor, 6, 11);
      block!.complete();
      await app.drive(() => editor.clipboardReady);
      expect(item!['text'], 'North');
      expect(editor.document.toPlainText(), 'North South\n');
      block = Completer<void>();
      final paste = editor.clipboardPaste();
      await t.pump();
      select(editor, 0, 5);
      block!.complete();
      expect(await app.drive(() => paste), isFalse);
      expect(editor.document.toPlainText(), 'North South\n');
      editor.readOnly = true;
      expect(editor.clipboardSelection(false), isFalse);
      expect(await editor.clipboardPaste(), isFalse);
      editor.readOnly = false;
      await app.drive(screen.flush);
      expect(screen.model.revision, before);
      await app.drive(screen.flush);
      expect(t.takeException(), isNull);
    },
    variant: mac,
  );

  testWidgets(
    'A different pasteboard generation cannot reapply styles and plain paste ignores HTML',
    (t) async {
      final app = await start(t);
      final screen = app.screen,
          editor = screen.editor as FolioDocumentController;
      app.type('April and May');
      editor.formatText(0, 5, q.Attribute.bold);
      select(editor, 0, 5);
      expect(editor.clipboardSelection(true), isTrue);
      await app.drive(() => editor.clipboardReady);
      item = {'text': 'April', 'token': item!['token'], 'generation': ++count};
      select(editor, 10, 13);
      expect(await app.drive(editor.clipboardPaste), isTrue);
      expect(editor.document.toPlainText(), 'April and April\n');
      expect(editor.document.toDelta().toJson().last['attributes'], isNull);
      expect(editor.document.toDelta().toJson().first['insert'], 'April');
      item = {'text': 'plain', 'html': '<i>rich</i>'};
      select(editor, 15, 10);
      await shortcut(t, LogicalKeyboardKey.keyV, shift: true);
      expect(editor.document.toPlainText(), 'April and plain\n');
      select(editor, 10, 15);
      await shortcut(t, LogicalKeyboardKey.keyV);
      expect(editor.document.toPlainText(), 'April and rich\n');
      expect(
        editor.document.toDelta().toJson().any(
          (op) => op['insert'] == 'rich' && op['attributes']?['italic'] == true,
        ),
        isTrue,
      );
      expect(editor.selection.baseOffset, 14);
      await app.drive(screen.flush);
      await app.drive(screen.flush);
      expect(t.takeException(), isNull);
    },
    variant: mac,
  );

  testWidgets(
    'A pasted HTML table saves as a real DOCX table and reopens with RTF text',
    (t) async {
      final app = await start(t);
      final screen = app.screen,
          editor = screen.editor as FolioDocumentController;
      app.type('Totals below');
      select(editor, 6, 6);
      item = {
        'html':
            '<table><tr><th>Budget</th><th>Actual</th></tr>'
            '<tr><td><b>125</b></td><td>173</td></tr></table>',
      };
      expect(await app.drive(editor.clipboardPaste), isTrue);
      await app.drive(screen.flush);
      List content() => screen.model.workspace['document']['content'];
      expect(content().map((n) => n['type']), [
        'paragraph',
        'table',
        'paragraph',
      ]);
      expect(nodeText(content().first), 'Totals');
      expect(nodeText(content().last), ' below');
      expect(DocumentTable(content()[1]).cells, hasLength(4));
      await app.drive(() => screen.history(false));
      expect(editor.document.toPlainText(), 'Totals below\n');
      await app.drive(() => screen.history(true));
      final caret = editor.document.length - 1;
      select(editor, caret, caret);
      item = {
        'text': ' 🧭',
        'runs': [
          {
            'text': ' 🧭',
            'italic': true,
            'size': 15,
            'font': 'Georgia',
            'color': '#ABCDEF',
          },
        ],
      };
      expect(await app.drive(editor.clipboardPaste), isTrue);
      await app.drive(screen.flush);
      expect(nodeText(content().last), ' below 🧭');
      final path = '${app.root.path}/clipboard.docx';
      await app.drive(
        () => screen.model.core.call({
          'op': 'exportOffice',
          'format': 'docx',
          'path': path,
        }),
      );
      expect(File(path).lengthSync(), greaterThan(0));
      final copy = Platform.environment['FOLIO_CLIPBOARD_SAMPLE'];
      if (copy != null) File(path).copySync(copy);
      await app.drive(
        () => screen.model.mutate({
          'op': 'importOffice',
          'path': path,
        }, refreshDocument: true),
      );
      expect(nodeText(content().last), ' below 🧭');
      final marks = content().last['content'].last['marks'] as List;
      expect(marks.any((m) => m['type'] == 'italic'), isTrue);
      expect(
        marks.any(
          (m) =>
              m['attrs']?['fontSize'] == 15 &&
              m['attrs']?['color'] == '#ABCDEF',
        ),
        isTrue,
      );
      expect(DocumentTable(content()[1]).cells.map((c) => nodeText(c.cell)), [
        'Budget',
        'Actual',
        '125',
        '173',
      ]);
      await app.drive(screen.flush);
      expect(t.takeException(), isNull);
    },
    variant: mac,
  );

  testWidgets(
    'A live workbook selection stays local and RTF-only cell data stays literal',
    (t) async {
      final app = await start(t);
      final screen = app.screen,
          editor = screen.editor as FolioDocumentController;
      final model = screen.model, id = model.sheets.first['id'];
      await app.drive(
        () => model.mutate({
          'op': 'cells',
          'cells': [
            {'sheetId': id, 'address': 'A1', 'value': '=2+3'},
            {'sheetId': id, 'address': 'C1', 'value': 'private'},
          ],
        }),
      );
      await app.drive(
        () => model.mutate({
          'op': 'document',
          'document': {
            'type': 'doc',
            'content': [
              {
                'type': 'workbookBlock',
                'attrs': {
                  'sheetId': id,
                  'range': 'A1',
                  'mode': 'table',
                  'title': 'Private totals',
                },
              },
              {
                'type': 'paragraph',
                'content': [
                  {'type': 'text', 'text': 'Other'},
                ],
              },
            ],
          },
        }, refreshDocument: true),
      );
      select(editor, 0, 1);
      expect(editor.clipboardSelection(false), isTrue);
      await app.drive(screen.flush);
      expect(item!['text'], '5');
      for (final s in [
        'private',
        'Private totals',
        '=2+3',
        id,
        'workbookBlock',
      ]) {
        expect(jsonEncode(item!), isNot(contains(s)));
      }
      expect(
        model.workspace['document']['content'].where(
          (n) => n['type'] == 'workbookBlock',
        ),
        isEmpty,
      );
      select(editor, 0, 0);
      expect(await app.drive(editor.clipboardPaste), isTrue);
      await app.drive(screen.flush);
      expect(
        model.workspace['document']['content'].first['attrs']['sheetId'],
        id,
      );
      expect(nodeText(model.workspace['document']['content'].last), 'Other');
      await app.drive(() => screen.switchMode(true));
      item = {'rtfText': 'North\t"April"\r\n=1+2\tMay\n', 'text': 'wrong'};
      final grid = screen.sheetKey.currentState!;
      await app.drive(() => grid.goTo('A5'));
      await app.drive(grid.paste);
      await app.drive(screen.flush);
      final cells = model.sheets.first['cells'];
      expect(
        [cells['A5'], cells['B5'], cells['A6'], cells['B6']],
        ['North', '"April"', "'=1+2", 'May'],
      );
      expect((await SheetClipboard.read(textOnly: true))!['text'], 'wrong');
      await app.drive(screen.flush);
      expect(t.takeException(), isNull);
    },
    variant: mac,
  );
}
