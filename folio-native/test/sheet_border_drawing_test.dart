import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_native/src/sheet_border_drawing.dart';
import 'package:folio_native/src/sheet_borders.dart';
import 'package:folio_native/src/sheet_view.dart';

void main() {
  testWidgets(
    'adjacent grid cells share one double edge, including at a frozen boundary',
    (t) async {
      const line = {'style': 'double', 'color': '#21634A'};
      const box = {
        'border': {'left': line, 'right': line, 'top': line, 'bottom': line},
      };
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SheetView(
              sheet: const {
                'id': 's',
                'name': 'Summary',
                'cells': {},
                'frozenPane': {'rows': 1, 'columns': 1},
                'cellStyles': {
                  'A1': box,
                  'A2': box,
                  'B1': box,
                  'B2': box,
                  'C2': {
                    'border': {
                      'left': {'style': 'double', 'color': '#C00000'},
                    },
                  },
                },
              },
              calculated: const {},
              onSelection: (_) {},
              onChanges: (_) async {},
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      Border frame(String cell) =>
          (t.widget<Container>(find.byKey(Key('sheet-frame-$cell'))).decoration
                      as BoxDecoration)
                  .border
              as Border;
      expect(frame('A1').right.width, 3);
      expect(frame('A1').bottom.width, 3);
      expect(frame('B1').left, BorderSide.none);
      expect(frame('A2').top, BorderSide.none);
      expect(frame('B2').top, BorderSide.none);
      expect(frame('B2').left, BorderSide.none);
      expect(frame('B2').bottom.width, 3);
      expect(frame('B2').right.width, 3);
      expect(
        frame('C2').left.color,
        const Color(0xffc00000),
        reason: 'keep distinct colours',
      );
      expect(
        box['border']!['left'],
        line,
        reason: 'painting does not mutate the file',
      );
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'patterned edges have visible gaps and distinct pixel sequences',
    (t) async {
      final samples = <String, String>{};
      final borders = <Border>{};
      for (final (line, _) in borderLineStyles) {
        final edge = {'style': line, 'color': '#D00000'};
        final frame = cellBorder({
          'border': {'top': edge, 'left': edge, 'right': edge, 'bottom': edge},
        }, BorderSide.none)!;
        borders.add(frame);
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        canvas.drawColor(Colors.white, BlendMode.src);
        frame.paint(canvas, const Rect.fromLTWH(0, 0, 72, 72));
        final picture = recorder.endRecording();
        final image = await t.runAsync(() => picture.toImage(72, 72));
        final bytes = await t.runAsync(
          () => image!.toByteData(format: ui.ImageByteFormat.rawRgba),
        );
        final data = bytes!.buffer.asUint8List();
        int ink(int x, int y) => 255 - data[(y * 72 + x) * 4 + 1];
        List<int> scan(int depth) => [
          for (var x = 4; x < 68; x++) ink(x, depth),
        ];
        final horizontal = scan(0);
        final vertical = [for (var y = 4; y < 68; y++) ink(0, y)];
        // Slanted polygons get different edge coverage when transposed.
        // Compare the occupied pixels there and require exact coverage on
        // every axis-aligned line.
        if (line == 'slantDashDot') {
          expect(
            vertical.map((v) => v >= 128),
            horizontal.map((v) => v >= 128),
          );
        } else {
          expect(vertical, horizontal, reason: line);
        }
        expect(horizontal.any((v) => v > 0), isTrue, reason: line);
        if (line == 'double') {
          expect(scan(1).every((v) => v == 0), isTrue);
          expect(scan(2), horizontal);
          expect(ink(46, 70), 0);
          expect(ink(70, 46), 0);
        } else if (!['hair', 'thin', 'medium', 'thick'].contains(line)) {
          expect(horizontal.contains(0), isTrue, reason: line);
        }
        samples[line] = [horizontal, scan(1), scan(2)].toString();
        image!.dispose();
        picture.dispose();
      }
      expect(
        samples.values.toSet(),
        hasLength(13),
        reason: 'every Excel line style should be distinguishable',
      );
      expect(
        borders,
        hasLength(13),
        reason: 'changing dotted to dashed must invalidate the decoration',
      );
    },
  );

  testWidgets(
    'draw a line, outline and grid with previews, keyboard and cancellation',
    (t) async {
      final actions = <Map>[];
      Future<void> mount(String id, {int revision = 11, int zoom = 100}) async {
        await t.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SheetView(
                sheet: {
                  'id': id,
                  'name': 'Summary',
                  'cells': {'A1': 'Label'},
                  'zoom': zoom,
                  'frozenPane': {'rows': 1, 'columns': 1},
                },
                revision: revision,
                workspaceId: 'trial',
                calculated: const {},
                onSelection: (_) {},
                onChanges: (_) async {},
                onFill: (action) async {},
                onBorders: (action) async => actions.add(action),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
      }

      await mount('s');
      final state = t.state<SheetViewState>(find.byType(SheetView));
      Future<void> choose(String key) async {
        await t.tap(find.byKey(const Key('borders-menu')));
        await t.pumpAndSettle();
        final item = find.byKey(Key(key));
        await t.ensureVisible(item);
        await t.pumpAndSettle();
        await t.tap(item);
        await t.pumpAndSettle();
      }

      Rect rect(String a) => t.getRect(find.byKey(Key('cell-$a')));
      BoxDecoration? preview(String a) =>
          t
                  .widget<Container>(find.byKey(Key('sheet-frame-$a')))
                  .foregroundDecoration
              as BoxDecoration?;
      Future<TestGesture> draw(Offset start, Offset end) async {
        final g = await t.startGesture(start, kind: ui.PointerDeviceKind.mouse);
        await t.pump();
        await g.moveTo(end);
        await t.pump();
        return g;
      }

      await choose('border-line-dashed');
      await choose('color:#0070C0');
      await choose('border-tool-draw');
      expect(find.byType(BorderToolBar), findsOneWidget);
      expect(find.byKey(const Key('fill-handle')), findsNothing);
      final before = state.selectedRange;
      final g = await draw(
        rect('D2').bottomCenter - const Offset(0, 1),
        rect('B2').bottomCenter + const Offset(0, 1),
      );
      expect(actions, isEmpty);
      expect(preview('C2')?.border?.bottom.color, const Color(0xff0070c0));
      expect(preview('C2')?.border?.top, BorderSide.none);
      await g.up();
      await t.pumpAndSettle();
      expect(actions.single, {
        'sheetId': 's',
        'range': 'B2:D2',
        'preset': 'bottom',
        'color': '#0070C0',
        'line': 'dashed',
        'baseRevision': 11,
      });
      expect(state.selectedRange, before);
      expect(preview('C2'), isNull);

      final box = await draw(rect('D4').center, rect('A1').center);
      await box.up();
      await t.pumpAndSettle();
      expect(actions.last['range'], 'A1:D4');
      expect(actions.last['preset'], 'outside');
      await t.tapAt(rect('C2').centerLeft + const Offset(1, 0));
      await t.pumpAndSettle();
      expect(actions.last['range'], 'C2');
      expect(actions.last['preset'], 'left');

      await choose('border-tool-grid');
      final grid = await draw(rect('B2').center, rect('D4').center);
      expect(preview('C3')?.border?.bottom.width, 1);
      expect(preview('C3')?.border?.top, BorderSide.none);
      await grid.up();
      await t.pumpAndSettle();
      expect(actions.last['range'], 'B2:D4');
      expect(actions.last['preset'], 'all');
      expect(actions, hasLength(4));

      await choose('border-tool-erase');
      final eraser = await draw(
        rect('B3').centerRight - const Offset(1, 0),
        rect('B1').centerRight - const Offset(1, 0),
      );
      await eraser.up();
      await t.pumpAndSettle();
      expect(actions.last['range'], 'B1:B3');
      expect(actions.last['preset'], 'right');
      expect(actions.last['erase'], true);
      await state.goTo('B2:C4');
      await t.pumpAndSettle();
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pumpAndSettle();
      expect(actions.last['range'], 'B2:C4');
      expect(actions.last['preset'], 'none');
      expect(actions, hasLength(6));

      final canceled = await draw(rect('A1').center, rect('B2').center);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      await canceled.up();
      await t.pumpAndSettle();
      expect(find.byType(BorderToolBar), findsNothing);
      expect(find.byKey(const Key('fill-handle')), findsOneWidget);
      expect(actions, hasLength(6));
      await choose('border-tool-draw');
      final outside = await draw(rect('C3').center, const Offset(5, 5));
      await outside.up();
      await t.pumpAndSettle();
      expect(actions, hasLength(6));
      final stale = await draw(rect('C3').center, rect('B1').center);
      await mount('s', revision: 12);
      await stale.up();
      await t.pumpAndSettle();
      expect(actions, hasLength(6));
      final switched = await draw(rect('C2').center, rect('B1').center);
      await mount('other', revision: 12, zoom: 130);
      await switched.up();
      await t.pumpAndSettle();
      expect(actions, hasLength(6));
      expect(find.byType(BorderToolBar), findsNothing);
      await choose('border-tool-grid');
      final zoomed = await draw(rect('A1').center, rect('C3').center);
      await zoomed.up();
      await t.pumpAndSettle();
      expect(actions.last['range'], 'A1:C3');
      expect(actions.last['sheetId'], 'other');
      await t.tap(find.byKey(const Key('border-done')));
      await t.pumpAndSettle();
      expect(find.byType(BorderToolBar), findsNothing);
      await t.pumpWidget(const SizedBox());
    },
  );
}
