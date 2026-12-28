import 'package:dart_quill_delta/dart_quill_delta.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kSecondaryMouseButton;
import 'package:folio_native/src/document_clipboard_format.dart';
import 'package:folio_native/src/document_codec.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart' as q;
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_native/src/document_links.dart';
import 'package:folio_native/src/document_link_tips.dart';
import 'package:folio_native/src/document_table_view.dart';
import 'package:folio_native/src/document_tabs.dart';
import 'package:folio_native/src/document_view.dart';

void main() {
  test('only web, mail and in-document links are followed', () {
    expect(linkKind('https://example.org/a'), LinkKind.web);
    expect(linkKind('HTTP://example.org'), LinkKind.web);
    expect(linkKind('mailto:a@example.org'), LinkKind.mail);
    expect(linkKind('#_Intro'), LinkKind.internal);
    for (final blocked in [
      'file:///etc/passwd',
      'javascript:alert(1)',
      'ftp://example.org',
      'https://',
      'smb://server/share',
      'https://other.example@address.example/docs',
      'mailto:editor@example.org?subject=a%0Ab',
      'mailto://name@example.org',
      'https://example.org:70000',
      'https://example.org:99999999999999999999999999999',
      'https://example.org/\u202efile',
      '#',
    ]) {
      expect(linkKind(blocked), LinkKind.blocked, reason: blocked);
    }
  });

  test('addresses are completed as Word does', () {
    expect(normalizeLinkAddress(' example.org/x '), 'https://example.org/x');
    expect(normalizeLinkAddress('a.b@example.org'), 'mailto:a.b@example.org');
    expect(normalizeLinkAddress('http://example.org'), 'http://example.org');
    expect(normalizeLinkAddress('javascript:alert(1)'), isNull);
    expect(normalizeLinkAddress('two words'), isNull);
    expect(
      normalizeLinkAddress('https://other.example@address.example'),
      isNull,
    );
    expect(normalizeLinkAddress('/Volumes/one'), isNull);
    expect(normalizeLinkAddress('//files.local/share'), isNull);
    expect(
      normalizeLinkAddress('notes@example.org?subject=Monthly%20report'),
      'mailto:notes@example.org?subject=Monthly%20report',
    );
    expect(normalizeLinkAddress(''), isNull);
  });

  test('link ranges span runs with the same address', () {
    final doc = Delta()
      ..insert('see ')
      ..insert('the ', {'link': 'https://a.org'})
      ..insert('docs', {'link': 'https://a.org', 'bold': true})
      ..insert(' now\n');
    expect(linkRangeAt(doc, 6), const TextRange(start: 4, end: 12));
    expect(linkRangeAt(doc, 12), const TextRange(start: 4, end: 12));
    expect(linkRangeAt(doc, 2), isNull);
    expect(linkAt(doc, 9), 'https://a.org');
  });

  test('setting a link keeps unchanged runs and replaces edited text', () {
    final doc = Delta()
      ..insert('plain ', {'italic': true})
      ..insert('text\n');
    expect(
      doc
          .compose(setLinkDelta(doc, 0, 5, 'plain', 'https://a.org'))
          .toJson()
          .first,
      {
        'insert': 'plain',
        'attributes': {'italic': true, 'link': 'https://a.org'},
      },
    );
    expect(
      doc.compose(setLinkDelta(doc, 6, 6, 'Folio', 'https://a.org')).toJson(),
      [
        {
          'insert': 'plain ',
          'attributes': {'italic': true},
        },
        {
          'insert': 'Folio',
          'attributes': {'link': 'https://a.org'},
        },
        {'insert': 'text\n'},
      ],
    );
  });

  test(
    'Tips stay on their links through split runs, copy, rename, clear and export',
    () {
      const url = 'https://example.org/reading?a=2&b=3';
      const note = 'Research & "examples" <2026>';
      final runs = Delta()
        ..insert('First', {'link': url, 'bold': true, 'wordLinkTip': note})
        ..insert(' link', {'link': url, 'italic': true, 'wordLinkTip': note})
        ..insert('next', {'link': url, 'wordLinkTip': 'Other'})
        ..insert('\n');
      expect(linkRangeAt(runs, 6), const TextRange(start: 0, end: 10));
      expect(linkRangeAt(runs, 10), const TextRange(start: 10, end: 14));
      expect(documentToDelta(deltaToDocument(runs)), runs);
      final payload = encodeDocumentClipboard(runs.slice(0, 10));
      expect(
        payload['html'],
        contains('title="Research &amp; &quot;examples&quot; &lt;2026&gt;"'),
      );
      expect(decodeDocumentHtml(payload['html']), runs.slice(0, 10));
      final changed = runs.compose(
        setLinkDelta(
          runs,
          0,
          10,
          'First link',
          'mailto:test@example.org',
          tooltip: 'Team',
        ),
      );
      expect(changed.first.attributes, {
        'bold': true,
        'link': 'mailto:test@example.org',
        'wordLinkTip': 'Team',
      });
      expect(changed.toList()[1].attributes, {
        'italic': true,
        'link': 'mailto:test@example.org',
        'wordLinkTip': 'Team',
      });
      expect(changed.toList()[2].attributes?['wordLinkTip'], 'Other');
      final renamed = changed.compose(
        setLinkDelta(changed, 0, 10, 'Team', url),
      );
      expect(renamed.first.attributes, {'link': url, 'bold': true});
      final removed = changed.compose(
        removeLinkDelta(const TextRange(start: 0, end: 10)),
      );
      expect(removed.first.attributes, {'bold': true});
      expect(removed.toList()[1].attributes, {'italic': true});
      expect(removed.toList()[2].attributes?['wordLinkTip'], 'Other');
      final ctrl = q.QuillController(
        document: q.Document.fromDelta(runs),
        selection: const TextSelection.collapsed(offset: 14),
      );
      addTearDown(ctrl.dispose);
      ctrl.replaceText(14, 0, 'x', const TextSelection.collapsed(offset: 15));
      final tail = ctrl.document.toDelta().slice(14, 15).first.attributes;
      expect(tail?['link'], isNull);
      expect(tail?['wordLinkTip'], isNull);
    },
  );

  test('heading bookmarks are hidden, valid and unique', () {
    expect(
      headingBookmarkName('Quarterly results: 2026', []),
      '_Quarterly_results_2026',
    );
    expect(headingBookmarkName('Intro', ['_intro']), '_Intro2');
    expect(headingBookmarkName('!!!', []), '_Heading');
    expect(headingBookmarkName('x' * 60, []).length, 36);
    final base = headingBookmarkName('x' * 60, []);
    expect(
      headingBookmarkName('x' * 60, [
        base,
        for (var i = 2; i < 10000; i++) '$base$i',
      ]).length,
      40,
    );
  });

  testWidgets('A tabbed line retains link metadata when only the tip changes', (
    t,
  ) async {
    final tips = DocumentLinkTips();
    addTearDown(tips.dispose);
    final value = ValueNotifier<String>('First note');
    addTearDown(value.dispose);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder<String>(
            valueListenable: value,
            builder: (context, note, _) => q.QuillLayoutText(
              text: layoutTabStops(
                TextSpan(
                  style: const TextStyle(fontSize: 16),
                  children: [
                    tips.decorateLink(
                      context,
                      const TextSpan(text: 'Survey'),
                      'https://example.org',
                      note,
                    ),
                    const TextSpan(text: '\tpage two'),
                  ],
                ),
                maxWidth: 310,
              ),
            ),
          ),
        ),
      ),
    );
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(450, 150));
    for (final tip in ['First note', 'Revised note']) {
      value.value = tip;
      await t.pump();
      await mouse.moveTo(const Offset(9, 8));
      await t.pump(const Duration(milliseconds: 500));
      await t.pump();
      expect(find.text(tip), findsOneWidget);
      await mouse.moveTo(const Offset(450, 150));
      await t.pump();
    }
    await mouse.removePointer();
  });

  testWidgets(
    'Table links show tips and require a modifier without taking ordinary cell clicks',
    (t) async {
      final tips = DocumentLinkTips();
      addTearDown(tips.dispose);
      final events = <String>[];
      const node = {
        'type': 'table',
        'content': [
          {
            'type': 'tableRow',
            'content': [
              {
                'type': 'tableCell',
                'attrs': {'colspan': 1, 'rowspan': 1},
                'content': [
                  {
                    'type': 'paragraph',
                    'content': [
                      {
                        'type': 'text',
                        'text': 'See project plan',
                        'marks': [
                          {
                            'type': 'link',
                            'attrs': {
                              'href': '#Plan',
                              'tooltip': 'Review the plan',
                            },
                          },
                        ],
                      },
                      {'type': 'text', 'text': ' today'},
                    ],
                  },
                ],
              },
            ],
          },
        ],
      };
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DocumentTableView(
              node: node,
              onCell: (row, col) => events.add('edit'),
              onFollow: events.add,
              tips: tips,
              onResize: (_) => events.add('resize'),
            ),
          ),
        ),
      );
      final rect = t.getRect(find.byType(q.QuillLayoutText));
      final point = rect.topLeft + const Offset(8, 9);
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(point);
      await t.pump(const Duration(milliseconds: 500));
      await t.pump();
      expect(find.text('Review the plan'), findsOneWidget);
      expect(find.text('This document • Plan'), findsOneWidget);
      await mouse.down(point);
      await mouse.up();
      await t.pumpAndSettle();
      expect(events, ['edit']);
      for (final modifier in [
        LogicalKeyboardKey.metaLeft,
        LogicalKeyboardKey.controlLeft,
      ]) {
        await t.sendKeyDownEvent(modifier);
        await t.pump();
        await mouse.down(point);
        await mouse.up();
        await t.sendKeyUpEvent(modifier);
        await t.pumpAndSettle();
      }
      expect(events, ['edit', '#Plan', '#Plan']);
      await mouse.removePointer();
      await t.pumpWidget(const SizedBox.shrink());
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Right-click uses the clicked link, keeps selections inside it and dismisses ScreenTips',
    (t) async {
      final controller = q.QuillController(
        document: q.Document.fromDelta(
          Delta()
            ..insert('Introduction\nPlease read the ')
            ..insert('guide', {
              'link': 'https://example.org/guide',
              'wordLinkTip': 'Watch this tip',
            })
            ..insert(' carefully\n'),
        ),
        selection: const TextSelection.collapsed(offset: 0),
      );
      addTearDown(controller.dispose);
      await t.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [q.FlutterQuillLocalizations.delegate],
          home: Scaffold(
            body: DocumentView(
              controller: controller,
              undo: () {},
              redo: () {},
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      t
          .widget<q.QuillEditor>(find.byType(q.QuillEditor))
          .focusNode
          .requestFocus();
      final raw = t.state<q.QuillRawEditorState>(find.byType(q.QuillRawEditor));
      final render = raw.renderEditor;
      Offset at(int offset) => render.localToGlobal(
        render.getLocalRectForCaret(TextPosition(offset: offset)).center,
      );
      const first = TextSelection(baseOffset: 0, extentOffset: 12);
      controller.updateSelection(first, q.ChangeSource.local);
      await t.pumpAndSettle();
      final mouse = await t.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await mouse.addPointer(location: Offset.zero);
      await mouse.down(at(4));
      await mouse.up();
      await t.pumpAndSettle();
      expect(controller.selection, first);
      expect(find.text('Edit link…'), findsNothing);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      final point = at(31);
      await mouse.moveTo(point);
      await t.pump(const Duration(milliseconds: 500));
      await t.pump();
      expect(find.text('Watch this tip'), findsOneWidget);
      await mouse.down(point);
      await mouse.up();
      await t.pumpAndSettle();
      await t.pump(const Duration(milliseconds: 600));
      await t.pump();
      expect(find.text('Watch this tip'), findsNothing);
      expect(find.text('Edit link…'), findsOneWidget);
      expect(controller.selection.isCollapsed, true);
      expect(controller.selection.start, inInclusiveRange(29, 34));
      await t.tap(find.text('Remove link'), kind: PointerDeviceKind.mouse);
      await t.pumpAndSettle();
      expect(linkAt(controller.document.toDelta(), 31), isNull);
      expect(
        controller.document.toPlainText(),
        'Introduction\nPlease read the guide carefully\n',
      );
      await mouse.removePointer();
    },
    variant: TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.linux,
    }),
  );

  testWidgets(
    'Ctrl+K inserts, edits and removes; Ctrl+click follows',
    (t) async {
      final opened = <Uri>[];
      final previous = openExternalLink;
      openExternalLink = (uri) async => opened.add(uri);
      addTearDown(() => openExternalLink = previous);
      final controller = q.QuillController(
        document: q.Document.fromDelta(Delta()..insert('Read the guide\n')),
        selection: const TextSelection(baseOffset: 9, extentOffset: 14),
      );
      addTearDown(controller.dispose);
      await t.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [q.FlutterQuillLocalizations.delegate],
          home: Scaffold(
            body: DocumentView(
              controller: controller,
              undo: () {},
              redo: () {},
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      t
          .widget<q.QuillEditor>(find.byType(q.QuillEditor))
          .focusNode
          .requestFocus();
      controller.updateSelection(
        const TextSelection(baseOffset: 9, extentOffset: 14),
        q.ChangeSource.local,
      );
      await t.pump();
      Future<void> shortcut() async {
        await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await t.sendKeyEvent(LogicalKeyboardKey.keyK);
        await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await t.pumpAndSettle();
      }

      await shortcut();
      expect(find.text('Insert hyperlink'), findsOneWidget);
      await t.enterText(find.byKey(const Key('link-address')), 'javascript:x');
      await t.tap(find.byKey(const Key('link-apply')));
      await t.pumpAndSettle();
      expect(find.textContaining('Enter a web address'), findsOneWidget);
      await t.enterText(find.byKey(const Key('link-address')), 'example.org');
      await t.enterText(
        find.byKey(const Key('link-tooltip')),
        'Read the guide',
      );
      await t.tap(find.byKey(const Key('link-apply')));
      await t.pumpAndSettle();
      expect(linkAt(controller.document.toDelta(), 10), 'https://example.org');
      expect(controller.document.toPlainText(), 'Read the guide\n');

      controller.updateSelection(
        const TextSelection.collapsed(offset: 11),
        q.ChangeSource.local,
      );
      await shortcut();
      expect(find.text('Edit hyperlink'), findsOneWidget);
      expect(
        t
            .widget<TextField>(find.byKey(const Key('link-tooltip')))
            .controller!
            .text,
        'Read the guide',
      );
      await t.enterText(find.byKey(const Key('link-text')), 'manual');
      await t.tap(find.byKey(const Key('link-apply')));
      await t.pumpAndSettle();
      expect(controller.document.toPlainText(), 'Read the manual\n');
      expect(
        linkRangeAt(controller.document.toDelta(), 10),
        const TextRange(start: 9, end: 15),
      );

      // Ctrl+click on the link follows it.
      final editor = t.getRect(find.byType(q.QuillEditor));
      final caret = t
          .state<q.QuillRawEditorState>(find.byType(q.QuillRawEditor))
          .renderEditor
          .getLocalRectForCaret(const TextPosition(offset: 12));
      final box = t.renderObject<RenderBox>(find.byType(q.QuillRawEditor));
      final point = box.localToGlobal(caret.center);
      expect(editor.contains(point), true);
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(point);
      await t.pump(const Duration(milliseconds: 500));
      await t.pump();
      expect(find.byKey(const Key('document-link-tip')), findsOneWidget);
      expect(find.text('Read the guide'), findsOneWidget);
      expect(find.text('https://example.org'), findsOneWidget);
      expect(opened, isEmpty);
      await mouse.moveTo(Offset.zero);
      await t.pump();
      expect(find.byKey(const Key('document-link-tip')), findsNothing);
      await mouse.removePointer();
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.pump();
      await t.tapAt(point);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await t.pumpAndSettle();
      expect(opened, [Uri.parse('https://example.org')]);

      await t.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await t.pumpAndSettle();
      expect(opened, [
        Uri.parse('https://example.org'),
        Uri.parse('https://example.org'),
      ]);
      expect(controller.document.toPlainText(), 'Read the manual\n');
      opened.removeLast();
      final view = t.state<DocumentViewState>(find.byType(DocumentView));
      await view.followLink('file:///etc/passwd');
      await t.pump();
      expect(find.textContaining('only follows web'), findsOneWidget);
      expect(opened, hasLength(1));

      controller.updateSelection(
        const TextSelection.collapsed(offset: 11),
        q.ChangeSource.local,
      );
      await shortcut();
      await t.enterText(
        find.byKey(const Key('link-tooltip')),
        'Updated description',
      );
      await t.tap(find.byKey(const Key('link-apply')));
      await t.pumpAndSettle();
      expect(
        controller.document
            .toDelta()
            .slice(10, 11)
            .first
            .attributes?['wordLinkTip'],
        'Updated description',
      );
      expect(controller.document.toPlainText(), 'Read the manual\n');

      final latest = await t.createGesture(kind: PointerDeviceKind.mouse);
      // The preceding click has already added this mouse to the binding.
      await latest.moveTo(Offset.zero);
      await latest.moveTo(point);
      await t.pump(const Duration(milliseconds: 500));
      await t.pump();
      expect(find.text('Updated description'), findsOneWidget);
      await latest.moveTo(Offset.zero);
      await t.pump();
      await shortcut();
      await t.enterText(
        find.byKey(const Key('link-address')),
        'example.org/new',
      );
      await t.tap(find.byKey(const Key('link-apply')));
      await t.pumpAndSettle();
      await latest.moveTo(point);
      await t.pump(const Duration(milliseconds: 500));
      await t.pump();
      expect(find.text('https://example.org/new'), findsOneWidget);
      expect(find.text('https://example.org'), findsNothing);
      await latest.removePointer();
      await t.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await t.pumpAndSettle();
      expect(opened.last, Uri.parse('https://example.org/new'));
      await shortcut();
      await t.enterText(find.byKey(const Key('link-address')), '#nonexistent');
      await t.tap(find.byKey(const Key('link-apply')));
      await t.pumpAndSettle();
      expect(
        find.textContaining('Choose a heading or bookmark'),
        findsOneWidget,
      );
      await t.enterText(
        find.byKey(const Key('link-address')),
        'example.org/new-destination',
      );
      controller.updateSelection(
        const TextSelection.collapsed(offset: 0),
        q.ChangeSource.local,
      );
      await t.tap(find.byKey(const Key('link-apply')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('link-error')), findsOneWidget);
      expect(find.textContaining('selection changed'), findsOneWidget);
      expect(
        linkAt(controller.document.toDelta(), 10),
        'https://example.org/new',
      );
      expect(find.text('example.org/new-destination'), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      controller.updateSelection(
        const TextSelection.collapsed(offset: 11),
        q.ChangeSource.local,
      );
      await shortcut();
      await t.tap(find.byKey(const Key('link-remove')));
      await t.pumpAndSettle();
      expect(linkRangeAt(controller.document.toDelta(), 11), isNull);
      expect(
        controller.document.toDelta().toList().any(
          (op) => op.attributes?['wordLinkTip'] != null,
        ),
        isFalse,
      );
      expect(controller.document.toPlainText(), 'Read the manual\n');
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );
}
