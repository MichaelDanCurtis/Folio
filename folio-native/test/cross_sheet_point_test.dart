import 'dart:io';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_native/src/core.dart';
import 'package:folio_native/src/sheet_formula_point.dart';
import 'package:folio_native/src/workspace_file_commands.dart';
import 'desktop_workflow.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(CoreBridge.initialize);
  Finder key(String id) => find.byKey(Key(id));

  test(
    'formula prefixes quote apostrophes, address-like names, and non-ASCII text',
    () {
      expect(pointSheetPrefix(null), '');
      expect(pointSheetPrefix('Forecast'), 'Forecast!');
      expect(pointSheetPrefix('Budget2026'), 'Budget2026!');
      expect(pointSheetPrefix("May's sales"), "'May''s sales'!");
      expect(pointSheetPrefix('Résumé'), "'Résumé'!");
      expect(pointSheetPrefix('Q1'), "'Q1'!");
      expect(pointSheetPrefix('R1C1'), "'R1C1'!");
    },
  );

  Future<(DesktopWorkflow, String, String)> start(WidgetTester t) async {
    final app = DesktopWorkflow(t);
    await app.start();
    final screen = app.screen, model = screen.model;
    await app.drive(() => screen.switchMode(true));
    final home = screen.sheetId;
    await app.drive(() => model.mutate({'op': 'addSheet'}));
    final other = model.sheets.last['id'] as String;
    await app.drive(
      () => model.mutate({
        'op': 'structure',
        'action': 'rename',
        'name': "May's sales",
        'sheetId': other,
        'baseRevision': model.revision,
      }),
    );
    await app.drive(
      () => model.mutate({
        'op': 'cells',
        'cells': [
          for (final (a, v) in [
            ('B2', '10'),
            ('B3', '20'),
            ('B4', '30'),
            ('C2', '40'),
          ])
            {'sheetId': other, 'address': a, 'value': v},
          {'sheetId': home, 'address': 'B2', 'value': '5'},
        ],
      }),
    );
    await t.tap(key('cell-D2'));
    await app.until(() => screen.selectedCell == 'D2');
    return (app, home, other);
  }

  Future<void> tab(WidgetTester t, String id) async {
    await t.tap(key('sheet-tab-$id'));
    await t.pumpAndSettle();
  }

  testWidgets(
    'in-cell pointing uses a different worksheet, preserves selection and saves once',
    (t) async {
      final (app, home, other) = await start(t);
      final screen = app.screen;
      final model = screen.model;
      final rev = model.revision;
      final view = screen.sheetKey.currentState!;
      await t.sendKeyEvent(LogicalKeyboardKey.equal);
      await t.pumpAndSettle();
      expect(view.cellController.text, '=');
      await tab(t, other);
      expect(find.byKey(const Key('reference-notice')), findsOneWidget);
      expect(screen.sheetId, home);
      expect(screen.selectedCell, 'D2');
      expect(view.formulaController.text, '=');
      expect(view.formulaFocus.hasFocus, isTrue);
      expect(model.revision, rev);
      await t.tap(key('cell-B2'));
      await t.pumpAndSettle();
      expect(view.formulaController.text, "='May''s sales'!B2");
      expect(view.shownEditMode, EditMode.point);
      await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await t.pumpAndSettle();
      expect(view.formulaController.text, "='May''s sales'!B2:B3");
      await t.tap(key('cell-C2'));
      await t.pumpAndSettle();
      expect(view.formulaController.text, "='May''s sales'!C2");
      await t.enterText(key('formula'), "='May''s sales'!C2+");
      await t.tap(key('reference-return'));
      await t.pumpAndSettle();
      await t.tap(key('cell-B2'));
      await t.pumpAndSettle();
      expect(view.formulaController.text, "='May''s sales'!C2+B2");
      expect(model.revision, rev);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await app.until(() => screen.selectedCell == 'D3');
      expect(screen.sheetId, home);
      expect(model.snapshot['calculated'][home]['D2'], 45);
      expect(model.sheets.last['cells']['C2'], '40');
      expect(model.revision, rev + 1);
      await app.drive(() => screen.history(false));
      expect(model.sheets.first['cells']['D2'], isNull);
      await app.drive(() => screen.history(true));
      expect(model.snapshot['calculated'][home]['D2'], 45);
      await app.drive(model.flush);
      expect(t.takeException(), isNull);
    },
    variant: TargetPlatformVariant({TargetPlatform.macOS}),
  );

  testWidgets(
    'formula bar chooses a range by dragging, keeps trailing text, persists and recalculates',
    (t) async {
      final (app, home, other) = await start(t);
      final screen = app.screen, model = screen.model;
      final view = screen.sheetKey.currentState!;
      final revision = model.revision;
      await t.enterText(key('formula'), '=SUM()+1');
      view.formulaController.selection = const TextSelection.collapsed(
        offset: 5,
      );
      await tab(t, other);
      expect(key('reference-notice'), findsOneWidget);
      final pointer = await t.startGesture(
        t.getCenter(key('cell-B4')),
        kind: PointerDeviceKind.mouse,
      );
      await t.pump();
      await pointer.moveTo(t.getCenter(key('cell-B2')));
      await pointer.up();
      await t.pumpAndSettle();
      expect(view.formulaController.text, "=SUM('May''s sales'!B2:B4)+1");
      for (final range in [
        r'$B$2:$B$4',
        r'B$2:B$4',
        r'$B2:$B4',
        'B2:B4',
        r'$B$2:$B$4',
      ]) {
        await t.sendKeyEvent(LogicalKeyboardKey.f4);
        await t.pumpAndSettle();
        expect(view.formulaController.text, "=SUM('May''s sales'!$range)+1");
      }
      expect(model.revision, revision);
      await t.tap(key('reference-accept'));
      await app.until(() => screen.selectedCell == 'D3');
      expect(screen.sheetId, home);
      expect(model.snapshot['calculated'][home]['D2'], 61);
      final output = File('${app.root.path}/Across.xlsx');
      app.picked = output.path;
      await app.command(WorkspaceFileCommand.saveAs);
      app.picked = output.copySync('${app.root.path}/Again.xlsx').path;
      await app.command(WorkspaceFileCommand.openInNewTab);
      final reopened = app.screen.model;
      final id = reopened.sheets.first['id'];
      expect(reopened, isNot(same(model)));
      expect(reopened.snapshot['calculated'][id]['D2'], 61);
      expect(
        reopened.sheets.first['cells']['D2'],
        r"=SUM('May''s sales'!$B$2:$B$4)+1",
      );
      expect(reopened.sheets.first['cached']['D2'], 61);
      await app.drive(
        () => reopened.mutate({
          'op': 'cells',
          'cells': [
            {
              'sheetId': reopened.sheets.last['id'],
              'address': 'B2',
              'value': '55',
            },
          ],
        }),
      );
      expect(reopened.snapshot['calculated'][id]['D2'], 106);
      await app.drive(reopened.flush);
      expect(t.takeException(), isNull);
    },
    variant: TargetPlatformVariant({TargetPlatform.macOS}),
  );

  testWidgets(
    'returning, canceling and entering keep a distant destination in view',
    (t) async {
      final (app, home, other) = await start(t);
      final screen = app.screen, model = screen.model;
      final view = screen.sheetKey.currentState!;
      await app.drive(() => view.goTo('AN1000'));
      await t.pumpAndSettle();
      expect(key('cell-AN1000').hitTestable(), findsOneWidget);
      final initial = model.revision;
      for (final action in [
        'Return to cell',
        'reference-cancel',
        'reference-accept',
      ]) {
        await t.enterText(key('formula'), '=');
        await tab(t, other);
        await t.tap(key('cell-B3'));
        await t.pumpAndSettle();
        await t.tap(
          action == 'Return to cell' ? find.text(action) : key(action),
        );
        await t.pumpAndSettle();
        expect(screen.sheetId, home);
        if (action == 'reference-accept') {
          await app.until(() => screen.selectedCell == 'AN1001');
          expect(model.snapshot['calculated'][home]['AN1000'], 20);
          expect(model.revision, initial + 1);
          expect(key('cell-AN1001').hitTestable(), findsOneWidget);
        } else {
          expect(screen.selectedCell, 'AN1000');
          expect(model.revision, initial);
          expect(key('cell-AN1000').hitTestable(), findsOneWidget);
          if (action == 'Return to cell') {
            expect(view.formulaController.text, "='May''s sales'!B3");
            await t.sendKeyEvent(LogicalKeyboardKey.escape);
            await t.pumpAndSettle();
          }
        }
      }
      await app.drive(model.flush);
      expect(t.takeException(), isNull);
    },
    variant: TargetPlatformVariant({TargetPlatform.macOS}),
  );

  testWidgets(
    'worksheet changes wait until a composing edit has finished',
    (t) async {
      final (app, home, other) = await start(t);
      final screen = app.screen, model = screen.model;
      final view = screen.sheetKey.currentState!;
      final rev = model.revision;
      await t.enterText(key('formula'), '文字');
      view.formulaController.value = view.formulaController.value.copyWith(
        composing: const TextRange(start: 0, end: 2),
      );
      await tab(t, other);
      expect(screen.sheetId, home);
      expect(view.formulaController.text, '文字');
      expect(model.revision, rev);
      view.formulaController.clearComposing();
      await t.tap(key('sheet-tab-$other'));
      await app.until(() => screen.sheetId == other);
      expect(model.sheets.first['cells']['D2'], '文字');
      expect(model.revision, rev + 1);
      await app.drive(model.flush);
    },
    variant: TargetPlatformVariant({TargetPlatform.macOS}),
  );

  testWidgets(
    'Escape cancels a cross-sheet formula and plain input commits when switching tabs',
    (t) async {
      final (app, home, other) = await start(t);
      final screen = app.screen;
      final model = screen.model;
      final rev = model.revision;
      await t.enterText(key('formula'), '=SUM(');
      await tab(t, other);
      await t.tap(key('cell-B3'));
      await t.pumpAndSettle();
      expect(
        screen.sheetKey.currentState!.formulaController.text,
        "=SUM('May''s sales'!B3",
      );
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(key('reference-notice'), findsNothing);
      expect(model.revision, rev);
      expect(screen.selectedCell, 'D2');
      expect(screen.sheetId, home);
      expect(model.sheets.first['cells']['D2'], isNull);
      await t.enterText(key('formula'), '42');
      await t.tap(key('sheet-tab-$other'));
      await app.until(() => screen.sheetId == other);
      expect(model.sheets.first['cells']['D2'], '42');
      expect(model.sheets.last['cells']['D2'], isNull);
      expect(model.revision, rev + 1);
      await t.pumpAndSettle();
      expect(screen.sheetKey.currentState!.formulaController.text, isEmpty);
      expect(screen.sheetKey.currentState!.gridFocus.hasFocus, isTrue);
      await app.drive(model.flush);
      expect(t.takeException(), isNull);
    },
    variant: TargetPlatformVariant({TargetPlatform.macOS}),
  );
}
