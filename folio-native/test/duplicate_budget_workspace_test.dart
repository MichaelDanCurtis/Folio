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
    'a copied budget has its own named costs, supports Undo, and saves independently',
    (t) async {
      final app = DesktopWorkflow(t);
      await app.start();
      final input = File(
        'test/fixtures/structure.xlsx',
      ).copySync('${app.root.path}/Start.xlsx');
      final original = input.readAsBytesSync();
      app.picked = input.path;
      await app.command(WorkspaceFileCommand.open);
      final screen = app.screen, model = screen.model;
      final source = screen.sheetId;
      expect(screen.currentSheet['name'], 'Budget');
      await app.cell('G2', '=SUM(LocalCosts)');
      expect(model.snapshot['calculated'][source]['G2'], 10000);
      final before = model.revision;
      await t.tap(key('sheet-actions'));
      await t.pumpAndSettle();
      await t.tap(key('sheet-duplicate'));
      await app.until(
        () => model.sheets.length == 3 && screen.sheetId != source,
      );
      final copy = screen.sheetId;
      expect(model.revision, before + 1);
      expect(screen.currentSheet['name'], 'Budget (2)');
      expect(
        screen.currentSheet['mergedRanges'],
        model.sheets.first['mergedRanges'],
      );
      await app.drive(() => screen.history(false));
      expect(model.sheets.length, 2);
      await app.drive(() => screen.history(true));
      await t.tap(key('sheet-tab-$copy'));
      await app.until(() => screen.sheetId == copy);
      await t.tap(find.text('Formulas'));
      await t.pumpAndSettle();
      await t.tap(key('name-manager-button'));
      await app.until(
        () => key('name-row-LocalCosts-$copy').evaluate().isNotEmpty,
      );
      expect(key('name-row-LocalCosts-$source'), findsOneWidget);
      expect(key('name-row-Costs-workbook'), findsOneWidget);
      expect(find.textContaining('Budget (2)'), findsWidgets);
      await t.tap(find.widgetWithText(TextButton, 'Close'));
      await t.pumpAndSettle();
      await app.cell('B2', '400');
      expect(model.snapshot['calculated'][source]['G2'], 10000);
      expect(model.snapshot['calculated'][copy]['G2'], 8000);
      final out = File('${app.root.path}/Two budgets.xlsx');
      app.picked = out.path;
      await app.command(WorkspaceFileCommand.saveAs);
      app.picked = out.copySync('${app.root.path}/Reopened.xlsx').path;
      await app.command(WorkspaceFileCommand.openInNewTab);
      final fresh = app.screen.model;
      expect(fresh, isNot(same(model)));
      expect(fresh.sheets.map((s) => s['name']), [
        'Budget',
        'Budget (2)',
        'Inputs',
      ]);
      expect(fresh.sheets[1]['cached']['G2'], 8000);
      expect(fresh.snapshot['calculated'][fresh.sheets[1]['id']]['G2'], 8000);
      expect(fresh.snapshot['calculated'][fresh.sheets[0]['id']]['G2'], 10000);
      expect(input.readAsBytesSync(), original);
      expect(t.takeException(), isNull);
    },
    variant: TargetPlatformVariant({TargetPlatform.macOS}),
  );
}
