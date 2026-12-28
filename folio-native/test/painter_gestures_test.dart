import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_native/src/format_painter_controls.dart';
import 'package:folio_native/src/sheet_view.dart';

void main() {
  late List<Map<String, dynamic>> paints, captures;
  late List<String> releases;
  Completer<Map<String, dynamic>>? pending;
  Completer<void>? saving;
  bool reject = false;

  setUp(() {
    paints = [];
    captures = [];
    releases = [];
    pending = null;
    saving = null;
    reject = false;
  });

  Future<SheetViewState> mount(
    WidgetTester t, {
    String id = 'a',
    String workspace = 'file',
    int revision = 4,
    int zoom = 100,
  }) async {
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SheetView(
            sheet: {
              'id': id,
              'name': 'Budget',
              'cells': {'A1': 'Title', 'B2': '100', 'C3': '=B2*2'},
              'zoom': zoom,
              'frozenPane': {'rows': 1, 'columns': 1},
              'hiddenRows': [4],
            },
            revision: revision,
            workspaceId: workspace,
            calculated: const {},
            onSelection: (_) {},
            onChanges: (_) async {},
            onFill: (_) async {},
            onPainterCommand: (action) async {
              if (action['op'] == 'releaseFormats') {
                releases.add(action['token'] as String);
                return {};
              }
              captures.add(action);
              if (pending != null) return pending!.future;
              return {'token': 'brush-${captures.length}'};
            },
            onPaste: (action) async {
              paints.add(action);
              if (reject) throw StateError('Range is protected');
              if (saving != null) await saving!.future;
            },
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    final sheet = t.state<SheetViewState>(find.byType(SheetView));
    if (captures.isEmpty) {
      addTearDown(() async {
        await t.pumpWidget(const SizedBox.shrink());
      });
      await sheet.select(0, 0);
      await t.pumpAndSettle();
    }
    return sheet;
  }

  Future<void> arm(WidgetTester t, SheetViewState sheet) async {
    unawaited(sheet.startFormatPainter());
    await t.pumpAndSettle();
    expect(sheet.painterToken, isNotNull);
  }

  Finder cell(String a) => find.byKey(Key('cell-$a'));
  Future<TestGesture> drag(WidgetTester t, String start, String end) async {
    final gesture = await t.startGesture(
      t.getCenter(cell(start)),
      kind: PointerDeviceKind.mouse,
    );
    await t.pump();
    await gesture.moveTo(t.getCenter(cell(end)));
    await t.pump();
    return gesture;
  }

  testWidgets(
    'Preview a reverse drag across a frozen pane before painting exactly one rectangle',
    (t) async {
      final state = await mount(t, zoom: 125);
      await arm(t, state);
      expect(captures.single, {
        'op': 'captureFormats',
        'sheetId': 'a',
        'workspaceId': 'file',
        'baseRevision': 4,
        'range': 'A1',
      });
      final g = await drag(t, 'C5', 'A1');
      expect(paints, isEmpty);
      expect(state.selectedRange, 'A1');
      expect(find.textContaining('Paint A1:C5'), findsOneWidget);
      expect(
        t
            .widget<Container>(find.byKey(const Key('sheet-frame-C5')))
            .foregroundDecoration,
        isA<BoxDecoration>(),
      );
      await g.up();
      await t.pumpAndSettle();
      expect(paints.single, {
        'op': 'paintFormats',
        'token': 'brush-1',
        'sheetId': 'a',
        'workspaceId': 'file',
        'baseRevision': 4,
        'range': 'A1:C5',
      });
      expect(state.selectedRange, 'A1:C5');
      expect(state.painterToken, isNull);
      expect(releases, ['brush-1']);
    },
  );

  testWidgets(
    'Escape, canceled pointer, release beyond grid, changed revision and tab never commit a preview',
    (t) async {
      final state = await mount(t);
      await arm(t, state);
      final canceled = await drag(t, 'B2', 'C3');
      await canceled.cancel();
      await t.pumpAndSettle();
      final outside = await drag(t, 'B2', 'C3');
      await outside.moveTo(const Offset(1, 1));
      await outside.up();
      await t.pumpAndSettle();
      expect(paints, isEmpty);
      final changed = await drag(t, 'B2', 'C3');
      await mount(t, revision: 5);
      await changed.up();
      await t.pumpAndSettle();
      final another = await drag(t, 'B2', 'C3');
      await mount(t, id: 'b', revision: 5);
      await another.up();
      await t.pumpAndSettle();
      final escape = await drag(t, 'B2', 'C3');
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await escape.up();
      await t.pumpAndSettle();
      expect(paints, isEmpty);
      expect(state.painterToken, isNull);
      expect(releases, ['brush-1']);
    },
  );

  testWidgets(
    'Escape or a different workbook cancels a pending format capture and releases its token',
    (t) async {
      final state = await mount(t);
      state.gridFocus.requestFocus();
      await t.pump();
      for (final cancel in [true, false]) {
        pending = Completer();
        unawaited(state.startFormatPainter());
        await t.pumpAndSettle();
        expect(captures.length, cancel ? 1 : 2);
        if (cancel) {
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
        } else {
          await mount(t, workspace: 'other');
        }
        pending!.complete({'token': 'late-$cancel'});
        await t.pumpAndSettle();
        expect(state.painterToken, isNull);
      }
      expect(releases, ['late-true', 'late-false']);
      expect(paints, isEmpty);
    },
  );

  testWidgets(
    'Retry a rejected target and do not steal a later selection while saving',
    (t) async {
      final state = await mount(t);
      reject = true;
      await arm(t, state);
      await t.tap(cell('B2'));
      await t.pumpAndSettle();
      expect(find.textContaining('Range is protected'), findsOneWidget);
      expect(state.painterToken, isNotNull);
      expect(state.selectedRange, 'A1');
      reject = false;
      saving = Completer();
      await t.tap(cell('C3'));
      await t.pumpAndSettle();
      expect(paints, hasLength(2));
      await t.tap(cell('D5'));
      await t.pumpAndSettle();
      expect(paints, hasLength(2));
      await state.select(4, 0);
      var saved = false;
      unawaited(
        state.flush().then((_) {
          saved = true;
        }),
      );
      await t.pumpAndSettle();
      expect(saved, isFalse);
      saving!.complete();
      await t.pumpAndSettle();
      expect(saved, isTrue);
      expect(state.selectedRange, 'A5');
      expect(releases, ['brush-1']);
    },
  );

  testWidgets(
    'Format shortcuts wait for explicit Apply and reuse the pattern until Escape',
    (t) async {
      final state = await mount(t);
      state.gridFocus.requestFocus();
      await t.pump();
      final mac = Theme.of(state.context).platform == TargetPlatform.macOS;
      Future<void> key(LogicalKeyboardKey letter) async {
        final mod = mac
            ? LogicalKeyboardKey.metaLeft
            : LogicalKeyboardKey.controlLeft;
        await t.sendKeyDownEvent(mod);
        await t.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
        await t.sendKeyEvent(letter);
        await t.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
        await t.sendKeyUpEvent(mod);
        await t.pumpAndSettle();
      }

      await key(LogicalKeyboardKey.keyC);
      expect(captures.single['range'], 'A1');
      expect(find.byType(PainterBar), findsOneWidget);
      await t.tap(cell('B2'));
      await t.pumpAndSettle();
      expect(paints, isEmpty);
      await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await t.pumpAndSettle();
      await key(LogicalKeyboardKey.keyV);
      expect(paints.single['range'], 'B2:C2');
      expect(state.painterToken, isNotNull);
      await t.tap(cell('A3'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('apply-format-painter')));
      await t.pumpAndSettle();
      expect(paints.last['range'], 'A3:A3');
      expect(state.gridFocus.hasPrimaryFocus, isTrue);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(releases, ['brush-1']);
      await key(LogicalKeyboardKey.keyV);
      expect(paints, hasLength(2));
      expect(find.textContaining('Copy formatting first'), findsOneWidget);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.linux,
      TargetPlatform.macOS,
    }),
  );
}
