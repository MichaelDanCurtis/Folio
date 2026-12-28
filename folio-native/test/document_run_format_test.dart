import 'dart:convert';

import 'package:dart_quill_delta/dart_quill_delta.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kSecondaryMouseButton;
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart' as q;
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_native/src/document_case.dart';
import 'package:folio_native/src/document_codec.dart';
import 'package:folio_native/src/document_run_format.dart';
import 'package:folio_native/src/document_text_style.dart';
import 'package:folio_native/src/document_view.dart';

q.QuillController controller(Delta delta, TextSelection selection) {
  final editor = q.QuillController(
    document: q.Document.fromDelta(delta),
    selection: selection,
  );
  addTearDown(editor.dispose);
  return editor;
}

void main() {
  test('Point input, boundaries and size progression', () {
    expect(parsePointSize('13.5'), 13.5);
    expect(parsePointSize(' 12,5 '), 12.5);
    for (final invalid in [
      '0',
      '-1',
      '0.5',
      'NaN',
      '13.25',
      '12pt',
      'Infinity',
      '1638.5',
      '1e2',
    ]) {
      expect(parsePointSize(invalid), isNull, reason: invalid);
    }
    expect(stepFontSize(10.5, grow: true), 11);
    expect(stepFontSize(13.5, grow: true), 14);
    expect(stepFontSize(13.5, grow: false), 12);
    expect(stepFontSize(13.5, grow: false, single: true), 12.5);
    expect(stepFontSize(72, grow: true), 82);
    expect(stepFontSize(1638, grow: true), 1638);
    expect(stepFontSize(1, grow: false), 1);
    expect(stepFontSize(7.5, grow: true), 8);
    expect(stepFontSize(75, grow: false), 72);
  });

  test(
    'A reversed mixed selection grows per run, preserves atoms and restores on Undo',
    () {
      final token = jsonEncode({
        'officeId': 'para',
        'paragraphFormat': {
          'inheritedRun': {
            'sz': 21,
            'bold': true,
            'rFonts': {'ascii': 'Georgia'},
          },
        },
      });
      final delta = Delta()
        ..insert('Plan', {'size': 13.5, 'link': 'https://example.org/a'})
        ..insert(' & ')
        ..insert({'image': 'source.png'})
        ..insert('A', {'italic': true, 'wordShading': '#FEEDAA'})
        ..insert('\n', {'token': token})
        ..insert('Heading')
        ..insert('\n', {'header': 2})
        ..insert('next\n');
      const range = TextSelection(baseOffset: 16, extentOffset: 2);
      final editor = controller(delta, range);
      final before = editor.document.toDelta();
      final mixed = DocumentRunSummary(editor);
      expect(mixed.points, isNull);
      expect(mixed.family, isNull);
      expect(mixed.enabled, isEmpty);
      adjustFontSize(editor, grow: true);
      expect(editor.selection, range);
      final result = editor.document.toDelta();
      expect(documentText(result), documentText(before));
      Object? at(int offset, String name) =>
          result.slice(offset, offset + 1).first.attributes?[name];
      expect(at(1, 'size'), 13.5);
      expect(at(3, 'size'), 14);
      expect(at(3, 'link'), 'https://example.org/a');
      expect(at(4, 'size'), 11);
      expect(at(7, 'size'), isNull);
      expect(at(8, 'wordShading'), '#FEEDAA');
      expect(at(8, 'size'), 11);
      expect(at(9, 'token'), token);
      expect(at(9, 'size'), isNull);
      expect(at(10, 'size'), 20);
      expect(at(15, 'size'), 20);
      expect(at(16, 'size'), isNull);
      expect(at(17, 'header'), 2);
      editor.undo();
      expect(editor.document.toDelta(), before);
      editor.updateSelection(
        const TextSelection.collapsed(offset: 6),
        q.ChangeSource.local,
      );
      final inherited = DocumentRunSummary(editor);
      expect(inherited.points, 10.5);
      expect(inherited.family, 'Georgia');
      expect(inherited.enabled, contains('bold'));
    },
  );

  test('A caret changes only future typing, including a legacy size', () {
    final editor = controller(
      Delta()
        ..insert('AB', {'size': 'large'})
        ..insert('\n'),
      const TextSelection.collapsed(offset: 1),
    );
    expect(DocumentRunSummary(editor).points, 13.5);
    final prior = editor.document.toDelta();
    adjustFontSize(editor, grow: true);
    expect(editor.document.toDelta(), prior);
    expect(DocumentRunSummary(editor).points, 14);
    adjustFontSize(editor, grow: true, single: true);
    expect(DocumentRunSummary(editor).points, 15);
    editor.replaceText(1, 0, 'x', const TextSelection.collapsed(offset: 2));
    expect(editor.document.toDelta().slice(1, 2).first.attributes?['size'], 15);
    expect(
      editor.document.toDelta().slice(0, 1).first.attributes?['size'],
      'large',
    );
    expect(
      editor.document.toDelta().slice(2, 3).first.attributes?['size'],
      'large',
    );
  });

  test('Highlight, shading and link remain independently editable', () {
    final data = {
      'type': 'doc',
      'content': [
        {
          'type': 'paragraph',
          'content': [
            {
              'type': 'text',
              'text': 'Cost',
              'marks': [
                {
                  'type': 'link',
                  'attrs': {'href': 'https://example.org/'},
                },
                {
                  'type': 'textStyle',
                  'attrs': {'shading': '#FEEDAA'},
                },
                {
                  'type': 'highlight',
                  'attrs': {'color': '#FFFF00'},
                },
              ],
            },
          ],
        },
      ],
    };
    final editor = controller(
      documentToDelta(data),
      const TextSelection(baseOffset: 4, extentOffset: 0),
    );
    Map<String, dynamic> attrs() => editor.document.toDelta().first.attributes!;
    TextStyle style() => directRunStyle({}, attrs(), const TextStyle());
    expect(style().backgroundColor, const Color(0xffffff00));
    expect(deltaToDocument(editor.document.toDelta()), data);
    applyRunProperty(editor, 'background', null);
    expect(style().backgroundColor, const Color(0xfffeedaa));
    expect(attrs()['link'], 'https://example.org/');
    applyClearFormatting(editor);
    expect(style().backgroundColor, isNull);
    expect(attrs(), {'link': 'https://example.org/'});
  });

  Future<q.QuillController> host(WidgetTester t) async {
    t.view.physicalSize = const Size(1240, 850);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final editor = controller(
      Delta()..insert('Early cost report.\n'),
      const TextSelection(baseOffset: 6, extentOffset: 10),
    );
    await t.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [q.FlutterQuillLocalizations.delegate],
        home: Scaffold(
          body: DocumentView(controller: editor, undo: () {}, redo: () {}),
        ),
      ),
    );
    t
        .widget<q.QuillEditor>(find.byType(q.QuillEditor))
        .focusNode
        .requestFocus();
    await t.pumpAndSettle();
    return editor;
  }

  Future<void> tap(WidgetTester t, String key) async {
    await t.tap(find.byKey(Key(key)));
    await t.pumpAndSettle();
  }

  testWidgets(
    'Home uses numeric sizes, rejects invalid input, and scopes the installed family choice',
    (t) async {
      final editor = await host(t);
      const fonts = MethodChannel('folio/fonts');
      final messenger = t.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(fonts, (call) async {
        expect(call.method, 'families');
        return ['Example Sans', 'Georgia', 'Menlo'];
      });
      addTearDown(() => messenger.setMockMethodCallHandler(fonts, null));
      Object? at(int i, String name) =>
          editor.document.toDelta().slice(i, i + 1).first.attributes?[name];
      expect(find.text('12'), findsOneWidget);
      await tap(t, 'document-font-size');
      await tap(t, 'document-custom-size');
      final input = find.byKey(const Key('document-font-entry'));
      await t.enterText(input, '14.2');
      await tap(t, 'document-font-apply');
      expect(find.textContaining('whole or half'), findsOneWidget);
      expect(at(6, 'size'), isNull);
      await t.enterText(input, '13.5');
      await tap(t, 'document-font-apply');
      expect(at(6, 'size'), 13.5);
      expect(at(5, 'size'), isNull);
      await tap(t, 'document-grow-font');
      expect(at(6, 'size'), 14);
      await tap(t, 'document-shrink-font');
      expect(at(6, 'size'), 12);
      await tap(t, 'document-font-family');
      await t.enterText(input, 'Geor');
      await t.pumpAndSettle();
      await tap(t, 'document-font-Georgia');
      expect(at(6, 'font'), 'Georgia');
      expect(at(10, 'font'), isNull);
      expect(
        editor.selection,
        const TextSelection(baseOffset: 6, extentOffset: 10),
      );
      await tap(t, 'document-font-family');
      editor.updateSelection(
        const TextSelection(baseOffset: 0, extentOffset: 5),
        q.ChangeSource.local,
      );
      await tap(t, 'document-font-Menlo');
      expect(at(0, 'font'), isNull);
      expect(at(6, 'font'), 'Georgia');
      expect(find.textContaining('Text changed.'), findsOneWidget);
    },
  );

  testWidgets(
    'Both sets of desktop font shortcuts change a selection, not the typed text',
    (t) async {
      final editor = await host(t);
      final modifier =
          Theme.of(t.element(find.byType(DocumentView))).platform ==
              TargetPlatform.macOS
          ? LogicalKeyboardKey.metaLeft
          : LogicalKeyboardKey.controlLeft;
      Future<void> step(LogicalKeyboardKey key, {bool shift = false}) async {
        await t.sendKeyDownEvent(modifier);
        if (shift) await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await t.sendKeyEvent(
          key,
          physicalKey: switch (key) {
            LogicalKeyboardKey.greater => PhysicalKeyboardKey.period,
            LogicalKeyboardKey.less => PhysicalKeyboardKey.comma,
            _ => null,
          },
        );
        if (shift) await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await t.sendKeyUpEvent(modifier);
        await t.pumpAndSettle();
      }

      await step(LogicalKeyboardKey.period, shift: true);
      expect(DocumentRunSummary(editor).points, 14);
      await step(LogicalKeyboardKey.bracketRight);
      expect(DocumentRunSummary(editor).points, 15);
      await step(LogicalKeyboardKey.bracketLeft);
      expect(DocumentRunSummary(editor).points, 14);
      await step(LogicalKeyboardKey.comma, shift: true);
      expect(DocumentRunSummary(editor).points, 12);
      // The Mac engine can report the actual shifted character. Linux
      // reports the base comma/period key, exercised above.
      if (modifier == LogicalKeyboardKey.metaLeft) {
        await step(LogicalKeyboardKey.greater, shift: true);
        expect(DocumentRunSummary(editor).points, 14);
        await step(LogicalKeyboardKey.less, shift: true);
        expect(DocumentRunSummary(editor).points, 12);
      }
      expect(editor.document.toPlainText(), 'Early cost report.\n');
    },
    variant: TargetPlatformVariant({
      TargetPlatform.linux,
      TargetPlatform.macOS,
    }),
  );

  testWidgets(
    'A first mouse drag can be formatted without opening the right-click menu',
    (t) async {
      final editor = await host(t);
      editor.updateSelection(
        const TextSelection.collapsed(offset: 0),
        q.ChangeSource.local,
      );
      await t.pumpAndSettle();
      final raw = t.state<q.QuillRawEditorState>(find.byType(q.QuillRawEditor));
      Offset at(int i) => raw.renderEditor.localToGlobal(
        raw.renderEditor.getLocalRectForCaret(TextPosition(offset: i)).center,
      );
      // Move before the tap deadline. A drag can win before onTapDown.
      final mouse = await t.startGesture(at(6), kind: PointerDeviceKind.mouse);
      await mouse.moveTo(at(8));
      await t.pump(const Duration(milliseconds: 15));
      await mouse.moveTo(at(10));
      await t.pump(const Duration(milliseconds: 20));
      await mouse.up();
      await t.pumpAndSettle();
      expect(
        editor.selection.textInside(editor.document.toPlainText()),
        'cost',
      );
      expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);
      await t.tapAt(
        at(8),
        buttons: kSecondaryMouseButton,
        kind: PointerDeviceKind.mouse,
      );
      await t.pumpAndSettle();
      expect(find.byType(AdaptiveTextSelectionToolbar), findsOneWidget);
      expect(find.text('Spelling & grammar'), findsOneWidget);
      final shown = editor.selection;
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);
      expect(editor.selection, shown);
      expect(editor.document.toPlainText(), 'Early cost report.\n');
    },
    variant: TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.linux,
    }),
  );

  testWidgets(
    'Pen applies to successive words, a reversed drag and no color without clearing a fill',
    (t) async {
      final editor = await host(t);
      final raw = t.state<q.QuillRawEditorState>(find.byType(q.QuillRawEditor));
      final box = t.renderObject<RenderBox>(find.byType(q.QuillRawEditor));
      Offset at(int i) => box.localToGlobal(
        raw.renderEditor.getLocalRectForCaret(TextPosition(offset: i)).center,
      );
      Future<void> click(int i) async {
        await t.tapAt(at(i), kind: PointerDeviceKind.mouse);
        await t.pumpAndSettle();
      }

      Object? atMark(int i, String name) =>
          editor.document.toDelta().slice(i, i + 1).first.attributes?[name];
      Object? color(int i) => atMark(i, 'background');
      final view = t.state<DocumentViewState>(find.byType(DocumentView));
      view.startPainter(sticky: true);
      await t.pumpAndSettle();
      expect(view.painter, isNotNull);
      await tap(t, 'document-highlight-menu');
      await tap(t, 'document-shading');
      await t.enterText(
        find.byKey(const Key('document-shading-hex')),
        'F0AB12',
      );
      await tap(t, 'document-shading-apply');
      expect(atMark(7, 'wordShading'), '#F0AB12');
      expect(view.painter, isNull);
      view.startPainter(sticky: true, explicit: true);
      await t.pumpAndSettle();
      await tap(t, 'document-highlight-menu');
      await tap(t, 'highlighter-#00FFFF');
      expect(view.painter, isNull);
      expect(color(7), '#00FFFF');
      expect(color(10), isNull);
      expect(find.byKey(const Key('document-highlight-status')), findsNothing);
      await click(8);
      await tap(t, 'document-highlight');
      expect(
        find.byKey(const Key('document-highlight-status')),
        findsOneWidget,
      );
      await click(3);
      expect(color(0), '#00FFFF');
      final gesture = await t.startGesture(
        at(17),
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveTo(at(11));
      await gesture.up();
      await t.pumpAndSettle();
      expect(color(11), '#00FFFF');
      expect(color(16), '#00FFFF');
      expect(color(17), isNull);
      await tap(t, 'document-highlight-menu');
      await tap(t, 'document-highlight-none');
      await click(8);
      expect(color(7), isNull);
      expect(atMark(7, 'wordShading'), '#F0AB12');
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('document-highlight-status')), findsNothing);
      await click(3);
      expect(color(0), '#00FFFF');
      expect(editor.document.toPlainText(), 'Early cost report.\n');
    },
  );
}
