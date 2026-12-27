import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as q;
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_native/src/assistant_review.dart';
import 'package:folio_native/src/core.dart';
import 'package:folio_native/src/working_files.dart';
import 'package:folio_native/src/workspace_file_commands.dart';
import 'desktop_workflow.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(CoreBridge.initialize);
  testWidgets(
    'connected report keeps the approved calculation and source through restart and export',
    (tester) async {
      final app = DesktopWorkflow(tester);
      await app.start();
      final screen = app.screen;
      final model = screen.model;
      final id = screen.sheetId;
      final name = model.sheets.first['name'] as String;
      final tool = screen.agent.onTool;
      const old = 'Explain the variance.';
      final revised = 'The revised variance is 500 ($name!C2).';
      app.type('$old\nKeep this line.');
      await app.drive(screen.flush);
      await app.drive(
        () => model.mutate({
          'op': 'cells',
          'cells': [
            for (final e in {
              'A1': 'Plan',
              'B1': 'Actual',
              'C1': 'Variance',
              'A2': '15000',
              'B2': '12000',
              'C2': '=A2-B2',
            }.entries)
              {'sheetId': id, 'address': e.key, 'value': e.value},
          ],
        }),
      );
      final before = model.revision;
      screen.editor.updateSelection(
        const TextSelection.collapsed(offset: 3),
        q.ChangeSource.local,
      );
      screen.attachedRange = await app.drive(
        () => model.core.call({
          'op': 'readRange',
          'sheetId': id,
          'range': 'A1:C2',
        }),
      );
      Future<void> stage() async {
        final context = await app.drive(() => tool('read_workspace', {}));
        expect(context['selection']['text'], old);
        final source = await app.drive(
          () => tool('read_range', {'sheetId': id, 'range': 'A1:C2'}),
        );
        expect(source['formulas']['C2'], '=A2-B2');
        expect(source['rows'][1][2], 3000);
        await app.drive(
          () => tool('propose_changes', {
            'baseRevision': before,
            'summary': 'Revise actuals and report the new variance.',
            'replaceSelection': {'expectedText': old, 'text': revised},
            'cells': [
              {'sheetId': id, 'address': 'B2', 'value': '14500'},
            ],
            'linkedBlock': {
              'title': 'Plan and actuals',
              'sheetId': id,
              'range': 'A1:C2',
              'mode': 'table',
            },
          }),
        );
      }

      await stage();
      await app.drive(
        () => tool('present_ui', {
          'messages': [
            {
              'version': 'v0.9',
              'createSurface': {
                'surfaceId': 'variance',
                'catalogId': 'com.folio.office',
              },
            },
            {
              'version': 'v0.9',
              'updateComponents': {
                'surfaceId': 'variance',
                'components': [
                  {
                    'id': 'root',
                    'component': 'Column',
                    'children': ['caption', 'table'],
                  },
                  {
                    'id': 'caption',
                    'component': 'Text',
                    'text': 'Compare the budget figures',
                  },
                  {
                    'id': 'table',
                    'component': 'WorkbookRange',
                    'sheetId': id,
                    'range': 'A1:C2',
                    'title': 'Source values',
                    'mode': 'table',
                  },
                ],
              },
            },
          ],
        }),
      );
      await tester.pumpAndSettle();
      final toggle = find.byKey(const Key('show-assistant-forms'));
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(find.text('Latest reply'), findsOneWidget);
      expect(screen.chatScroll.offset, 0);
      expect(find.text('Compare the budget figures'), findsOneWidget);
      expect(find.text('Source values'), findsOneWidget);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(find.text('Forms (1)'), findsOneWidget);
      expect(find.byType(CalculationReview), findsOneWidget);
      expect(find.text('3000 → 500'), findsOneWidget);
      expect(find.text('12000 → 14500'), findsOneWidget);
      expect(model.revision, before);
      expect(model.snapshot['calculated'][id]['C2'], 3000);
      expect(screen.editor.document.toPlainText(), contains(old));
      Future<void> press(Finder item) async {
        await tester.ensureVisible(item);
        await tester.pumpAndSettle();
        await tester.tap(item);
        await tester.pumpAndSettle();
      }

      await press(find.text('Dismiss'));
      expect(screen.proposals.single['_status'], 'dismissed');
      expect(find.byType(CalculationReview), findsNothing);
      expect(model.revision, before);
      await app.drive(
        () => expectLater(
          screen.apply(screen.proposals.single),
          throwsStateError,
        ),
      );
      await stage();
      await press(find.byKey(ValueKey('effect-$id-C2')));
      await app.until(() => screen.spreadsheet && screen.selectedCell == 'C2');
      expect(model.revision, before);
      await app.drive(() => screen.switchMode(false));
      await press(find.byKey(const Key('apply-proposal')));
      await app.until(
        () =>
            screen.proposals.last['_status'] == 'applied' ||
            find.byType(SnackBar).evaluate().isNotEmpty,
      );
      expect(
        screen.proposals.last['_status'],
        'applied',
        reason: tester
            .widgetList<Text>(
              find.descendant(
                of: find.byType(SnackBar),
                matching: find.byType(Text),
              ),
            )
            .map((t) => t.data)
            .join(' '),
      );
      expect(model.revision, before + 1);
      expect(model.snapshot['calculated'][id]['C2'], 500);
      expect(
        screen.editor.document.toPlainText(),
        contains('$revised\nKeep this line.'),
      );
      expect(
        model.workspace['document']['content'].last['type'],
        'workbookBlock',
      );
      await app.drive(() => screen.history(false));
      expect(model.snapshot['calculated'][id]['C2'], 3000);
      expect(screen.editor.document.toPlainText(), contains(old));
      expect(
        model.workspace['document']['content'].last['type'],
        isNot('workbookBlock'),
      );
      await app.drive(() => screen.history(true));
      expect(model.snapshot['calculated'][id]['C2'], 500);
      expect(screen.editor.document.toPlainText(), contains(revised));

      final path = '${app.root.path}/Connected.folio';
      app.picked = path;
      expect(
        await app.drive(
          () => screen.saveWorkingFileAs(kind: WorkingFileKind.folio),
        ),
        isTrue,
      );
      expect(await app.drive(app.host.prepareCloseAll), isTrue);
      await app.stop();
      await app.launch();
      void check() {
        expect(app.screen.proposals, isEmpty);
        expect(app.screen.agent.messages, isEmpty);
        expect(app.screen.assistantUi.surfaces, isEmpty);
        expect(app.screen.editor.document.toPlainText(), contains(revised));
        expect(app.screen.model.snapshot['calculated'][id]['C2'], 500);
        final source = app.screen.model.workspace['document']['content'].last;
        expect(source['type'], 'workbookBlock');
        expect(source['attrs']['sheetId'], id);
        expect(source['attrs']['range'], 'A1:C2');
      }

      check();
      // Discard the recovery session. Open the explicitly saved file.
      await app.command(WorkspaceFileCommand.closeTab);
      app.picked = path;
      await app.command(WorkspaceFileCommand.open);
      check();
      for (final format in ['docx', 'xlsx']) {
        await app.drive(
          () => app.screen.model.core.call({
            'op': 'exportOffice',
            'format': format,
            'path': '${app.root.path}/Connected.$format',
          }),
        );
      }
      final output = Platform.environment['FOLIO_CONNECTED_OUTPUT'];
      if (output != null && output.isNotEmpty) {
        final folder = Directory(output);
        expect(folder.existsSync(), isFalse, reason: 'Use a new directory.');
        folder.createSync(recursive: true);
        for (final extension in ['folio', 'docx', 'xlsx']) {
          File(
            '${app.root.path}/Connected.$extension',
          ).copySync('$output/Connected.$extension');
        }
      }
      expect(await app.drive(app.host.prepareCloseAll), isTrue);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
