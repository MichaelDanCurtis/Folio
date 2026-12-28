import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart' as q;
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_native/src/core.dart';
import 'package:folio_native/src/workspace_focus.dart';
import 'package:folio_native/src/workspace_file_commands.dart';

import 'desktop_workflow.dart';

const f6 = LogicalKeyboardKey.f6, f10 = LogicalKeyboardKey.f10;
const esc = LogicalKeyboardKey.escape, tab = LogicalKeyboardKey.tab;
const down = LogicalKeyboardKey.arrowDown,
    right = LogicalKeyboardKey.arrowRight;

FocusNode get focus => FocusManager.instance.primaryFocus!;
WorkspacePane? get pane => WorkspaceRegion.of(focus);
Finder key(String id) => find.byKey(Key(id));

Future<void> press(
  WidgetTester t,
  LogicalKeyboardKey key, {
  bool shift = false,
  bool ctrl = false,
}) async {
  if (ctrl) await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  if (shift) await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await t.sendKeyEvent(key);
  if (shift) await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  if (ctrl) await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await t.pumpAndSettle();
}

void focused(String id) {
  final widget = key(id);
  expect(widget, findsOneWidget);
  final context = focus.context! as Element;
  final chain = <String>[];
  context.visitAncestorElements((e) {
    final widget = e.widget;
    if (widget.key != null || widget is IconButton || widget is TextField) {
      chain.add(widget.toStringShort());
    }
    return widget is! WorkspaceRegion;
  });
  expect(
    widget.evaluate().single == context ||
        find
            .descendant(
              of: widget,
              matching: find.byElementPredicate((e) => e == context),
            )
            .evaluate()
            .isNotEmpty,
    isTrue,
    reason: 'Expected focus inside $id. Got $focus, $pane | $chain',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(CoreBridge.initialize);

  testWidgets(
    'F6 cycles both ways, preserves selected text and isolates the assistant draft',
    (t) async {
      final app = DesktopWorkflow(t);
      await app.start();
      final screen = app.screen;
      app.type('The harbor report');
      await app.drive(screen.flush);
      final editor = t
          .widget<q.QuillEditor>(find.byType(q.QuillEditor))
          .focusNode;
      editor.requestFocus();
      const selected = TextSelection(baseOffset: 10, extentOffset: 4);
      screen.editor.updateSelection(selected, q.ChangeSource.local);
      await t.pumpAndSettle();
      final original = screen.editor.document.toDelta();
      final revision = screen.model.revision;
      const order = [
        WorkspacePane.ribbon,
        WorkspacePane.status,
        WorkspacePane.task,
        WorkspacePane.quick,
        WorkspacePane.navigation,
      ];
      for (final stop in order) {
        await press(t, f6);
        expect(pane, stop, reason: '$focus');
        if (stop == WorkspacePane.ribbon) focused('ribbon-Home');
        if (stop == WorkspacePane.status) focused('status-page');
        if (stop == WorkspacePane.task) {
          focused('prompt');
          await t.enterText(key('prompt'), 'Keep this unsent');
        }
      }
      await press(t, f6);
      expect(editor.hasFocus, isTrue);
      for (final stop in order.reversed) {
        await press(t, f6, shift: true);
        expect(pane, stop);
      }
      await press(t, f6, shift: true);
      expect(editor.hasFocus, isTrue);
      expect(screen.prompt.text, 'Keep this unsent');
      expect(screen.editor.selection, selected);
      expect(screen.editor.document.toDelta(), original);
      expect(screen.model.revision, revision);
    },
  );

  testWidgets(
    'Ribbon arrows, activation and Escape keep Word selection and history intact',
    (t) async {
      final app = DesktopWorkflow(t);
      await app.start();
      final screen = app.screen;
      app.type('Draft report');
      await app.drive(screen.flush);
      final editor = t
          .widget<q.QuillEditor>(find.byType(q.QuillEditor))
          .focusNode;
      editor.requestFocus();
      const selection = TextSelection(baseOffset: 0, extentOffset: 5);
      screen.editor.updateSelection(selection, q.ChangeSource.local);
      await t.pumpAndSettle();
      final before = screen.editor.document.toDelta();
      await press(t, f10);
      focused('ribbon-Home');
      await press(t, LogicalKeyboardKey.arrowLeft);
      focused('ribbon-Review');
      expect(screen.ribbon, 'Review');
      await press(t, LogicalKeyboardKey.home);
      await press(t, right);
      await press(t, right);
      focused('ribbon-Layout');
      await press(t, down);
      focused('document-page-setup');
      await press(t, LogicalKeyboardKey.enter);
      await app.until(() => find.text('Page setup').evaluate().isNotEmpty);
      expect(find.byType(AlertDialog), findsOneWidget);
      await press(t, f6);
      expect(pane, isNull);
      expect(editor.hasFocus, isFalse);
      await press(t, esc);
      await press(t, esc);
      expect(editor.hasFocus, isTrue);
      expect(screen.editor.selection, selection);
      await press(t, f10);
      await press(t, LogicalKeyboardKey.home);
      await press(t, down);
      focused('document-mark-bold');
      await press(t, LogicalKeyboardKey.enter);
      await app.drive(screen.flush);
      expect(editor.hasFocus, isTrue);
      expect(screen.editor.document.toDelta().first.data, 'Draft');
      expect(
        screen.editor.document.toDelta().first.attributes?['bold'],
        isTrue,
      );
      await app.drive(() => screen.history(false));
      expect(screen.editor.document.toDelta(), before);
      await app.stop();
    },
  );

  testWidgets(
    'Worksheet stops reach the name box, sheet tab and status menu from a range',
    (t) async {
      final app = DesktopWorkflow(t);
      await app.start();
      await app.cell('B2', '22');
      await app.cell('B3', '31');
      await app.drive(() => app.screen.switchMode(true));
      final grid = app.screen.sheetKey.currentState!;
      await app.drive(() => grid.goTo('B2:B3'));
      await t.pumpAndSettle();
      final initial = grid.selectedRange;
      expect(initial, 'B2:B3');
      final revision = app.screen.model.revision;
      await press(t, f6);
      focused('ribbon-Home');
      await press(t, f6);
      expect(pane, WorkspacePane.formula);
      focused('B2:B3');
      await press(t, tab);
      focused('formula');
      await press(t, tab);
      focused('expand-formula');
      await press(t, LogicalKeyboardKey.space);
      expect(grid.formulaExpanded, isTrue);
      await press(t, f6);
      expect(pane, WorkspacePane.sheets);
      focused('sheet-tab-${app.screen.sheetId}');
      await press(t, f6);
      expect(pane, WorkspacePane.status);
      focused('status-error-checking');
      await press(t, tab);
      focused('status-summary');
      await press(t, LogicalKeyboardKey.enter);
      expect(key('status-aggregate-maximum'), findsOneWidget);
      await press(t, LogicalKeyboardKey.arrowUp);
      await press(t, LogicalKeyboardKey.arrowUp);
      focused('status-aggregate-maximum');
      await press(t, LogicalKeyboardKey.enter);
      expect(find.textContaining('Max: 31'), findsOneWidget);
      await press(t, esc);
      expect(grid.gridFocus.hasFocus, isTrue);
      expect(grid.selectedRange, initial);
      expect(app.screen.model.revision, revision);
      await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await t.sendKeyEvent(f10);
      await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await t.pump();
      final paste = find.text('Paste special…');
      expect(paste, findsOneWidget);
      expect(ModalRoute.of(t.element(paste))!.animation!.value, 1);
      expect(paste.hitTestable(), findsOneWidget);
      await t.pumpAndSettle();
      await press(t, esc);
      expect(grid.selectedRange, initial);
      expect(grid.gridFocus.hasFocus, isTrue);
      await press(t, LogicalKeyboardKey.space, shift: true);
      await press(t, LogicalKeyboardKey.contextMenu);
      expect(find.text('Insert row above'), findsOneWidget);
      await press(t, esc);
      expect(grid.wholeRows, isTrue);
      expect(app.screen.model.revision, revision);
    },
  );

  testWidgets(
    'Ctrl+F6 only moves among open files and never revives a hidden editor',
    (t) async {
      final app = DesktopWorkflow(t);
      await app.start();
      app.type('First workspace');
      await app.drive(app.screen.flush);
      final first = app.screen;
      await app.command(WorkspaceFileCommand.newTab);
      await app.drive(() => app.screen.switchMode(true));
      final second = app.screen;
      expect(identical(first, second), isFalse);
      await press(t, f10);
      await press(t, right);
      await press(t, right);
      focused('ribbon-Formulas');
      await press(t, down);
      focused('formula-inspector-button');
      await press(t, f6, ctrl: true);
      expect(app.screen, first);
      final editor = t
          .widget<q.QuillEditor>(find.byType(q.QuillEditor))
          .focusNode;
      expect(editor.hasFocus, isTrue);
      await press(t, f6, ctrl: true, shift: true);
      expect(app.screen, second);
      expect(second.sheetKey.currentState!.gridFocus.hasFocus, isTrue);
      await press(t, f10);
      focused('ribbon-Formulas');
      await app.drive(() => second.switchMode(false));
      await press(t, f10);
      focused('ribbon-Home');
      expect(first.editor.document.toPlainText(), 'First workspace\n');
    },
  );

  testWidgets(
    'Search and shortcut help stay local and return focus without executing a command',
    (t) async {
      final app = DesktopWorkflow(t);
      await app.start();
      final screen = app.screen;
      app.type('Only this text');
      await app.drive(screen.flush);
      await app.drive(screen.showSearch);
      await t.pumpAndSettle();
      final search = screen.searchKey.currentState!;
      expect(search.queryFocus.hasFocus, isTrue);
      await press(t, LogicalKeyboardKey.f1);
      expect(find.text('Keyboard shortcuts'), findsOneWidget);
      await press(t, f10);
      expect(find.text('Keyboard shortcuts'), findsOneWidget);
      expect(pane, isNull);
      await press(t, esc);
      expect(search.queryFocus.hasFocus, isTrue);
      await press(t, f6, shift: true);
      expect(pane, WorkspacePane.status);
      await press(t, f6);
      expect(search.queryFocus.hasFocus, isTrue);
      await press(t, esc);
      expect(
        t.widget<q.QuillEditor>(find.byType(q.QuillEditor)).focusNode.hasFocus,
        isTrue,
      );
      expect(screen.editor.document.toPlainText(), 'Only this text\n');
    },
  );
  testWidgets(
    'Every visible toolbar button has a name and zoom announces the real percentage',
    (t) async {
      final app = DesktopWorkflow(t);
      await app.start();
      final screen = app.screen;
      final checked = <String>{};

      void checkNames() {
        final labels = <String>[];
        final sliders = <String>[];
        bool walk(SemanticsNode node) {
          final data = node.getSemanticsData();
          if (data.flagsCollection.isHidden) return true;
          if (data.flagsCollection.isSlider) sliders.add(data.value);
          if (data.flagsCollection.isButton) {
            expect(
              data.label.trim(),
              isNotEmpty,
              reason: 'Unnamed button in ${screen.ribbon} | $node',
            );
            if (data.hasAction(ui.SemanticsAction.tap)) labels.add(data.label);
          }
          node.visitChildren(walk);
          return true;
        }

        walk(t.getSemantics(key('zoom-slider')).owner!.rootSemanticsNode!);
        checked.addAll(labels);
        expect(
          labels,
          containsAll([
            'Document',
            'Workbook',
            'Send request',
            'Find and replace',
            'Zoom in',
            'Zoom out',
          ]),
        );
        expect(sliders, ['Zoom 100%']);
      }

      await t.pumpAndSettle();
      checkNames();
      final doc = t.widget<q.QuillEditor>(find.byType(q.QuillEditor)).focusNode;
      doc.requestFocus();
      await press(t, f10);
      for (int i = 0; i < 4; i++) {
        await press(t, right);
        checkNames();
      }
      expect(
        checked,
        containsAll([
          'Link (Ctrl+K)',
          'Clear all formatting',
          'Show/Hide ¶ (Ctrl+Shift+8)',
          'Page setup…',
        ]),
      );
      await app.drive(() => screen.switchMode(true));
      await press(t, f10);
      for (int i = 0; i < 5; i++) {
        await press(t, right);
        checkNames();
      }
      expect(
        checked,
        containsAll([
          'Cut cells',
          'Copy cells',
          'Paste cells',
          'Rows and columns',
          'Formula inspector',
          'Add sheet',
          'Sheet options',
        ]),
      );
    },
  );

  testWidgets(
    'Grid selection announces displayed values, dimensions and live focus in both directions',
    (t) async {
      final app = DesktopWorkflow(t);
      await app.start();
      await app.cell('B2', '450');
      await app.cell('B3', '150');
      await app.cell('B4', '=SUM(B2:B3)');
      await app.drive(() => app.screen.switchMode(true));
      final grid = app.screen.sheetKey.currentState!;
      await app.drive(() => grid.goTo('B4'));
      await t.pumpAndSettle();
      SemanticsNode current() => t.getSemantics(key('sheet-grid-focus'));
      expect(current().flagsCollection.isLiveRegion, isTrue);
      expect(current().label, contains('selection B4, 600'));
      await press(t, LogicalKeyboardKey.arrowUp, shift: true);
      expect(
        current().label,
        contains('selection B3:B4, 2 rows by 1 column, active B3, 150'),
      );
      await press(t, f6);
      expect(current().flagsCollection.isLiveRegion, isFalse);
      await press(t, esc);
      expect(current().flagsCollection.isLiveRegion, isTrue);
      await press(t, right);
      expect(current().label, contains('selection C3, blank'));
      await app.stop();
    },
  );

  testWidgets(
    'Editing from the formula bar still commits Tab, and leaving with F6 saves just once',
    (t) async {
      final app = DesktopWorkflow(t);
      await app.start();
      final screen = app.screen;
      await app.drive(() => screen.switchMode(true));
      final grid = screen.sheetKey.currentState!;
      await app.drive(() => grid.goTo('B2'));
      final before = screen.model.revision;
      await press(t, f6);
      await press(t, f6);
      await press(t, tab);
      focused('formula');
      await t.enterText(key('formula'), '=1+2');
      await press(t, tab);
      await app.until(() => grid.selected == 'C2' && !grid.formulaDirty);
      expect(screen.model.revision, before + 1);
      expect(grid.raw('B2'), '=1+2');
      await press(t, LogicalKeyboardKey.f2);
      await t.enterText(key('cell-editor'), '475');
      await press(t, f6);
      await app.until(() => !grid.editing);
      focused('ribbon-Home');
      await press(t, esc);
      await app.drive(screen.flush);
      expect(grid.gridFocus.hasPrimaryFocus, isTrue);
      expect(grid.selected, 'C2');
      expect(grid.raw('C2'), '475');
      expect(screen.model.revision, before + 2);
      await app.drive(() => screen.history(false));
      expect(grid.raw('B2'), '=1+2');
      expect(grid.raw('C2'), '');
      await app.stop();
    },
  );

  testWidgets(
    'Mac announces the final worksheet selection only while the grid owns focus',
    (t) async {
      t.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(supportsAnnounce: true);
      addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
      final app = DesktopWorkflow(t);
      await app.start();
      await app.cell('A2', '455');
      await app.cell('A3', '170');
      await app.cell('A4', '=SUM(A2:A3)');
      await app.drive(() => app.screen.switchMode(true));
      final grid = app.screen.sheetKey.currentState!;
      await app.drive(() => grid.goTo('A2'));
      await t.pump(const Duration(milliseconds: 200));
      t.takeAnnouncements();
      await t.sendKeyEvent(down);
      await t.pump(const Duration(milliseconds: 25));
      await t.sendKeyEvent(down);
      await t.pump(const Duration(milliseconds: 45));
      expect(t.takeAnnouncements(), isEmpty);
      await t.pump(const Duration(milliseconds: 110));
      final utterances = t.takeAnnouncements();
      expect(utterances, hasLength(1));
      expect(utterances.single.message, contains('selection A4, 625'));
      await press(t, LogicalKeyboardKey.arrowUp, shift: true);
      await t.pump(const Duration(milliseconds: 110));
      expect(
        t.takeAnnouncements().single.message,
        contains('selection A3:A4, 2 rows by 1 column, active A3, 170'),
      );
      await t.sendKeyEvent(right);
      await t.pump(const Duration(milliseconds: 10));
      await press(t, f6);
      await t.pump(const Duration(milliseconds: 200));
      expect(t.takeAnnouncements(), isEmpty);
      await app.stop();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}
