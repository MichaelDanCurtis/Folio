import 'dart:io';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_native/src/core.dart';
import 'package:folio_native/src/workspace_file_commands.dart';
import 'package:folio_native/src/workspace_tabs.dart';
import 'desktop_workflow.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(CoreBridge.initialize);
  testWidgets(
    'new, selected and restored tabs stay visible when the strip overflows',
    (tester) async {
      final app = DesktopWorkflow(tester);
      await app.start();
      final strip = find.byKey(const ValueKey('workspace-tab-strip'));
      final menu = find.byKey(const ValueKey('workspace-tab-list'));
      final scroll = find.descendant(
        of: strip,
        matching: find.byType(ListView),
      );
      void checkActive() {
        final chip = find.byKey(
          ValueKey('workspace-tab-chip-${app.host.current.id}'),
        );
        expect(chip, findsOneWidget);
        final viewport = tester.getRect(scroll);
        final bounds = tester.getRect(chip);
        expect(viewport.left, greaterThanOrEqualTo(macWindowControlsWidth));
        expect(bounds.left, greaterThanOrEqualTo(viewport.left - 0.1));
        expect(bounds.right, lessThanOrEqualTo(viewport.right + 0.1));
        expect(chip.hitTestable(), findsOneWidget);
      }

      for (var i = 1; i <= 6; i++) {
        await app.command(WorkspaceFileCommand.newTab);
        await app.drive(() => app.screen.filesReady);
        checkActive();
      }
      final last = app.host.current.id;
      expect(menu, findsOneWidget);
      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('workspace-tab-option-main')));
      await tester.pumpAndSettle();
      expect(app.host.active, 0);
      checkActive();
      await app.select(6);
      checkActive();
      tester.view.physicalSize = const Size(1100, 1000);
      await tester.pumpAndSettle();
      checkActive();
      expect(await app.drive(app.host.prepareCloseAll), isTrue);
      await app.stop();
      await app.launch();
      expect(app.host.current.id, last);
      checkActive();
      await app.command(WorkspaceFileCommand.closeTab);
      checkActive();
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant({TargetPlatform.macOS}),
  );

  testWidgets(
    'report and budget keep their names, pins, sheets and front tab on Quit',
    (tester) async {
      final app = DesktopWorkflow(tester);
      await app.start();
      final report = '${app.root.path}/Quarterly report.docx';
      final budget = '${app.root.path}/Operating budget.xlsx';
      final blank = '${app.root.path}/Blank.folio';
      await app.drive(() => app.screen.model.saveCopy(blank));
      app.type('Revenue and expenses');
      app.picked = report;
      await app.command(WorkspaceFileCommand.save);
      expect(app.host.current.title, 'Quarterly report.docx');
      expect(app.host.current.hasChanges, isFalse);
      await app.command(WorkspaceFileCommand.newTab);
      final book = app.screen;
      await app.drive(() => book.filesReady);
      await app.drive(() => book.switchMode(true));
      await app.drive(() => book.model.mutate({'op': 'addSheet'}));
      final last = book.model.sheets.last['id'] as String;
      book.sheetId = last;
      await app.cell('A1', '12000');
      await app.cell('B1', '=A1*2');
      await app.drive(book.flush);
      expect(app.host.current.hasChanges, isTrue);
      app.picked = budget;
      await app.command(WorkspaceFileCommand.save);
      expect(find.text('Quarterly report.docx'), findsOneWidget);
      final strip = find.byKey(const ValueKey('workspace-tab-strip'));
      final scroll = find.descendant(
        of: strip,
        matching: find.byType(ListView),
      );
      expect(tester.getTopLeft(scroll).dx, greaterThanOrEqualTo(86));
      expect(
        tester.getTopLeft(find.text('Quarterly report.docx')).dx,
        greaterThanOrEqualTo(86),
      );
      expect(find.text('Operating budget.xlsx'), findsOneWidget);
      expect(app.host.current.hasChanges, isFalse);
      expect(book.model.snapshot['calculated'][last]['B1'], 24000);
      // A workbook tooltip lives in the app overlay. Switching tabs must
      // remove it even when the outgoing tab's animations are suspended.
      final cell = find.byKey(const Key('sheet-font-A1'));
      final workbookCell = tester.element(cell);
      expect(TooltipVisibility.of(workbookCell), isTrue);
      final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await pointer.addPointer(location: Offset.zero);
      await pointer.moveTo(tester.getCenter(cell));
      await tester.pump(const Duration(milliseconds: 750));
      await tester.pumpAndSettle();
      final tip = find.text('12000', findRichText: true, skipOffstage: false);
      expect(tip, findsOneWidget);
      final tab = find.byKey(const ValueKey('workspace-tab-chip-main'));
      await pointer.moveTo(tester.getCenter(tab));
      await pointer.down(tester.getCenter(tab));
      await pointer.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(app.host.active, 0);
      // Include offstage descendants. The tooltip may still render through
      // the root overlay even if its owning cell is no longer in the scene.
      expect(tip, findsNothing);
      final hiddenBook = find.byKey(
        ValueKey('workspace-tab-${app.host.tabs[1].id}'),
        skipOffstage: false,
      );
      final hiddenCell = find.descendant(
        of: hiddenBook,
        matching: find.byKey(const Key('sheet-font-A1'), skipOffstage: false),
        skipOffstage: false,
      );
      expect(TooltipVisibility.of(tester.element(hiddenCell)), isFalse);
      await pointer.removePointer();
      await tester.pumpAndSettle();
      expect(
        app.screen.recentFiles.entries.map((file) => file.path),
        containsAll([report, budget]),
      );
      await app.drive(
        () => app.screen.recentFiles.pin(
          app.screen.recentFiles.entries.firstWhere(
            (file) => file.path == budget,
          ),
          true,
        ),
      );
      app.type('Forecast. ');
      await app.command(WorkspaceFileCommand.save);
      expect(book.recentFiles.entries.first.pinned, isTrue);
      expect(book.recentFiles.entries.first.path, budget);
      expect(File(report).lengthSync(), greaterThan(0));
      expect(File(budget).lengthSync(), greaterThan(0));

      // Cancelled Open drops just its temporary tab. An explicitly opened
      // empty file has a location and must remain open.
      app.picked = null;
      await app.command(WorkspaceFileCommand.openInNewTab);
      expect(app.host.tabs, hasLength(2));
      expect(app.host.active, 0);
      app.picked = blank;
      await app.command(WorkspaceFileCommand.openInNewTab);
      expect(app.host.tabs, hasLength(3));
      expect(app.host.current.title, 'Blank.folio');
      await app.command(WorkspaceFileCommand.closeTab);
      await app.select(1);
      final bookId = app.host.current.id;
      expect(await app.drive(app.host.prepareCloseAll), isTrue);
      expect(readOpenTabs(app.root.path).active, 1);
      await app.stop();
      await app.launch();
      expect(app.host.current.id, bookId);
      expect(app.screen.spreadsheet, isTrue);
      expect(app.screen.sheetId, last);
      expect(app.screen.model.snapshot['calculated'][last]['B1'], 24000);
      expect(app.screen.activeWorkingFile?.path, budget);
      expect(app.screen.recentFiles.entries.first.path, budget);
      expect(app.screen.recentFiles.entries.first.pinned, isTrue);
      expect(
        app.screen.recentFiles.entries.map((f) => f.path),
        contains(report),
      );
      expect(app.host.tabs.every((tab) => !tab.hasChanges), isTrue);
      await app.select(0);
      expect(app.screen.spreadsheet, isFalse);
      expect(app.screen.activeWorkingFile?.path, report);
      expect(
        app.screen.editor.document.toPlainText(),
        contains('Forecast. Revenue and expenses'),
      );
      expect(await app.drive(app.host.prepareCloseAll), isTrue);
      expect(readOpenTabs(app.root.path).active, 0);
    },
    variant: TargetPlatformVariant({TargetPlatform.macOS}),
  );
}
