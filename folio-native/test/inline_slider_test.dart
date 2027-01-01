import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_native/src/inline_slider.dart';
import 'package:folio_native/src/sheet_zoom.dart';

void main() {
  testWidgets(
    'Zoom has a single accessible value, keyboard steps and drag preview',
    (tester) async {
      var zoom = 100;
      final commits = <int>[];
      final previews = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: StatefulBuilder(
                builder: (context, update) => SheetZoomControl(
                  zoom: zoom,
                  onZoom: (value, {required commit}) {
                    if (!commit) {
                      previews.add(value);
                      return;
                    }
                    commits.add(value);
                    update(() => zoom = value);
                  },
                ),
              ),
            ),
          ),
        ),
      );
      final control = find.byKey(const Key('zoom-slider'));
      final node = tester.getSemantics(control);
      expect(node.getSemanticsData().flagsCollection.isSlider, isTrue);
      expect(node.getSemanticsData().value, 'Zoom 100%');
      expect(node.getSemanticsData().increasedValue, 'Zoom 101%');
      node.owner!.performAction(node.id, ui.SemanticsAction.increase);
      await tester.pump();
      expect(zoom, 101);
      expect(node.getSemanticsData().value, 'Zoom 101%');
      node.owner!.performAction(node.id, ui.SemanticsAction.decrease);
      await tester.pump();
      expect(zoom, 100);

      await tester.tapAt(tester.getTopLeft(control) + const Offset(1, 12));
      await tester.pumpAndSettle();
      expect(zoom, minZoom);
      for (final (key, value) in [
        (LogicalKeyboardKey.arrowRight, 11),
        (LogicalKeyboardKey.pageUp, 21),
        (LogicalKeyboardKey.arrowDown, 20),
        (LogicalKeyboardKey.pageDown, minZoom),
        (LogicalKeyboardKey.end, maxZoom),
        (LogicalKeyboardKey.home, minZoom),
      ]) {
        await tester.sendKeyEvent(key);
        await tester.pump();
        expect(zoom, value);
        expect(node.getSemanticsData().value, 'Zoom $value%');
      }
      previews.clear();
      commits.clear();
      final start = tester.getTopLeft(control) + const Offset(6, 12);
      final drag = await tester.startGesture(start);
      await drag.moveBy(const Offset(45, 0));
      await tester.pump();
      expect(previews.last, greaterThan(100));
      expect(commits, isEmpty);
      expect(node.getSemanticsData().value, 'Zoom ${previews.last}%');
      await drag.moveBy(const Offset(100, 0));
      await tester.pump();
      expect(previews.last, maxZoom);
      await drag.up();
      await tester.pumpAndSettle();
      expect(commits, [maxZoom]);
      expect(zoom, maxZoom);
    },
  );

  testWidgets('Gradient steps respect range, direction and a locked stop', (
    tester,
  ) async {
    final seen = <double>[];
    const key = Key('fill');
    Future<void> mount({bool locked = false}) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Center(
              child: InlineSlider(
                key: key,
                label: 'Position',
                min: 0.2,
                max: locked ? 0.2 : 0.6,
                divisions: 4,
                value: 0.2,
                onChanged: locked ? null : seen.add,
                format: (v) => '${(v * 100).round()}%',
              ),
            ),
          ),
        ),
      );
    }

    final slider = find.byKey(key);
    await mount();
    await tester.tap(slider);
    await tester.pumpAndSettle();
    expect(seen.single, closeTo(.4, .0001));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(seen.last, closeTo(.3, .0001));
    await tester.tapAt(tester.getTopLeft(slider) + const Offset(2, 20));
    await tester.pump();
    expect(seen.last, closeTo(.6, .0001));
    await mount(locked: true);
    await tester.pumpAndSettle();
    final data = tester.getSemantics(slider).getSemanticsData();
    expect(data.label, 'Position');
    expect(data.value, '20%');
    expect(data.hasAction(ui.SemanticsAction.increase), isFalse);
    expect(data.hasAction(ui.SemanticsAction.decrease), isFalse);
    seen.clear();
    await tester.drag(slider, const Offset(-35, 0));
    expect(seen, isEmpty);
  });
}
