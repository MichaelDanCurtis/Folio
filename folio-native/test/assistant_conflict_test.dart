import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as q;
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_native/src/agent.dart';
import 'package:folio_native/src/assistant_review.dart';
import 'package:folio_native/src/core.dart';
import 'package:folio_native/src/document_anchor.dart';
import 'desktop_workflow.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(CoreBridge.initialize);

  test('only an unavailable OpenAI model uses the visible account default', () {
    const models = [
      {'model': 'internal', 'hidden': true, 'isDefault': true},
      {'model': 'available', 'isDefault': true},
      {'model': 'custom', 'id': 'also-visible'},
    ];
    expect(accountModel('openai', 'missing', models), 'available');
    expect(accountModel('openai', 'custom', models), 'custom');
    expect(accountModel('openai', 'also-visible', models), 'also-visible');
    expect(accountModel('openai', 'configured', models.take(1)), 'configured');
    expect(accountModel('openai', 'configured', []), 'configured');
    expect(accountModel('local', 'custom-model', models), 'custom-model');
    expect(accountModel(null, null, models), isNull);
  });

  test(
    'assistant input cannot supply commands, file paths or a hidden replacement',
    () {
      for (final field in [
        'op',
        'session',
        'path',
        'document',
        'textEdits',
        '_workspaceId',
        '_status',
      ]) {
        expect(
          () => validateAssistantCall('read_range', {
            'sheetId': 'sheet-1',
            'range': 'A1',
            field: 'ignored',
          }),
          throwsFormatException,
        );
        expect(
          () => validateAssistantCall('propose_changes', {
            'baseRevision': 4,
            'summary': 'Review',
            'appendParagraphs': ['Visible'],
            field: 'ignored',
          }),
          throwsFormatException,
        );
      }
      expect(
        () => validateAssistantCall('propose_changes', {
          'baseRevision': 4,
          'summary': 'Review',
          'cells': [
            {'sheetId': 's', 'address': 'A1', 'value': '5', 'path': 'hidden'},
          ],
        }),
        throwsFormatException,
      );
    },
  );

  testWidgets(
    'a frozen paragraph and a formula source are reviewed, refreshed and undone as one edit',
    (tester) async {
      final app = DesktopWorkflow(tester);
      await app.start();
      final screen = app.screen;
      final model = screen.model;
      final tool = screen.agent.onTool;
      const passage = 'Explain the variance.';
      app.type('$passage\nKeep this line.');
      await app.cell('A1', '15000');
      await app.cell('B1', '12000');
      await app.cell('C1', '=A1-B1');
      await app.cell('D1', '=1/0');
      await app.drive(screen.flush);
      void selectParagraph() {
        screen.editor.updateSelection(
          const TextSelection.collapsed(offset: 4),
          q.ChangeSource.local,
        );
        screen.anchor = DocumentAnchor.capture(
          screen.editor,
          model.revision,
          model.workspace['id'],
        );
      }

      selectParagraph();
      final attached = await app.drive(
        () => model.core.call({
          'op': 'readRange',
          'sheetId': screen.sheetId,
          'range': 'A1:C1',
        }),
      );
      screen.attachedRange = attached;
      final context = await app.drive(() => tool('read_workspace', {}));
      expect(context['selection']['text'], passage);
      expect(context['attachedRange']['formulas']['C1'], '=A1-B1');
      expect(context['attachedRange']['rows'][0][2], 3000);
      final cells = await app.drive(
        () => tool('read_range', {'sheetId': screen.sheetId, 'range': 'C1:D1'}),
      );
      expect(cells['errorCells'], ['D1']);
      expect(cells['calculationGeneration'], context['calculationGeneration']);
      final before = model.revision;
      // A move alone must never redirect a tool call to a different paragraph.
      screen.editor.updateSelection(
        const TextSelection.collapsed(offset: 28),
        q.ChangeSource.local,
      );
      final again = await app.drive(() => tool('read_workspace', {}));
      expect(again['selection']['text'], passage);
      Future<void> propose(String text) async {
        await app.drive(
          () => tool('propose_changes', {
            'summary': 'Update the variance and mark the budget reviewed.',
            'baseRevision': model.revision,
            'replaceSelection': {'expectedText': passage, 'text': text},
            'cells': [
              {'sheetId': screen.sheetId, 'address': 'E1', 'value': 'Reviewed'},
            ],
          }),
        );
      }

      await propose('Variance 3000 (Sheet 1!C1).');
      expect(model.revision, before);
      final old = screen.proposals.single;
      expect(old.containsKey('_before'), isFalse);
      expect(screen.editor.document.toPlainText(), contains(passage));
      await app.cell('B1', '14500');
      await app.drive(screen.flush);
      expect(find.byType(AssistantConflict), findsOneWidget);
      expect(
        find.textContaining('3000  =A1-B1 → 500  =A1-B1', findRichText: true),
        findsWidgets,
      );
      final apply = find.byKey(const Key('apply-proposal'));
      expect(tester.widget<FilledButton>(apply).onPressed, isNull);
      await app.drive(() => expectLater(screen.apply(old), throwsStateError));
      expect(model.sheets.first['cells']['E1'], isNull);
      selectParagraph();
      final source = find.descendant(
        of: find.byType(AssistantConflict),
        matching: find.textContaining('!A1:C1 · r'),
      );
      await tester.ensureVisible(source);
      await tester.pumpAndSettle();
      await tester.tap(source);
      await app.until(() => screen.spreadsheet);
      final refresh = find.byKey(const Key('refresh-assistant-context'));
      await tester.ensureVisible(refresh);
      await tester.pumpAndSettle();
      await tester.tap(refresh);
      await app.until(() => old['_status'] == 'dismissed');
      expect(screen.spreadsheet, isFalse);
      expect(screen.anchor?.text, passage);
      expect(screen.attachedRange!['rows'][0][2], 500);
      expect(screen.agent.messages, isEmpty);
      expect(screen.editor.document.toPlainText(), contains(passage));
      expect(model.sheets.first['cells']['E1'], isNull);
      await app.drive(() => tool('read_workspace', {}));
      await propose('Variance 500 (Sheet 1!C1).');
      final revision = model.revision;
      final latest = screen.proposals.last;
      await app.drive(() => screen.apply(latest));
      expect(model.revision, revision + 1);
      expect(model.sheets.first['cells']['E1'], 'Reviewed');
      expect(
        screen.editor.document.toPlainText(),
        contains('Variance 500 (Sheet 1!C1).\nKeep this line.'),
      );
      await app.drive(
        () => expectLater(screen.apply(latest), throwsStateError),
      );
      await app.drive(() => screen.history(false));
      expect(model.sheets.first['cells']['E1'], isNull);
      expect(
        screen.editor.document.toPlainText(),
        contains('$passage\nKeep this line.'),
      );
      await app.drive(() => screen.history(true));
      expect(model.sheets.first['cells']['E1'], 'Reviewed');
      expect(screen.editor.document.toPlainText(), contains('Variance 500'));
      await app.drive(screen.flush);
    },
  );

  testWidgets(
    'a deleted paragraph blocks a late tool and recalculation blocks Apply at the same revision',
    (tester) async {
      final app = DesktopWorkflow(tester);
      await app.start();
      final screen = app.screen;
      final model = screen.model;
      final tool = screen.agent.onTool;
      app.type('Prior wording.');
      await app.drive(screen.flush);
      final context = await app.drive(() => tool('read_workspace', {}));
      screen.editor.replaceText(
        0,
        14,
        '',
        const TextSelection.collapsed(offset: 0),
      );
      await app.drive(screen.flush);
      expect(find.text('Original passage'), findsOneWidget);
      expect(find.text('(passage removed)'), findsOneWidget);
      await app.drive(
        () => expectLater(
          tool('propose_changes', {
            'baseRevision': context['revision'],
            'summary': 'Rewrite',
            'replaceSelection': {
              'expectedText': 'Prior wording.',
              'text': 'Updated.',
            },
          }),
          throwsStateError,
        ),
      );
      expect(screen.proposals, isEmpty);
      expect(screen.editor.document.toPlainText().trim(), isEmpty);
      final blocked = tester.widget<AssistantConflict>(
        find.byType(AssistantConflict),
      );
      await app.drive(() => screen.refreshAssistantContext(blocked.request));
      expect(find.byType(AssistantConflict), findsNothing);
      await app.drive(() => tool('read_workspace', {}));
      final revision = model.revision;
      await app.drive(
        () => tool('propose_changes', {
          'baseRevision': revision,
          'summary': 'Add a heading',
          'appendParagraphs': ['Results'],
        }),
      );
      final proposal = screen.proposals.single;
      await app.drive(screen.recalculate);
      expect(model.revision, revision);
      expect(find.text('The workbook recalculated.'), findsOneWidget);
      await app.drive(
        () => expectLater(screen.apply(proposal), throwsStateError),
      );
      expect(screen.editor.document.toPlainText().trim(), isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a changed attachment invalidates a proposal and changing files expires refresh',
    (tester) async {
      final app = DesktopWorkflow(tester);
      await app.start();
      final screen = app.screen;
      final model = screen.model;
      final tool = screen.agent.onTool;
      app.type('Existing line.');
      await app.cell('A1', '=NA()');
      await app.cell('B1', '="#N/A"');
      await app.drive(screen.flush);
      final original = await app.drive(
        () => model.core.call({
          'op': 'readRange',
          'sheetId': screen.sheetId,
          'range': 'A1:B1',
        }),
      );
      expect(original['errorCells'], ['A1']);
      expect(
        model.snapshot['formatted'][screen.sheetId]['A1']['isError'],
        isTrue,
      );
      expect(sourceComparison(original, model, compare: false), [
        'A1  Error  #N/A  =NA()',
        'B1  #N/A  ="#N/A"',
      ]);
      screen.attachedRange = original;
      final context = await app.drive(() => tool('read_workspace', {}));
      await app.drive(
        () => tool('propose_changes', {
          'baseRevision': context['revision'],
          'summary': 'Add a note',
          'appendParagraphs': ['Review the missing value.'],
        }),
      );
      final proposal = screen.proposals.single;
      screen.attachedRange = null;
      await app.drive(
        () => expectLater(screen.apply(proposal), throwsStateError),
      );
      await tester.pumpAndSettle();
      final blocked = tester.widget<AssistantConflict>(
        find.byType(AssistantConflict),
      );
      expect(blocked.reason, 'The attached range changed.');
      expect(model.revision, context['revision']);
      await app.cell('A1', '="#N/A"');
      await app.drive(screen.flush);
      expect(sourceComparison(original, model, compare: true), [
        'A1  Error  #N/A  =NA() → #N/A  ="#N/A"',
      ]);
      expect(
        model.snapshot['formatted'][screen.sheetId]['A1']['isError'],
        isNot(isTrue),
      );
      final opening = screen.newWorkspace();
      await app.until(() => find.text('Don’t Save').evaluate().isNotEmpty);
      await tester.tap(find.text('Don’t Save').last);
      await app.drive(() => opening);
      await app.drive(() => screen.refreshAssistantContext(blocked.request));
      expect(screen.attachedRange, isNull);
      expect(screen.proposals, isEmpty);
      expect(screen.prompt.text, isEmpty);
      expect(screen.editor.document.toPlainText().trim(), isEmpty);
    },
  );
}
