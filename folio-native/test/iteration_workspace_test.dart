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
    'inspect a cycle, validate and apply settings, undo, redo, and reopen XLSX',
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
            for (final (address, value) in [
              ('C5', '=(C5+B5)/2'),
              ('B5', '8'),
              ('D5', '=IFERROR(C5*3,-5)'),
            ])
              {'sheetId': id, 'address': address, 'value': value},
          ],
        }),
      );
      final revision = model.revision;
      expect(find.text('Circular reference'), findsOneWidget);
      Future<void> open() async {
        await t.tap(key('status-iteration'));
        await app.until(() => key('iteration-dialog').evaluate().isNotEmpty);
      }

      Future<void> apply() async {
        await t.tap(key('iteration-apply'));
        await t.pump();
        await app.until(
          () =>
              key('iteration-dialog').evaluate().isEmpty ||
              key('iteration-error').evaluate().isNotEmpty,
        );
        expect(
          key('iteration-error'),
          findsNothing,
          reason: key('iteration-error').evaluate().isEmpty
              ? null
              : t.widget<Text>(key('iteration-error')).data,
        );
      }

      await open();
      await t.tap(key('iteration-go'));
      await app.until(() => screen.selectedCell == 'C5');
      expect(model.revision, revision);
      await t.tap(find.text('Formulas'));
      await t.pumpAndSettle();
      await t.tap(key('calculation-options-button'));
      await app.until(() => key('iteration-enabled').evaluate().isNotEmpty);
      expect(t.widget<TextField>(key('iteration-steps')).enabled, isFalse);
      await t.tap(key('iteration-enabled'));
      await t.pumpAndSettle();
      await t.enterText(key('iteration-steps'), '0');
      await t.tap(key('iteration-apply'));
      await t.pumpAndSettle();
      expect(key('iteration-error'), findsOneWidget);
      expect(model.revision, revision);
      await t.enterText(key('iteration-steps'), '3');
      await t.enterText(key('iteration-change'), 'NaN');
      await t.tap(key('iteration-apply'));
      await t.pumpAndSettle();
      expect(find.textContaining('Maximum change must'), findsOneWidget);
      await t.enterText(key('iteration-change'), '0.001');
      await apply();
      expect(
        find.text('Iteration limit'),
        findsOneWidget,
        reason: model.snapshot['iteration'].toString(),
      );
      expect(model.snapshot['calculated'][id]['C5'], 7);
      expect(model.snapshot['calculated'][id]['D5'], 21);
      expect(model.revision, revision + 1);
      await app.drive(() => screen.history(false));
      expect(find.text('Circular reference'), findsOneWidget);
      expect(model.snapshot['calculated'][id]['D5'], -5);
      await app.drive(() => screen.history(true));
      expect(
        find.text('Iteration limit'),
        findsOneWidget,
        reason: model.snapshot['iteration'].toString(),
      );
      await open();
      await t.enterText(key('iteration-steps'), '200');
      await apply();
      expect(find.text('Converged'), findsOneWidget);
      expect(model.snapshot['calculated'][id]['C5'], closeTo(8.0, 0.001));
      await open();
      expect(
        t.widget<TextField>(key('iteration-steps')).controller?.text,
        '200',
      );
      await t.tap(key('iteration-cancel'));
      await t.pumpAndSettle();
      final output = File('${app.root.path}/Loop.xlsx');
      app.picked = output.path;
      await app.command(WorkspaceFileCommand.saveAs);
      expect(output.existsSync(), isTrue);
      app.picked = output.copySync('${app.root.path}/Reopen.xlsx').path;
      await app.command(WorkspaceFileCommand.openInNewTab);
      final again = app.screen.model;
      expect(again, isNot(same(model)));
      expect(again.snapshot['iteration']['settings']['enabled'], true);
      expect(again.snapshot['iteration']['settings']['maxSteps'], 200);
      expect(again.sheets.first['cached']['C5'], closeTo(8.0, 0.001));
      expect(find.text('Converged'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
    variant: TargetPlatformVariant({TargetPlatform.macOS}),
  );

  final sample = Platform.environment['FOLIO_ITERATION_SAMPLE'];
  testWidgets(
    'open an unmodified Excel iteration example and inspect its limits',
    (t) async {
      final app = DesktopWorkflow(t);
      await app.start();
      final copy = File(sample!).copySync('${app.root.path}/Original.xlsx');
      final bytes = copy.readAsBytesSync();
      app.picked = copy.path;
      await app.command(WorkspaceFileCommand.open);
      final screen = app.screen;
      final model = screen.model;
      final values = model.snapshot['calculated'][screen.sheetId];
      expect(values['E5'], closeTo(4 / 3, 0.001));
      expect(values['E6'], closeTo(22 / 3, 0.001));
      expect(find.text('Converged'), findsOneWidget);
      await t.tap(key('status-iteration'));
      await app.until(() => key('iteration-dialog').evaluate().isNotEmpty);
      expect(t.widget<CheckboxListTile>(key('iteration-enabled')).value, true);
      expect(
        t.widget<TextField>(key('iteration-steps')).controller?.text,
        '100',
      );
      expect(
        t.widget<TextField>(key('iteration-change')).controller?.text,
        '0.001',
      );
      await t.tap(key('iteration-go'));
      await app.until(() => screen.selectedCell == 'E5');
      expect(copy.readAsBytesSync(), bytes);
      expect(t.takeException(), isNull);
    },
    skip: sample == null,
    variant: TargetPlatformVariant({TargetPlatform.macOS}),
  );
}
