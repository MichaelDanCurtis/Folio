import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_native/src/sheet_fill_dialog.dart';
import 'package:folio_native/src/sheet_fills.dart';
import 'package:folio_native/src/sheet_view.dart';

const _stops = [
  {'position': 0.0, 'color': '#FF0000'},
  {'position': 0.5, 'color': '#00FF00'},
  {'position': 1.0, 'color': '#0000FF'},
];
const _center = {
  'type': 'path',
  'left': .2,
  'right': .8,
  'top': .2,
  'bottom': .8,
  'stops': _stops,
};

void main() {
  testWidgets(
    'patterns, gradient orientation, clipping and selection render actual ink',
    (t) async {
      Future<List<int>> paint(Object? value, {bool selected = false}) async {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        canvas.drawColor(Colors.white, BlendMode.src);
        final decoration = cellFill(
          value,
          fallback: Colors.white,
          selected: selected,
        );
        final painter = decoration.createBoxPainter();
        painter.paint(
          canvas,
          const Offset(1, 1),
          const ImageConfiguration(size: Size(64, 64)),
        );
        painter.dispose();
        final picture = recorder.endRecording();
        final image = await t.runAsync(() => picture.toImage(66, 66));
        final bytes = await t.runAsync(
          () => image!.toByteData(format: ui.ImageByteFormat.rawRgba),
        );
        final result = bytes!.buffer.asUint8List().toList();
        image!.dispose();
        picture.dispose();
        return result;
      }

      int channel(List<int> bytes, int x, int y, [int i = 0]) =>
          bytes[((y + 1) * 66 + x + 1) * 4 + i];
      final samples = <String>{};
      for (final name in fillPatterns.keys) {
        final bytes = await paint({
          'type': 'pattern',
          'pattern': name,
          'foreground': '#000000',
          'background': '#FFFFFF',
        });
        final red = [
          for (int y = 0; y < 64; y++)
            for (int x = 0; x < 64; x++) channel(bytes, x, y),
        ];
        samples.add(red.toString());
        expect(red, contains(0), reason: name);
        expect(red, contains(255), reason: name);
        expect(channel(bytes, -1, 3), 255, reason: name);
        expect(channel(bytes, 64, 3), 255, reason: name);
        const fractions = {
          'gray0625': .0625,
          'gray125': .125,
          'lightGray': .25,
          'mediumGray': .5,
          'darkGray': .75,
        };
        if (fractions.containsKey(name)) {
          expect(
            red.where((r) => r == 0).length / 4096,
            fractions[name],
            reason: name,
          );
        }
      }
      expect(samples, hasLength(17));
      for (final (degree, x, y) in [
        (0, 0, 32),
        (90, 32, 0),
        (180, 63, 32),
        (270, 32, 63),
        (45, 0, 0),
      ]) {
        final bytes = await paint({
          'type': 'linear',
          'degree': degree,
          'stops': _stops,
        });
        expect(channel(bytes, x, y), greaterThan(244), reason: '$degree');
        expect(channel(bytes, 31, 32, 1), greaterThan(244), reason: '$degree');
        expect(
          channel(bytes, 63 - x, 63 - y, 2),
          greaterThan(244),
          reason: '$degree',
        );
      }
      final path = await paint(_center);
      expect(channel(path, 32, 32), 255);
      expect(channel(path, 17, 18), 255);
      for (final (x, y) in [(0, 32), (32, 0), (63, 32), (32, 63)]) {
        expect(channel(path, x, y, 2), greaterThan(226));
      }
      expect(
        channel(await paint(_center, selected: true), 32, 32),
        lessThan(255),
      );
      final malformed = await paint({
        'type': 'linear',
        'degree': 0,
        'stops': [],
      });
      expect(channel(malformed, 0, 0), 255);
    },
  );

  testWidgets(
    'Fill editor checks hex, selected range, stops, cancellation, and stale targets',
    (t) async {
      final formats = <(List<String>, Map, int?)>[];
      Future<void> mount(int revision) async {
        await t.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SheetView(
                sheet: {
                  'id': 's',
                  'name': 'Summary',
                  'cells': {'B2': 'value'},
                  'cellStyles': {
                    'C3': {'fill': _center},
                  },
                },
                workspaceId: 'work',
                revision: revision,
                calculated: const {},
                onSelection: (_) {},
                onChanges: (_) async {},
                onFormat: (addresses, style, {baseRevision}) async =>
                    formats.add((addresses, style, baseRevision)),
                onBorders: (_) async {},
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
      }

      await mount(5);
      final state = t.state<SheetViewState>(find.byType(SheetView));
      await state.goTo('B2:C3');
      await t.pumpAndSettle();
      Finder by(String key) => find.byKey(Key(key));
      Future<void> click(String key) async {
        await t.ensureVisible(by(key));
        await t.pumpAndSettle();
        await t.tap(by(key));
        await t.pumpAndSettle();
      }

      Future<void> open() async {
        await click('fill-color-menu');
        await click('fill-custom');
        expect(find.byType(SheetFillDialog), findsOneWidget);
      }

      await open();
      expect(find.textContaining('Mixed fills'), findsOneWidget);
      await t.enterText(by('solid-hex'), '#xx');
      await t.pumpAndSettle();
      expect(t.widget<FilledButton>(by('apply-cell-fill')).onPressed, isNull);
      await t.enterText(by('solid-hex'), 'b6ccda');
      await t.pumpAndSettle();
      await click('apply-cell-fill');
      expect(formats.single.$1, unorderedEquals(['B2', 'B3', 'C2', 'C3']));
      expect(formats.single.$2, {'fill': '#B6CCDA'});
      expect(formats.single.$3, 5);

      await open();
      await click('fill-mode-pattern');
      await click('pattern-#00B050');
      await click('background-#FFFFFF');
      await click('fill-pattern');
      await t.ensureVisible(find.text('Thin grid').last);
      await t.pumpAndSettle();
      await t.tap(find.text('Thin grid').last);
      await t.pumpAndSettle();
      await click('apply-cell-fill');
      expect(formats.last.$2, {
        'fill': {
          'type': 'pattern',
          'pattern': 'lightGrid',
          'foreground': '#00B050',
          'background': '#FFFFFF',
        },
      });

      await open();
      await click('fill-mode-linear');
      await click('fill-add-stop');
      await click('stop-#7030A0');
      await click('apply-cell-fill');
      final gradient = formats.last.$2['fill'];
      expect(gradient['type'], 'linear');
      expect(gradient['degree'], 90);
      expect(gradient['stops'], hasLength(3));
      expect(gradient['stops'][1], {'position': .5, 'color': '#7030A0'});

      await state.goTo('C3');
      await t.pumpAndSettle();
      await open();
      expect(t.widget<ChoiceChip>(by('fill-mode-path')).selected, isTrue);
      await click('fill-remove-stop');
      await click('apply-cell-fill');
      final center = formats.last.$2['fill'];
      expect(center['type'], 'path');
      expect(center['stops'], hasLength(2));
      expect(center['right'], .8);
      await open();
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(formats, hasLength(4));
      await open();
      await mount(6);
      await click('fill-clear');
      expect(formats, hasLength(4));
      expect(
        find.textContaining('selection or workbook changed'),
        findsOneWidget,
      );
      await t.pump(const Duration(seconds: 5));
      await t.pumpAndSettle();

      await click('borders-menu');
      await click('border-more-color');
      await t.enterText(by('border-ink-hex'), '1907ad');
      await t.pumpAndSettle();
      await click('apply-border-color');
      expect(state.borderColor, '#1907AD');
      await t.pumpWidget(const SizedBox());
    },
  );
}
