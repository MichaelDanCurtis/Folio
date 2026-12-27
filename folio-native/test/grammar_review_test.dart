import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as q;
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_native/src/agent.dart';
import 'package:folio_native/src/assistant_review.dart';
import 'package:folio_native/src/core.dart';
import 'package:folio_native/src/document_anchor.dart';
import 'package:folio_native/src/document_codec.dart';
import 'package:folio_native/src/proofreading.dart';
import 'desktop_workflow.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(CoreBridge.initialize);

  test(
    'corrections cannot replace amounts, signs, units, dates or citations',
    () {
      for (final (sentence, expected, replacement) in [
        (r'We owe $25,000.', '25,000', '250,000'),
        (r'We owe $25,000.', r'$', '£'),
        (r'We owe $25,000.', 'owe ', 'owe -'),
        ('The rate is 3.75%.', '%', ''),
        ('Actual was (240).', '(', ''),
        ('They sent 15 EUR.', 'EUR', 'USD'),
        ('It was 15.', 'was', 'was 12, now'),
        ('Due 01/07/2026.', '01/', '01-'),
        ('Due 08:30 today.', ':', '.'),
        ('The result is 2e5.', 'e5', 'E5'),
        ('See [Park, 2021].', 'Park', 'Parks'),
        ('See (Park, 2021).', 'Park', 'Parks'),
        ('The price is ٥٥.', '٥٥', '٥٦'),
        ('Revenue 1,200.', ',', '.'),
      ]) {
        final editor = q.QuillController.basic();
        editor.document.insert(0, sentence);
        addTearDown(editor.dispose);
        final review = WritingReviewSnapshot.capture(editor, 2, 'doc');
        expect(
          () => review.resolve(editor, 2, 'doc', [
            {
              'blockId': 'p0',
              'expectedText': expected,
              'replacement': replacement,
            },
          ]),
          throwsStateError,
          reason: sentence,
        );
        expect(editor.document.toPlainText().trim(), sentence);
      }
    },
  );

  test('a partial selection cannot remove a sign outside the numeric span', () {
    final editor = q.QuillController.basic();
    addTearDown(editor.dispose);
    editor.document.insert(0, 'We lost -27% yesterday.');
    final review = WritingReviewSnapshot.capture(
      editor,
      5,
      'doc',
      start: 3,
      end: 9,
    );
    expect(review.blocks.single['text'], 'lost -');
    expect(
      () => review.resolve(editor, 5, 'doc', [
        {'blockId': 'p3', 'expectedText': 'lost -', 'replacement': 'lost '},
      ]),
      throwsStateError,
    );
  });

  testWidgets(
    'grammar tools see the selected passage and cannot access other context',
    (tester) async {
      final app = DesktopWorkflow(tester);
      await app.start();
      final screen = app.screen;
      app.type(
        'Private introduction.\nWe recieved an email. https://example.com/sample\nOther paragraph.',
      );
      await app.cell('A1', 'Unrelated workbook entry');
      await app.drive(screen.flush);
      screen.editor.updateSelection(
        const TextSelection.collapsed(offset: 25),
        q.ChangeSource.local,
      );
      AssistantRequest request(GrammarScope scope) => AssistantRequest(
        model: screen.model,
        passage: DocumentAnchor.capture(
          screen.editor,
          screen.model.revision,
          screen.model.workspace['id'],
        ),
        sheetId: screen.sheetId,
        cell: 'A1',
        attachment: null,
        prompt: 'Grammar',
        grammar: scope,
      );
      final scoped = request(GrammarScope.passage);
      final payload = scoped.captureWriting(screen.editor).grammarContext();
      final text = jsonEncode(payload);
      expect(payload.keys, unorderedEquals(['revision', 'proofreading']));
      expect(payload['proofreading']['partial'], isTrue);
      expect(text, contains('We recieved an email.'));
      expect(text, isNot(contains('Private introduction')));
      expect(text, isNot(contains('example.com')));
      expect(text, isNot(contains('Other paragraph')));
      expect(text, isNot(contains('Unrelated workbook')));
      final full = request(
        GrammarScope.document,
      ).captureWriting(screen.editor).grammarContext();
      expect(full['proofreading']['blocks'], hasLength(3));
      expect(jsonEncode(full), isNot(contains('example.com')));
      expect(jsonEncode(full), isNot(contains('Unrelated workbook')));
      expect(grammarTools.map((t) => t['name']), [
        'read_workspace',
        'propose_changes',
      ]);
      expect(
        grammarTools.last['inputSchema']['properties'].keys,
        unorderedEquals(['baseRevision', 'summary', 'proofreadEdits']),
      );
      scoped.checkTool('read_workspace', {});
      expect(
        () => scoped.checkTool('propose_changes', {
          'proofreadEdits': [
            {'explanation': '  '},
          ],
        }),
        throwsStateError,
      );
      scoped.checkTool('propose_changes', {
        'proofreadEdits': [
          {'explanation': 'Correct the spelling.'},
        ],
      });
      for (final name in ['read_range', 'present_ui']) {
        expect(() => scoped.checkTool(name, {}), throwsStateError);
      }
      for (final key in [
        'appendParagraphs',
        'replaceSelection',
        'replaceDocument',
        'cells',
        'linkedBlock',
      ]) {
        expect(
          () => scoped.checkTool('propose_changes', {
            'proofreadEdits': [],
            key: [],
          }),
          throwsStateError,
        );
      }
      expect(
        () => validateAssistantCall('propose_changes', {
          'baseRevision': 1,
          'summary': 'Grammar',
          'proofreadEdits': [
            {
              'blockId': 'p0',
              'expectedText': 'a',
              'replacement': 'an',
              'explanation': 'x' * 501,
            },
          ],
        }),
        throwsFormatException,
      );
    },
  );

  testWidgets('select two corrections, leave one out, apply and undo once', (
    tester,
  ) async {
    final app = DesktopWorkflow(tester);
    await app.start();
    final screen = app.screen;
    final model = screen.model;
    final tool = screen.agent.onTool;
    const original = r'We recieved an letter. It cost $25,000. They was here.';
    app.type(original);
    screen.editor.formatText(3, 8, q.Attribute.bold);
    await app.drive(screen.flush);
    final initial = model.workspace['document'];
    final rev = model.revision;
    final context = await app.drive(() => tool('read_workspace', {}));
    final id = context['proofreading']['blocks'].first['id'];
    Future<Map<String, dynamic>> propose(List<Map> changes) =>
        tool('propose_changes', {
          'baseRevision': model.revision,
          'summary': 'Review spelling and grammar.',
          'proofreadEdits': [
            for (final edit in changes) {'blockId': id, ...edit},
          ],
        });
    await app.drive(
      () => expectLater(
        propose([
          {'expectedText': r'$25,000', 'replacement': r'$25,001'},
        ]),
        throwsStateError,
      ),
    );
    expect(screen.proposals, isEmpty);
    await app.drive(
      () => propose([
        {
          'expectedText': 'recieved',
          'replacement': 'received',
          'explanation': 'Correct the spelling.',
        },
        {
          'expectedText': 'an letter',
          'replacement': 'a letter',
          'explanation': 'Use a before a consonant sound.',
        },
        {
          'expectedText': 'They was',
          'replacement': 'They were',
          'explanation': 'Match the plural subject.',
        },
      ]),
    );
    final proposal = screen.proposals.single;
    expect(proposal.containsKey('document'), isFalse);
    expect(proposal.containsKey('textEdits'), isFalse);
    expect(model.workspace['document'], initial);
    expect(find.text('Match the plural subject.'), findsOneWidget);
    Future<void> click(String id) async {
      final target = find.byKey(Key(id));
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await click('grammar-select-all');
    final applyButton = find.byKey(const Key('apply-proposal'));
    expect(tester.widget<FilledButton>(applyButton).onPressed, isNull);
    await app.drive(
      () => expectLater(screen.apply(proposal), throwsStateError),
    );
    expect(model.revision, rev);
    await click('grammar-select-all');
    await click('grammar-correction-1');
    expect(find.text('2 of 3 selected'), findsOneWidget);
    expect(model.workspace['document'], initial);
    await click('apply-proposal');
    await app.until(() => proposal['_status'] == 'applied');
    expect(
      nodeText(model.workspace['document']),
      r'We received an letter. It cost $25,000. They were here.',
    );
    expect(model.revision, rev + 1);
    expect(
      screen.editor.document.toDelta().toJson().any(
        (op) => op['insert'] == 'received' && op['attributes']?['bold'] == true,
      ),
      isTrue,
    );
    final corrected = model.workspace['document'];
    await app.drive(() => screen.history(false));
    expect(model.workspace['document'], initial);
    await app.drive(() => screen.history(true));
    expect(model.workspace['document'], corrected);
    await app.drive(
      () => expectLater(screen.apply(proposal), throwsStateError),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'one correction can be accepted or dismissed without changing any other target',
    (tester) async {
      final app = DesktopWorkflow(tester);
      await app.start();
      final screen = app.screen;
      final model = screen.model;
      final tool = screen.agent.onTool;
      app.type('They was here. We recieved mail.');
      await app.drive(screen.flush);
      final original = model.workspace['document'];
      Future<void> propose() async {
        final result = await app.drive(() => tool('read_workspace', {}));
        final block = result['proofreading']['blocks'][0]['id'];
        await app.drive(
          () => tool('propose_changes', {
            'summary': 'Two changes',
            'baseRevision': model.revision,
            'proofreadEdits': [
              {'blockId': block, 'expectedText': 'was', 'replacement': 'were'},
              {
                'blockId': block,
                'expectedText': 'recieved',
                'replacement': 'received',
              },
            ],
          }),
        );
      }

      await propose();
      final dismiss = find.text('Dismiss');
      await tester.ensureVisible(dismiss);
      await tester.pumpAndSettle();
      await tester.tap(dismiss);
      await tester.pumpAndSettle();
      expect(model.workspace['document'], original);
      expect(screen.proposals.single['_status'], 'dismissed');
      await app.drive(
        () =>
            expectLater(screen.apply(screen.proposals.first), throwsStateError),
      );
      await propose();
      final current = find.byWidgetPredicate(
        (w) =>
            w is CheckboxListTile &&
            w.key == const Key('grammar-correction-0') &&
            w.onChanged != null,
      );
      await tester.ensureVisible(current);
      await tester.pumpAndSettle();
      await tester.tap(current);
      await tester.pumpAndSettle();
      await app.drive(() => screen.apply(screen.proposals.last));
      expect(
        nodeText(model.workspace['document']),
        'They was here. We received mail.',
      );
      await app.drive(() => screen.history(false));
      expect(model.workspace['document'], original);
      await app.drive(screen.flush);
    },
  );
}
