import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as q;
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_native/src/assistant_review.dart';
import 'package:folio_native/src/core.dart';
import 'package:folio_native/src/workbook_block.dart';
import 'desktop_workflow.dart';

// Calls the actual workspace screen, Codex transport and scoped tool handlers.
// Only this new synthetic session is eligible for the live provider.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(CoreBridge.initialize);
  testWidgets(
    'live selection and attached workbook produce reviewable native controls',
    (tester) async {
      final app = DesktopWorkflow(tester);
      await app.start();
      final screen = app.screen;
      final model = screen.model;
      final id = screen.sheetId;
      app.type('Explain the variance.\nOnly change the first paragraph.');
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
      await app.drive(screen.flush);
      screen.editor.updateSelection(
        const TextSelection.collapsed(offset: 5),
        q.ChangeSource.local,
      );
      screen.attachedRange = await app.drive(
        () => model.core.call({
          'op': 'readRange',
          'sheetId': id,
          'range': 'A1:C2',
        }),
      );
      final revision = model.revision;
      final before = model.workspace['document'];
      screen.prompt.text =
          'Read read_workspace to get the selected paragraph and attachment. '
          'Call read_range for its A1:C2 source. First use present_ui to show '
          'an A2UI v0.9 surface named variance_review (catalog com.folio.office), '
          'a root Column containing Text and a WorkbookRange table for A1:C2. '
          'Then submit one propose_changes with BOTH a cell edit setting B2 to 14500 '
          'and replaceSelection of the current paragraph. State the new plan minus '
          'actual variance in plain digits and cite the sheet name and C2 in the new text. '
          'Keep all other cells and text unchanged. Do not apply anything.';
      try {
        // Keep pumping the Flutter zone while the OS peer streams over stdio.
        // runAsync around the whole send would deadlock the editor flush.
        Object? failure;
        var acknowledged = false;
        final elapsed = Stopwatch()..start();
        unawaited(
          screen.send().then<void>(
            (_) {
              acknowledged = true;
            },
            onError: (Object error) {
              failure = error;
              acknowledged = true;
            },
          ),
        );
        while (!acknowledged || screen.agent.busy) {
          if (elapsed.elapsed > const Duration(seconds: 150)) {
            fail(
              'The attached-workbook turn did not finish within 150 seconds.',
            );
          }
          await tester.pump(const Duration(milliseconds: 35));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 35)),
          );
        }
        expect(failure, isNull);
        expect(tester.takeException(), isNull);
        await tester.pumpAndSettle();
        expect(screen.agent.lastError, isNull);
        expect(screen.assistantUi.surfaces, contains('variance_review'));
        final toggle = find.byKey(const Key('show-assistant-forms'));
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(find.byType(WorkbookBlock), findsWidgets);
        expect(find.text('Latest reply'), findsOneWidget);
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(screen.proposals, hasLength(1));
        final proposal = screen.proposals.single;
        expect(proposal['_selectionBefore'], 'Explain the variance.');
        final replacement = proposal['replaceSelection']['text'] as String;
        expect(replacement, contains('500'));
        expect(replacement, contains('C2'));
        expect(replacement, contains(model.sheets.first['name']));
        expect(find.byType(CalculationReview), findsOneWidget);
        expect(find.text('3000 → 500'), findsOneWidget);
        expect(model.workspace['document'], before);
        expect(model.revision, revision);
        expect(model.snapshot['calculated'][id]['C2'], 3000);
        final apply = find.byKey(const Key('apply-proposal'));
        await tester.ensureVisible(apply);
        await tester.pumpAndSettle();
        await tester.tap(apply);
        await app.until(() => proposal['_status'] == 'applied');
        expect(model.snapshot['calculated'][id]['C2'], 500);
        expect(
          screen.editor.document.toPlainText(),
          contains('$replacement\nOnly change the first paragraph.'),
        );
        await app.drive(() => screen.history(false));
        expect(model.snapshot['calculated'][id]['C2'], 3000);
        expect(model.workspace['document'], before);
        await app.drive(screen.flush);
      } finally {
        screen.agent.close();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    skip: !const bool.fromEnvironment('FOLIO_LIVE_TEST'),
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
