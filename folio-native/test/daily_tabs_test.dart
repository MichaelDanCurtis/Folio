import 'dart:async';
import 'dart:io';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_native/src/core.dart';
import 'package:folio_native/src/sheet_autofit.dart';
import 'package:folio_native/src/workspace_file_commands.dart';
import 'package:folio_native/src/workspace_tabs.dart';
import 'desktop_workflow.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(CoreBridge.initialize);

  Future<void> visibility(WidgetTester tester, AppLifecycleState state) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      SystemChannels.lifecycle.name,
      SystemChannels.lifecycle.codec.encodeMessage(state.toString()),
      (_) {},
    );
    expect(tester.binding.lifecycleState, state);
  }

  Future<void> withoutDrawing(WidgetTester tester, bool Function() done) async {
    // Do not manufacture a rendered frame with pump(). Let native I/O
    // and microtasks run as they would on a different Mac desktop.
    final elapsed = Stopwatch()..start();
    while (!done() && elapsed.elapsed < const Duration(seconds: 8)) {
      await tester.idle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
    }
    expect(done(), isTrue, reason: 'Quit waited for a hidden frame');
  }

  testWidgets(
    'Hidden worksheet finishes the draft, waits for Cancel and keeps the unsaved change',
    (tester) async {
      final app = DesktopWorkflow(tester);
      await app.start();
      await app.drive(() => app.screen.switchMode(true));
      final grid = app.screen.sheetKey.currentState!;
      final cell = grid.selected;
      final model = app.screen.model;
      final revision = model.revision;
      grid.edit('417');
      await tester.pumpAndSettle();
      final result = Completer<bool>();
      await visibility(tester, AppLifecycleState.inactive);
      await visibility(tester, AppLifecycleState.hidden);
      try {
        unawaited(app.host.prepareCloseAll().then(result.complete));
        await withoutDrawing(
          tester,
          () => model.sheets.first['cells'][cell] == '417' && !grid.editing,
        );
        expect(model.revision, revision + 1);
        expect(result.isCompleted, isFalse);
      } finally {
        await visibility(tester, AppLifecycleState.inactive);
        await visibility(tester, AppLifecycleState.resumed);
      }
      await app.until(
        () => find.text('Save changes to your files?').evaluate().isNotEmpty,
      );
      expect(await app.host.prepareCloseAll(), isFalse);
      await tester.tap(find.text('Cancel'));
      await app.until(() => result.isCompleted);
      expect(await result.future, isFalse);
      expect(model.revision, revision + 1);
      expect(model.sheets.first['cells'][cell], '417');
      app.picked = '${app.root.path}/Resumed.xlsx';
      await app.command(WorkspaceFileCommand.save);
      expect(File(app.picked!).lengthSync(), greaterThan(0));
      expect(await app.prepareQuit(), isTrue);
    },
    variant: TargetPlatformVariant({TargetPlatform.macOS}),
  );

  for (final last in ['61', '']) {
    testWidgets(
      'Hidden Quit keeps late input "$last" while the first cell commit is pending',
      (tester) async {
        final app = DesktopWorkflow(tester);
        await app.start();
        await app.drive(() => app.screen.switchMode(true));
        final grid = app.screen.sheetKey.currentState!;
        final model = app.screen.model;
        final revision = model.revision;
        final cell = grid.selected;
        final accepted = Completer<void>();
        final saving = Completer<void>();
        var commits = 0;
        model.rowMeasurer = (snapshot) async {
          if (++commits == 1) {
            saving.complete();
            await accepted.future;
          }
          return measureAutomaticRows(snapshot);
        };
        grid.edit('6');
        await tester.pumpAndSettle();
        final close = Completer<bool>();
        await visibility(tester, AppLifecycleState.inactive);
        await visibility(tester, AppLifecycleState.hidden);
        try {
          // Blur has started a save. A final platform text update arrives
          // before Quit, while the worksheet still holds the original cell.
          final first = grid.commit();
          await withoutDrawing(tester, () => saving.isCompleted);
          grid.cellController.text = last;
          unawaited(app.host.prepareCloseAll().then(close.complete));
          await tester.idle();
          accepted.complete();
          await withoutDrawing(
            tester,
            () => close.isCompleted || !grid.editing,
          );
          expect(await first, isTrue);
          expect(model.sheets.first['cells'][cell] ?? '', last);
          expect(model.revision, revision + 2);
          expect(commits, 2);
        } finally {
          if (!accepted.isCompleted) accepted.complete();
          model.rowMeasurer = null;
          await visibility(tester, AppLifecycleState.inactive);
          await visibility(tester, AppLifecycleState.resumed);
        }
        // Clearing a cell is a workbook edit too. The engine keeps an
        // explicit blank cell until Undo, so both cases must still prompt.
        await app.until(
          () => find.text('Save changes to your files?').evaluate().isNotEmpty,
        );
        await tester.tap(find.text('Cancel'));
        await app.until(() => close.isCompleted);
        expect(await close.future, isFalse);
        expect(grid.raw(cell), last);
        expect(model.revision, revision + 2);
        await app.drive(() => model.mutate({'op': 'undo'}));
        expect(grid.raw(cell), '6');
        await app.drive(() => model.mutate({'op': 'redo'}));
        await app.drive(model.flush);
        expect(grid.raw(cell), last);
        await app.stop();
        await app.launch();
        expect(app.screen.model.sheets.first['cells'][cell], last);
      },
      variant: TargetPlatformVariant({TargetPlatform.macOS}),
    );
  }

  testWidgets(
    'Hidden Quit keeps queued typing on the other side of Tab until layout resumes',
    (tester) async {
      final app = DesktopWorkflow(tester);
      await app.start();
      await app.drive(() => app.screen.switchMode(true));
      final grid = app.screen.sheetKey.currentState!;
      final model = app.screen.model;
      expect(grid.selected, 'B4');
      final revision = model.revision;
      final saving = Completer<void>(), release = Completer<void>();
      model.rowMeasurer = (snapshot) async {
        if (!saving.isCompleted) {
          saving.complete();
          await release.future;
        }
        return measureAutomaticRows(snapshot);
      };
      grid.edit('60');
      await tester.pumpAndSettle();
      final tab = grid.finishEditing(0, 1);
      await app.until(() => saving.isCompleted);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit7, character: '7');
      final close = Completer<bool>();
      await visibility(tester, AppLifecycleState.inactive);
      await visibility(tester, AppLifecycleState.hidden);
      try {
        unawaited(app.host.prepareCloseAll().then(close.complete));
        release.complete();
        await withoutDrawing(tester, () => model.revision != revision);
        expect(close.isCompleted, isFalse);
        expect(model.sheets.first['cells']['B4'], '60');
        expect(model.sheets.first['cells']['C4'], isNull);
      } finally {
        if (!release.isCompleted) release.complete();
        model.rowMeasurer = null;
        await visibility(tester, AppLifecycleState.inactive);
        await visibility(tester, AppLifecycleState.resumed);
      }
      await app.until(
        () => find.text('Save changes to your files?').evaluate().isNotEmpty,
      );
      await tab;
      await tester.tap(find.text('Cancel'));
      await app.until(() => close.isCompleted);
      expect(await close.future, isFalse);
      expect(grid.selected, 'C4');
      expect(grid.raw('B4'), '60');
      expect(grid.raw('C4'), '7');
      expect(model.revision, revision + 2);
      await app.drive(model.flush);
    },
    variant: TargetPlatformVariant({TargetPlatform.macOS}),
  );

  for (final hideFirst in [true, false]) {
    testWidgets(
      'Clean multi-tab Quit completes with rendering suspended (already hidden: $hideFirst)',
      (tester) async {
        final app = DesktopWorkflow(tester);
        await app.start();
        await app.command(WorkspaceFileCommand.newTab);
        await app.drive(() => app.screen.filesReady);
        final current = app.host.current.id;
        final result = Completer<bool>();
        void start() {
          unawaited(app.host.prepareCloseAll().then(result.complete));
        }

        await visibility(tester, AppLifecycleState.inactive);
        if (!hideFirst) start();
        await visibility(tester, AppLifecycleState.hidden);
        try {
          if (hideFirst) start();
          expect(tester.binding.framesEnabled, isFalse);
          await withoutDrawing(tester, () => result.isCompleted);
          expect(await result.future, isTrue);
          final restored = readOpenTabs(app.root.path);
          expect(restored.ids, hasLength(2));
          expect(restored.ids[restored.active], current);
        } finally {
          await visibility(tester, AppLifecycleState.inactive);
          await visibility(tester, AppLifecycleState.resumed);
          await tester.pumpAndSettle();
        }
      },
      variant: TargetPlatformVariant({TargetPlatform.macOS}),
    );
  }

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
      expect(await app.prepareQuit(), isTrue);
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
      expect(await app.prepareQuit(), isTrue);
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
      expect(await app.prepareQuit(), isTrue);
      expect(readOpenTabs(app.root.path).active, 0);
    },
    variant: TargetPlatformVariant({TargetPlatform.macOS}),
  );
}
