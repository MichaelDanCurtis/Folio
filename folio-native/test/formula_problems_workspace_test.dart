import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_native/src/core.dart';
import 'package:folio_native/src/workspace_file_commands.dart';
import 'desktop_workflow.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(CoreBridge.initialize);
  Finder key(String name) => find.byKey(Key(name));

  testWidgets(
    'review, locate and repair only checked formulas in the active worksheet',
    (t) async {
      final app = DesktopWorkflow(t);
      await app.start();
      final screen = app.screen;
      final model = screen.model;
      await app.drive(() => screen.switchMode(true));
      final id = screen.sheetId;
      await app.drive(
        () => model.mutate({
          'op': 'cells',
          'cells': [
            for (final (a, v) in [
              ('A2', '0'),
              ('B2', '=A2-(-4,3)'),
              ('C2', '=1/0'),
              ('D2', "'#N/A"),
              ('A3', '-3'),
              ('B3', '=A3-(-4,3)'),
              ('C3', '=SUM(1,2)'),
            ])
              {'sheetId': id, 'address': a, 'value': v},
          ],
        }),
      );
      expect(screen.sheetErrorCount, 3);
      final revision = model.revision;
      await t.tap(find.text('Formulas'));
      await t.pumpAndSettle();
      await t.tap(key('error-checking-button'));
      await app.until(() => key('correct-B2').evaluate().isNotEmpty);
      expect(key('correct-B3'), findsOneWidget);
      expect(key('correct-C2'), findsNothing);
      expect(key('locate-D2'), findsNothing);
      expect(find.text('=A2-(-4.3)  →  4.3'), findsOneWidget);
      expect(
        t.widget<FilledButton>(key('apply-decimal-fixes')).onPressed,
        isNull,
      );
      await t.tap(key('correct-B2'));
      await t.pumpAndSettle();
      expect(find.text('Apply selected (1)'), findsOneWidget);
      await t.tap(key('locate-C2'));
      await app.until(() => screen.selectedCell == 'C2');
      expect(model.revision, revision);

      Future<void> open() async {
        await t.tap(key('status-error-checking'));
        await app.until(() => key('correct-B2').evaluate().isNotEmpty);
      }

      await open();
      await t.tap(key('toggle-decimal-fixes'));
      await t.pumpAndSettle();
      expect(find.text('Apply selected (2)'), findsOneWidget);
      await t.tap(key('correct-B3'));
      await t.pumpAndSettle();
      await t.tap(key('apply-decimal-fixes'));
      await app.until(() => key('error-checking-dialog').evaluate().isEmpty);
      expect(model.revision, revision + 1);
      expect(screen.sheetErrorCount, 2);
      expect(model.snapshot['calculated'][id]['B2'], 4.3);
      expect(model.sheets.first['cells']['B3'], '=A3-(-4,3)');
      expect(model.snapshot['calculated'][id]['C3'], 3.0);
      await app.drive(() => screen.history(false));
      expect(screen.sheetErrorCount, 3);

      await open();
      await t.tap(key('toggle-decimal-fixes'));
      await t.pumpAndSettle();
      await app.cell('A2', '6');
      expect(key('error-checking-notice'), findsOneWidget);
      expect(
        t.widget<FilledButton>(key('apply-decimal-fixes')).onPressed,
        isNull,
      );
      await t.tap(find.widgetWithText(TextButton, 'Close'));
      await t.pumpAndSettle();
      expect(model.sheets.first['cells']['B2'], '=A2-(-4,3)');
      await open();
      await t.tap(key('toggle-decimal-fixes'));
      await t.pumpAndSettle();
      await t.tap(key('apply-decimal-fixes'));
      await app.until(() => screen.sheetErrorCount == 1);
      expect(model.snapshot['calculated'][id]['B2'], 10.3);
      expect(model.snapshot['calculated'][id]['B3'], closeTo(1.3, 1e-12));
      await app.drive(() => screen.history(false));
      expect(screen.sheetErrorCount, 3);
      await app.drive(() => screen.history(true));
      expect(screen.sheetErrorCount, 1);
      await app.drive(model.flush);
      expect(t.takeException(), isNull);
    },
    variant: TargetPlatformVariant({TargetPlatform.macOS}),
  );

  final corpus = Platform.environment['FOLIO_DECIMAL_SAMPLE'];
  testWidgets(
    'repair a copy of the 16 comma decimals and reopen the exported Excel file',
    (t) async {
      final app = DesktopWorkflow(t);
      await app.start();
      final original = File(corpus!);
      final bytes = original.readAsBytesSync();
      final sample = original.copySync('${app.root.path}/Sample.xlsx');
      app.picked = sample.path;
      await app.command(WorkspaceFileCommand.open);
      final screen = app.screen;
      expect(screen.sheetErrorCount, 16);
      await t.tap(key('status-error-checking'));
      await app.until(() => key('toggle-decimal-fixes').evaluate().isNotEmpty);
      await t.tap(key('toggle-decimal-fixes'));
      await t.pumpAndSettle();
      expect(find.text('Apply selected (16)'), findsOneWidget);
      await t.tap(key('apply-decimal-fixes'));
      final notice = key('error-checking-notice');
      await app.until(
        () =>
            screen.sheetErrorCount == 0 ||
            notice.evaluate().isNotEmpty ||
            key('error-checking-dialog').evaluate().isEmpty,
      );
      expect(
        notice,
        findsNothing,
        reason: notice.evaluate().isNotEmpty
            ? t.widget<Text>(notice).data
            : null,
      );
      expect(screen.sheetErrorCount, 0);
      final output = File('${app.root.path}/Reviewed.xlsx');
      app.picked = output.path;
      await app.command(WorkspaceFileCommand.saveAs);
      expect(output.existsSync(), isTrue);
      // A different path forces an import even if the saved tab is still open.
      final copy = output.copySync('${app.root.path}/Reopened.xlsx');
      app.picked = copy.path;
      final savedModel = app.screen.model;
      await app.command(WorkspaceFileCommand.openInNewTab);
      expect(app.screen.model, isNot(same(savedModel)));
      final sheet = app.screen.model.sheets.first;
      final results = app.screen.model.snapshot['calculated'][sheet['id']];
      for (var i = 6; i <= 21; i++) {
        final expected = double.parse(sheet['cells']['L$i'] as String) + 4.3;
        expect(results['M$i'], closeTo(expected, 1e-9));
        expect(sheet['cached']['M$i'], closeTo(expected, 1e-9));
        expect(sheet['cells']['M$i'], isNot(contains(',')));
      }
      expect(app.screen.sheetErrorCount, 0);
      expect(original.readAsBytesSync(), bytes);
      expect(sample.readAsBytesSync(), bytes);
      expect(t.takeException(), isNull);
    },
    skip: corpus == null,
    variant: TargetPlatformVariant({TargetPlatform.macOS}),
  );
}
