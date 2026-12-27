import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_native/src/core.dart';
import 'package:folio_native/src/workspace_file_commands.dart';

import 'desktop_workflow.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(CoreBridge.initialize);
  final mac = TargetPlatformVariant({TargetPlatform.macOS});

  Future<void> menu(DesktopWorkflow app) async {
    final t = app.tester;
    await app.drive(() => app.screen.switchMode(true));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('sheet-actions')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('sheet-transfer')));
    await t.pumpAndSettle();
    expect(find.text('Move or copy sheet'), findsOneWidget);
  }

  Future<void> review(DesktopWorkflow app) async {
    final t = app.tester;
    await t.tap(find.byKey(const Key('transfer-review')));
    await t.pump(); // Clear any error from a prior review before waiting.
    await app.until(
      () =>
          find
              .byKey(const Key('transfer-confirmation'))
              .evaluate()
              .isNotEmpty ||
          find.byKey(const Key('transfer-error')).evaluate().isNotEmpty,
    );
    await t.pumpAndSettle();
  }

  Future<void> confirm(DesktopWorkflow app, int target) async {
    final t = app.tester;
    await t.tap(find.byKey(const Key('transfer-apply')));
    await app.until(
      () =>
          app.host.active == target &&
          app.screen.spreadsheet &&
          find.byKey(const Key('transfer-apply')).evaluate().isEmpty,
    );
    await t.pumpAndSettle();
    await app.drive(app.screen.flush);
  }

  testWidgets(
    'Copy a sheet into a new file, go back without an orphan, undo and recover both workbooks',
    (t) async {
      final app = DesktopWorkflow(t);
      await app.start();
      await app.cell('A1', '125');
      await app.cell('B1', '=A1+283');
      final first = app.screen, revision = first.model.revision;
      await menu(app);
      expect(find.text('New workbook'), findsOneWidget);
      await review(app);
      expect(find.text('Copy sheet'), findsOneWidget);
      await t.tap(find.text('Back'));
      await app.until(
        () =>
            t
                .widget<FilledButton>(find.byKey(const Key('transfer-review')))
                .onPressed !=
            null,
      );
      await t.pumpAndSettle();
      expect(app.host.tabs.length, 1);
      expect(Directory('${app.root.path}/tabs').listSync(), isEmpty);
      expect(first.model.revision, revision);
      await t.enterText(find.byKey(const Key('transfer-name')), 'April recap');
      await review(app);
      await confirm(app, 1);
      final target = app.screen;
      expect(target.currentSheet['name'], 'April recap');
      expect(target.model.sheets, hasLength(1));
      expect(target.model.snapshot['calculated'][target.sheetId]['B1'], 408);
      expect(first.model.revision, revision);
      expect(first.currentSheet['name'], 'Sheet 1');
      await app.drive(() => target.history(false));
      expect(target.model.snapshot['blankWorkspace'], true);
      await app.drive(() => target.history(true));
      await app.drive(target.flush);
      await app.stop();
      await app.launch();
      expect(app.host.tabs, hasLength(2));
      expect(app.screen.spreadsheet, true);
      expect(app.screen.currentSheet['name'], 'April recap');
      await app.select(0);
      expect(app.screen.currentSheet['cells']['B1'], '=A1+283');
    },
    variant: mac,
  );

  testWidgets(
    'Move to the first tab after a dependency review and reverse each file independently',
    (t) async {
      final app = DesktopWorkflow(t);
      await app.start();
      final original = app.screen;
      await app.cell('B1', '55');
      await app.command(WorkspaceFileCommand.newTab);
      final source = app.screen;
      await app.cell('B1', '7');
      await app.drive(() => source.model.mutate({'op': 'addSheet'}));
      final id = source.model.sheets[1]['id'];
      await app.drive(
        () => source.model.mutate({
          'op': 'cells',
          'cells': [
            {'sheetId': id, 'address': 'A1', 'value': "='Sheet 1'!B1+10"},
          ],
        }),
      );
      source.sheetId = id;
      await menu(app);
      await t.tap(find.text('Move'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('transfer-position-main')));
      await t.pumpAndSettle();
      await t.tap(find.text('Before Sheet 1').last);
      await t.pumpAndSettle();
      await review(app);
      expect(find.byKey(const Key('transfer-references')), findsOneWidget);
      expect(find.text('Move and use destination data'), findsOneWidget);
      expect(original.model.sheets, hasLength(1));
      expect(source.model.sheets, hasLength(2));
      await confirm(app, 0);
      expect(app.screen, original);
      expect(original.model.sheets.first['name'], 'Sheet 2');
      expect(original.currentSheet['name'], 'Sheet 2');
      expect(original.model.snapshot['calculated'][original.sheetId]['A1'], 65);
      expect(source.model.sheets, hasLength(1));
      await app.drive(() => original.history(false));
      expect(original.model.sheets, hasLength(1));
      expect(source.model.sheets, hasLength(1));
      await app.select(1);
      await app.drive(() => source.history(false));
      expect(source.model.sheets, hasLength(2));
      expect(source.model.snapshot['calculated'][id]['A1'], 17);
      await app.drive(() => source.history(true));
      await app.select(0);
      await app.drive(() => original.history(true));
      expect(original.model.sheets, hasLength(2));
      expect(source.model.sheets, hasLength(1));
      await app.drive(original.flush);
      await app.drive(source.flush);
      app.picked = '${app.root.path}/Receiving.xlsx';
      await app.command(WorkspaceFileCommand.save);
      expect(app.host.current.hasChanges, isFalse);
      await app.select(1);
      app.picked = '${app.root.path}/Sending.xlsx';
      await app.command(WorkspaceFileCommand.save);
      expect(app.host.current.hasChanges, isFalse);
      await app.stop();
      await app.launch();
      expect(app.host.tabs, hasLength(2));
      for (final tab in app.host.tabs) {
        expect(tab.hasChanges, isFalse, reason: tab.title);
      }
      await app.select(0);
      expect(app.host.current.title, 'Receiving.xlsx');
      await app.cell('A1', '42');
      await app.drive(app.screen.flush);
      expect(app.host.current.hasChanges, isTrue);
    },
    variant: mac,
  );

  testWidgets(
    'A blocked tab list cancels a move to a new file and allows a retry',
    (t) async {
      final app = DesktopWorkflow(t);
      await app.start();
      await app.cell('B3', 'Keep me');
      final source = app.screen;
      await app.drive(() => source.model.mutate({'op': 'addSheet'}));
      source.sheetId = source.model.sheets.first['id'];
      await menu(app);
      await t.tap(find.text('Move'));
      await t.pumpAndSettle();
      await review(app);
      final original = source.model.revision;
      final block = Directory('${app.root.path}/tabs.json.tmp')..createSync();
      await t.tap(find.byKey(const Key('transfer-apply')));
      await app.until(
        () => find.byKey(const Key('transfer-error')).evaluate().isNotEmpty,
      );
      await t.pumpAndSettle();
      expect(find.textContaining('Neither workbook changed'), findsOneWidget);
      expect(source.model.revision, original);
      expect(source.model.sheets, hasLength(2));
      expect(source.currentSheet['cells']['B3'], 'Keep me');
      expect(app.host.tabs, hasLength(1));
      expect(Directory('${app.root.path}/tabs').listSync(), isEmpty);
      block.deleteSync();
      await review(app);
      await confirm(app, 1);
      expect(app.screen.currentSheet['cells']['B3'], 'Keep me');
      expect(source.model.sheets, hasLength(1));
      await app.drive(source.flush);
      await app.stop();
      await app.launch();
      expect(app.host.tabs, hasLength(2));
      expect(app.screen.currentSheet['cells']['B3'], 'Keep me');
      await app.select(0);
      expect(app.screen.model.sheets, hasLength(1));
    },
    variant: mac,
  );

  testWidgets(
    'A changed destination rejects stale approval without moving data or erasing history',
    (t) async {
      final app = DesktopWorkflow(t);
      await app.start();
      final first = app.screen;
      await app.cell('A1', 'Original');
      await app.command(WorkspaceFileCommand.newTab);
      final second = app.screen;
      await app.cell('A1', 'Other');
      await app.select(0);
      await menu(app);
      await review(app);
      expect(find.textContaining('Sheet 1 (2)'), findsOneWidget);
      final before = first.model.revision;
      await app.drive(
        () => second.model.mutate({
          'op': 'cells',
          'cells': [
            {'sheetId': second.sheetId, 'address': 'A1', 'value': 'Changed'},
          ],
        }),
      );
      await t.tap(find.byKey(const Key('transfer-apply')));
      await app.until(
        () => find.byKey(const Key('transfer-error')).evaluate().isNotEmpty,
      );
      expect(find.textContaining('Review the transfer again'), findsOneWidget);
      expect(first.model.revision, before);
      expect(second.model.sheets, hasLength(1));
      expect(second.currentSheet['cells']['A1'], 'Changed');
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      await app.select(1);
      await app.drive(() => second.history(false));
      expect(second.currentSheet['cells']['A1'], 'Other');
      await app.drive(second.flush);
    },
    variant: mac,
  );
}
