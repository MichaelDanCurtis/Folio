import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_native/src/core.dart';
import 'package:folio_native/src/assistant_review.dart';
import 'package:folio_native/src/workbook_block.dart';
import 'package:folio_native/src/sheet_clipboard.dart';
import 'package:folio_native/src/workspace_file_commands.dart';

import 'desktop_workflow.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(CoreBridge.initialize);
  Finder key(String name) => find.byKey(Key(name));
  final platform = TargetPlatformVariant({TargetPlatform.macOS});
  Map<String, dynamic>? clipboard;
  var refuseWrite = false;
  Future<DesktopWorkflow> start(WidgetTester t) async {
    refuseWrite = false;
    clipboard = null;
    final app = DesktopWorkflow(t);
    await app.start();
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SheetClipboard.channel, (call) async {
      if (call.method == 'write') {
        if (refuseWrite) {
          throw PlatformException(
            code: 'busy',
            message: 'Clipboard unavailable',
          );
        }
        clipboard = Map<String, dynamic>.from(call.arguments as Map);
        return null;
      }
      if (call.method == 'read') return clipboard;
      throw MissingPluginException();
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SheetClipboard.channel, null),
    );
    final screen = app.screen, model = screen.model;
    await app.drive(() => screen.switchMode(true));
    final source = screen.sheetId;
    await app.drive(() => model.mutate({'op': 'addSheet'}));
    final target = model.sheets.last['id'];
    await app.drive(
      () => model.mutate({
        'op': 'structure',
        'action': 'rename',
        'sheetId': target,
        'name': "O'Neill",
      }),
    );
    await app.drive(
      () => model.mutate({
        'op': 'cells',
        'cells': [
          for (final (a, v) in [
            ('A1', '4'),
            ('A2', '6'),
            ('B1', r'=$A1*10'),
            ('B2', '=A2*10'),
            ('E1', '=SUM(B1:B2)'),
          ])
            {'sheetId': source, 'address': a, 'value': v},
          {'sheetId': target, 'address': 'D4', 'value': 'keep'},
        ],
      }),
    );
    await app.drive(() => screen.sheetKey.currentState!.goTo('A1:B2'));
    return app;
  }

  Future<void> shortcut(WidgetTester t, LogicalKeyboardKey k) async {
    await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await t.sendKeyEvent(k);
    await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await t.pumpAndSettle();
  }

  testWidgets(
    'A blank destination can change a linked report and needs confirmation',
    (t) async {
      final app = await start(t);
      final screen = app.screen, model = screen.model;
      final sheet = screen.sheetId;
      await app.drive(
        () => model.mutate({
          'op': 'document',
          'document': {
            'type': 'doc',
            'content': [
              {
                'type': 'workbookBlock',
                'attrs': {
                  'sheetId': sheet,
                  'range': 'B5:B6',
                  'title': 'Actual',
                  'mode': 'table',
                },
              },
            ],
          },
        }, refreshDocument: true),
      );
      final before = model.revision;
      final grid = screen.sheetKey.currentState!;
      await app.drive(() => grid.goTo('A1:B2'));
      await app.drive(grid.cut);
      await app.drive(() => grid.goTo('A5'));
      await shortcut(t, LogicalKeyboardKey.keyV);
      await app.until(() => key('replace-moved-cells').evaluate().isNotEmpty);
      expect(find.text('Update linked content?'), findsOneWidget);
      expect(find.textContaining('a linked table or value'), findsOneWidget);
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(model.revision, before);
      expect(screen.currentSheet['cells']['A1'], '4');
      await shortcut(t, LogicalKeyboardKey.keyV);
      await app.until(() => key('replace-moved-cells').evaluate().isNotEmpty);
      await t.tap(key('replace-moved-cells'));
      await app.until(() => model.revision == before + 1);
      expect(screen.currentSheet['cells']['A1'], isNull);
      expect(screen.currentSheet['cells']['B5'], r'=$A5*10');
      expect(
        model.workspace['document']['content'].last['attrs']['title'],
        'Actual',
      );
      await app.drive(model.flush);
      expect(t.takeException(), isNull);
    },
    variant: platform,
  );

  testWidgets(
    'Cut across tabs confirms replacement, moves once, restores both ends and saves',
    (t) async {
      final app = await start(t);
      final screen = app.screen, model = screen.model;
      final home = screen.sheetId, other = model.sheets.last['id'];
      final before = model.revision;
      await shortcut(t, LogicalKeyboardKey.keyX);
      await app.until(() => key('cut-cells-status').evaluate().isNotEmpty);
      expect(clipboard!['token'], startsWith('folio-cut-'));
      expect(clipboard!['text'], contains('40'));
      expect(clipboard!.keys.toSet(), {'text', 'token', 'html'});
      expect(model.revision, before);
      expect(screen.currentSheet['cells']['A1'], '4');
      await t.tap(key('sheet-tab-$other'));
      await app.until(() => screen.sheetId == other);
      expect(key('cut-cells-status'), findsOneWidget);
      await t.tap(key('cell-C3'));
      await app.until(() => screen.selectedCell == 'C3');
      await shortcut(t, LogicalKeyboardKey.keyV);
      await app.until(() => key('replace-moved-cells').evaluate().isNotEmpty);
      expect(find.textContaining("O'Neill!C3:D4"), findsOneWidget);
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(screen.currentSheet['cells']['D4'], 'keep');
      expect(model.revision, before);
      expect(key('cut-cells-status'), findsOneWidget);
      await t.tap(find.text('Paste here'));
      await app.until(() => key('replace-moved-cells').evaluate().isNotEmpty);
      await t.tap(key('replace-moved-cells'));
      await app.until(
        () => model.revision == before + 1 && screen.selectedCell == 'C3:D4',
      );
      expect(key('cut-cells-status'), findsNothing);
      expect(screen.currentSheet['cells']['D3'], r'=$C3*10');
      expect(model.sheets.first['cells']['A1'], isNull);
      expect(model.sheets.first['cells']['E1'], "=SUM('O''Neill'!D3:D4)");
      expect(model.snapshot['calculated'][home]['E1'], 100);
      await app.drive(() => screen.history(false));
      expect(model.sheets.first['cells']['A1'], '4');
      expect(model.sheets.last['cells']['D4'], 'keep');
      await app.drive(() => screen.history(true));
      expect(model.sheets.last['cells']['D4'], '=C4*10');
      await app.cell('C3', '10');
      expect(model.snapshot['calculated'][home]['E1'], 160);
      final out = File('${app.root.path}/Moved.xlsx');
      app.picked = out.path;
      await app.command(WorkspaceFileCommand.saveAs);
      app.picked = out.copySync('${app.root.path}/Reopened.xlsx').path;
      await app.command(WorkspaceFileCommand.openInNewTab);
      final fresh = app.screen.model;
      expect(fresh.sheets.first['cached']['E1'], 160);
      expect(fresh.snapshot['calculated'][fresh.sheets.first['id']]['E1'], 160);
      expect(fresh.sheets.last['cells']['D4'], '=C4*10');
      expect(t.takeException(), isNull);
    },
    variant: platform,
  );

  testWidgets(
    'Right-click and ribbon Cut keep selection, Escape cancels, and clipboard replacement is safe',
    (t) async {
      final app = await start(t);
      final screen = app.screen, model = screen.model;
      final grid = screen.sheetKey.currentState!;
      final before = model.revision;
      await t.tap(key('cell-B2'), buttons: kSecondaryMouseButton);
      await t.pumpAndSettle();
      await t.tap(find.text('Cut'));
      await app.until(() => key('cut-cells-status').evaluate().isNotEmpty);
      expect(find.textContaining('!A1:B2'), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(key('cut-cells-status'), findsNothing);
      await app.drive(() => grid.goTo('C1'));
      await app.drive(grid.paste);
      expect(model.revision, before);
      expect(model.sheets.first['cells']['A1'], '4');
      await app.drive(() => grid.goTo('A1:B2'));
      await t.tap(key('cut-cells'));
      await app.until(() => key('cut-cells-status').evaluate().isNotEmpty);
      await app.drive(() => grid.goTo('C3'));
      clipboard = {'text': 'unexpected change'};
      await app.drive(grid.paste);
      expect(model.revision, before);
      expect(model.sheets.first['cells']['C3'], isNull);
      expect(key('cut-cells-status'), findsNothing);
      await app.drive(() => grid.goTo('A1:B2'));
      await app.drive(grid.cut);
      await app.drive(() => grid.goTo('B2'));
      await t.tap(find.byTooltip('Paste cells'));
      await app.until(() => model.revision == before + 1);
      expect(model.sheets.first['cells']['B2'], '4');
      expect(model.sheets.first['cells']['C2'], r'=$B2*10');
      expect(model.sheets.first['cells']['E1'], '=SUM(C2:C3)');
      await app.drive(model.flush);
      expect(t.takeException(), isNull);
    },
    variant: platform,
  );

  testWidgets(
    'A move follows a live report and invalidates a proposal based on the old source',
    (t) async {
      final app = await start(t);
      final screen = app.screen, model = screen.model;
      final source = screen.sheetId;
      final dest = model.sheets.last['id'];
      final oldTitle = "${screen.currentSheet['name']} · A1:B2";
      await app.drive(
        () => model.mutate({
          'op': 'document',
          'document': {
            'type': 'doc',
            'content': [
              {
                'type': 'paragraph',
                'content': [
                  {'type': 'text', 'text': 'Confirmed totals'},
                ],
              },
              {
                'type': 'workbookBlock',
                'attrs': {
                  'sheetId': source,
                  'range': 'A1:B2',
                  'title': oldTitle,
                  'mode': 'table',
                },
              },
            ],
          },
        }, refreshDocument: true),
      );
      screen.attachedRange = await app.drive(
        () => model.core.call({
          'op': 'readRange',
          'sheetId': source,
          'range': 'A1:B2',
        }),
      );
      final tool = screen.agent.onTool;
      final context = await app.drive(() => tool('read_workspace', {}));
      expect(context['attachedRange']['rows'][0][1], 40);
      await app.drive(
        () => tool('propose_changes', {
          'baseRevision': model.revision,
          'summary': 'Use the approved amount.',
          'cells': [
            {'sheetId': source, 'address': 'A1', 'value': '77'},
          ],
        }),
      );
      final proposal = screen.proposals.single;
      await app.drive(() => screen.sheetKey.currentState!.goTo('A1:B2'));
      await app.drive(screen.sheetKey.currentState!.cut);
      await t.tap(key('sheet-tab-$dest'));
      await app.until(() => screen.sheetId == dest);
      await app.drive(() => screen.sheetKey.currentState!.goTo('A5'));
      await app.drive(screen.sheetKey.currentState!.paste);
      final link = model.workspace['document']['content'].last['attrs'];
      expect(link['range'], 'A5:B6');
      expect(link['title'], "O'Neill · A5:B6");
      expect(link['sheetId'], dest);
      expect(screen.attachedRange, isNull);
      expect(find.byType(AssistantConflict), findsOneWidget);
      expect(t.widget<FilledButton>(key('apply-proposal')).onPressed, isNull);
      await app.drive(
        () => expectLater(screen.apply(proposal), throwsStateError),
      );
      expect(model.sheets.first['cells']['A1'], isNull);
      expect(model.sheets.last['cells']['A5'], '4');
      await app.drive(() => screen.sheetKey.currentState!.goTo('G10'));
      expect(screen.selectedCell, 'G10');
      await app.drive(() => screen.switchMode(false));
      final block = find.byType(WorkbookBlock);
      expect(
        find.descendant(of: block, matching: find.text("O'Neill · A5:B6")),
        findsWidgets,
      );
      final open = find
          .descendant(of: block, matching: find.byTooltip('Open source range'))
          .first;
      await t.ensureVisible(open);
      await t.pumpAndSettle();
      await t.tap(open);
      await app.until(
        () => screen.spreadsheet && screen.selectedCell == 'A5:B6',
      );
      await app.drive(() => screen.history(false));
      expect(
        model.workspace['document']['content'].last['attrs']['title'],
        oldTitle,
      );
      expect(model.sheets.first['cells']['A1'], '4');
      await app.drive(model.flush);
      expect(t.takeException(), isNull);
    },
    variant: platform,
  );

  testWidgets(
    'Failed clipboard write or layout and changed workbook never clear the cut source',
    (t) async {
      final app = await start(t);
      final screen = app.screen, model = screen.model;
      final grid = screen.sheetKey.currentState!;
      final before = model.revision;
      refuseWrite = true;
      await app.drive(grid.cut);
      expect(key('cut-cells-status'), findsNothing);
      refuseWrite = false;
      await app.drive(grid.cut);
      await app.drive(() => grid.goTo('C4'));
      final measure = model.rowMeasurer;
      model.rowMeasurer = (_) async =>
          throw StateError('Synthetic measurement failure');
      await app.drive(grid.paste);
      model.rowMeasurer = measure;
      expect(model.revision, before);
      expect(model.sheets.first['cells']['A1'], '4');
      expect(model.sheets.first['cells']['C4'], isNull);
      expect(key('cut-cells-status'), findsOneWidget);
      await app.drive(grid.paste);
      expect(model.revision, before + 1);
      expect(model.sheets.first['cells']['C4'], '4');
      await app.drive(grid.cut);
      await app.cell('C4', '15');
      expect(key('cut-cells-status'), findsNothing);
      await app.drive(() => grid.goTo('A5'));
      await app.drive(grid.paste);
      expect(model.revision, before + 2);
      expect(model.sheets.first['cells']['C4'], '15');
      expect(model.sheets.first['cells']['A5'], isNull);
      expect(t.takeException(), isNull);
    },
    variant: platform,
  );
}
