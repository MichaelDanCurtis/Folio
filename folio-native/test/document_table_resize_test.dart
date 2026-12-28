import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:folio_native/src/document_table_geometry.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_native/src/document_table_resize.dart';
import 'package:folio_native/src/document_table_view.dart';

Map<String, dynamic> sampleTable({
  List<num> widths = const [4000, 4000],
  String layout = 'autofit',
  String alignment = 'left',
  int indent = 0,
  Map? height,
  String text = 'Deck',
}) => {
  'type': 'table',
  'attrs': {
    'columnWidths': widths,
    'layout': layout,
    'alignment': alignment,
    'indentTwips': indent,
  },
  'content': [
    {
      'type': 'tableRow',
      if (height != null) 'attrs': {'height': height},
      'content': [
        for (final title in [text, 'B'])
          {
            'type': 'tableCell',
            'attrs': {'colspan': 1, 'rowspan': 1},
            'content': [
              {
                'type': 'paragraph',
                'content': [
                  {'type': 'text', 'text': title},
                ],
              },
            ],
          },
      ],
    },
  ],
};

Widget showTable(Map node, ValueChanged<Map>? changed, {double scale = 1}) =>
    MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: Transform.scale(
            scale: scale,
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 400,
              child: DocumentTableView(node: node, onResize: changed),
            ),
          ),
        ),
      ),
    );

Rect rect(WidgetTester t, int c) =>
    t.getRect(find.byKey(ValueKey('table-cell-0-$c')));

Future<TestGesture> drag(WidgetTester t, Offset start, Offset by) async {
  final g = await t.startGesture(start, kind: PointerDeviceKind.mouse);
  await g.moveBy(by);
  await t.pump();
  return g;
}

void main() {
  test('borders are found near interior columns and row bottoms', () {
    final g = TableGridGeometry()
      ..xs = [0, 100, 250]
      ..ys = [0, 30, 60, 90]
      ..cells = [
        // A heading merged across both columns, then two plain rows, the
        // second column's last two cells merged down.
        (row: 0, col: 0, rows: 1, cols: 2),
        (row: 1, col: 0, rows: 1, cols: 1),
        (row: 1, col: 1, rows: 2, cols: 1),
        (row: 2, col: 0, rows: 1, cols: 1),
      ];
    // No column border inside the merged heading.
    expect(tableBorderAt(g, const Offset(100, 15)), isNull);
    expect(tableBorderAt(g, const Offset(100, 45)), (column: true, index: 0));
    // No row border inside the cell merged down.
    expect(tableBorderAt(g, const Offset(200, 60)), isNull);
    expect(tableBorderAt(g, const Offset(50, 60)), (column: false, index: 1));
    expect(tableBorderAt(g, const Offset(102, 40)), (column: true, index: 0));
    expect(tableBorderAt(g, const Offset(50, 28)), (column: false, index: 0));
    expect(tableBorderAt(g, const Offset(50, 89)), (column: false, index: 2));
    expect(tableBorderAt(g, const Offset(50, 15)), isNull);
    // The outer edges target the end columns, even on the merged row.
    expect(tableBorderAt(g, const Offset(249, 15)), (column: true, index: 1));
    expect(tableBorderAt(g, const Offset(1, 15)), (column: true, index: -1));
    expect(tableBorderSegments(g, (column: true, index: 0)), [
      (start: 30.0, end: 90.0),
    ]);
    expect(tableBorderSegments(g, (column: false, index: 1)), [
      (start: 0.0, end: 100.0),
    ]);
    g.left = 50;
    expect(tableBorderSegments(g, (column: false, index: 2)), [
      (start: 50.0, end: 300.0),
    ]);
    expect(tableBorderAt(g, const Offset(1, 15)), isNull);
    expect(tableBorderAt(g, const Offset(51, 15)), (column: true, index: -1));
    expect(tableBorderAt(g, const Offset(149, 45)), (column: true, index: 0));
  });

  test('columns keep their total and a minimum width', () {
    final node = {
      'type': 'table',
      'attrs': {
        'columnWidths': [2000, 2000],
      },
      'content': [],
    };
    expect(
      resizeTableColumns(
        node,
        [2000, 2000],
        0,
        40,
        400,
      )['attrs']['columnWidths'],
      [2400, 1600],
    );
    expect(
      resizeTableColumns(
        node,
        [2000, 2000],
        0,
        900,
        400,
      )['attrs']['columnWidths'],
      [4000 - minColumnTwips, minColumnTwips],
    );
    expect(node['attrs'], {
      'columnWidths': [2000, 2000],
    });
  });

  test('rows get an at-least height, and exact stays exact', () {
    final node = {
      'type': 'table',
      'content': [
        {'type': 'tableRow', 'content': []},
        {
          'type': 'tableRow',
          'attrs': {
            'height': {'rule': 'exact', 'value': 600},
          },
          'content': [],
        },
      ],
    };
    expect(resizeTableRow(node, 0, 40)['content'][0]['attrs']['height'], {
      'rule': 'atLeast',
      'value': 600,
    });
    expect(resizeTableRow(node, 1, 1)['content'][1]['attrs']['height'], {
      'rule': 'exact',
      'value': minRowTwips,
    });
  });

  testWidgets('cells keep their clicks; only borders resize', (t) async {
    Map cell(String s) => {
      'type': 'tableCell',
      'attrs': {'colspan': 1, 'rowspan': 1},
      'content': [
        {
          'type': 'paragraph',
          'content': [
            {'type': 'text', 'text': s},
          ],
        },
      ],
    };
    final node = {
      'type': 'table',
      'attrs': {
        'columnWidths': [4000, 4000],
      },
      'content': [
        {
          'type': 'tableRow',
          'content': [cell('A'), cell('B')],
        },
      ],
    };
    final events = <Object>[];
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DocumentTableView(
            node: node,
            onCell: (r, c) => events.add('$r,$c'),
            onResize: events.add,
          ),
        ),
      ),
    );
    await t.tap(find.byKey(const ValueKey('table-cell-0-1')));
    await t.pumpAndSettle();
    expect(events, ['0,1']);
    final a = t.getRect(find.byKey(const ValueKey('table-cell-0-0')));
    await t.dragFrom(Offset(a.right, a.center.dy), const Offset(-30, 0));
    await t.pumpAndSettle();
    expect(events, hasLength(2));
    final widths = (events.last as Map)['attrs']['columnWidths'] as List;
    expect(widths[0], lessThan(4000));
    expect(widths[0] + widths[1], 8000);
  });

  test('an outer drag pins the displayed grid and anchors the far edge', () {
    Map attrs(Map n, bool left, double dx) => resizeTableEdge(
      n,
      n['attrs']['columnWidths'],
      left: left,
      dx: dx,
      available: 400,
    )['attrs'];
    final node = sampleTable();
    expect(attrs(node, true, 40), {
      'columnWidths': [2400, 3000],
      'indentTwips': 600,
      'alignment': 'left',
      'layout': 'fixed',
    });
    expect(attrs(node, false, -25)['columnWidths'], [3000, 2625]);
    expect(attrs(node, false, 20), node['attrs']);
    expect(attrs(node, true, -500), node['attrs']);
    expect(attrs(node, false, -500)['columnWidths'], [3000, minColumnTwips]);
    expect(attrs(node, true, 500)['indentTwips'], 3000 - minColumnTwips);
    expect(node['attrs']['columnWidths'], [4000, 4000]);
    final center = sampleTable(
      widths: [1500, 1500],
      layout: 'fixed',
      alignment: 'center',
    );
    expect(attrs(center, true, 20), {
      'columnWidths': [1200, 1500],
      'indentTwips': 1800,
      'alignment': 'left',
      'layout': 'fixed',
    });
    expect(attrs(center, false, 800)['columnWidths'], [1500, 3000]);
    expect(attrs(center, false, 800)['indentTwips'], 1500);
    final right = sampleTable(
      widths: [1500, 1500],
      layout: 'fixed',
      alignment: 'right',
    );
    expect(attrs(right, true, -100)['alignment'], 'right');
    expect(attrs(right, true, -100)['columnWidths'], [3000, 1500]);
    expect(attrs(right, false, -50)['indentTwips'], 3000);
    expect(attrs(right, false, -50)['columnWidths'], [1500, 750]);
    final narrow = sampleTable(
      widths: [150, 500],
      layout: 'fixed',
      indent: 600,
    );
    expect(attrs(narrow, true, 180), narrow['attrs']);
    expect(attrs(narrow, true, -200)['columnWidths'], [750, 500]);
    expect(resizeTableColumns(narrow, [150, 500], 0, -90, 650 / 15), narrow);
    expect(
      resizeTableColumns(
        narrow,
        [150, 500],
        0,
        90,
        650 / 15,
      )['attrs']['columnWidths'],
      [290, 360],
    );
  });

  test(
    'a one-column drag respects rounding, offsets and imported oversize widths',
    () {
      final node = sampleTable(layout: 'fixed', indent: 300, widths: [6500]);
      Map edited(double dx) =>
          resizeTableEdge(node, [6500], left: false, dx: dx, available: 400);
      expect(edited(40), node);
      expect(edited(-80)['attrs']['columnWidths'], [5300]);
      expect(documentTableBounds(edited(-80), [5300], 400), (
        left: 20.0,
        width: 5300 / 15,
      ));
      final proportional = sampleTable(widths: [1, 1, 1, 1, 1, 1, 1]);
      final resized = resizeTableEdge(
        proportional,
        [1, 1, 1, 1, 1, 1, 1],
        left: true,
        dx: 5,
        available: 401,
      );
      final widths = List<int>.from(resized['attrs']['columnWidths']);
      expect(widths.reduce((a, b) => a + b) + 75, 401 * 15);
      expect(widths[1], (401 * 15 * 2 / 7).round() - (401 * 15 / 7).round());
    },
  );

  testWidgets('column preview wraps and cancels without a document change', (
    t,
  ) async {
    final events = <Map>[];
    final node = sampleTable(text: 'Deck timber estimate');
    await t.pumpWidget(showTable(node, events.add));
    final first = rect(t, 0);
    final g = await drag(t, first.centerRight, const Offset(-120, 0));
    expect(rect(t, 0).width, closeTo(first.width - 120, .01));
    expect(rect(t, 0).height, greaterThan(first.height));
    expect(events, isEmpty);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    expect(rect(t, 0), first);
    await g.moveBy(const Offset(-30, 0));
    await g.up();
    await t.pumpAndSettle();
    expect(events, isEmpty);
    expect(rect(t, 0), first);
    final other = await drag(t, first.centerRight, const Offset(60, 0));
    await other.cancel();
    await t.pumpAndSettle();
    expect(rect(t, 0), first);
    expect(events, isEmpty);
  });

  testWidgets(
    'zoomed outer edges move in document units and commit only on release',
    (t) async {
      final events = <Map>[];
      final node = sampleTable();
      await t.pumpWidget(showTable(node, events.add, scale: 1.5));
      final first = rect(t, 0);
      final g = await drag(
        t,
        first.centerLeft + const Offset(1, 0),
        const Offset(60, 0),
      );
      expect(rect(t, 0).left, closeTo(60, .01));
      expect(rect(t, 0).right, closeTo(first.right, .01));
      expect(events, isEmpty);
      await g.up();
      await t.pumpAndSettle();
      expect(events.single['attrs']['indentTwips'], 600);
      expect(events.single['attrs']['columnWidths'], [2400, 3000]);
      await t.pumpWidget(showTable(events.single, events.add, scale: 1.5));
      final end = rect(t, 1).centerRight - const Offset(1, 0);
      final r = await drag(t, end, const Offset(-30, 0));
      await r.up();
      await t.pumpAndSettle();
      expect(events, hasLength(2));
      expect(events.last['attrs']['columnWidths'], [2400, 2700]);
      expect(events.last['attrs']['indentTwips'], 600);
    },
  );

  testWidgets(
    'automatic content limits, exact height and a drag back to start',
    (t) async {
      final events = <Map>[];
      final node = sampleTable();
      await t.pumpWidget(showTable(node, events.add));
      final first = rect(t, 0);
      final start = first.bottomCenter - const Offset(0, 1);
      final shrink = await drag(t, start, const Offset(0, -20));
      expect(rect(t, 0), first);
      await shrink.up();
      await t.pumpAndSettle();
      expect(events, isEmpty);
      final reset = await drag(t, start, const Offset(0, 40));
      expect(rect(t, 0).height, closeTo(first.height + 40, .01));
      await reset.moveBy(const Offset(0, -40));
      await reset.up();
      await t.pumpAndSettle();
      expect(rect(t, 0), first);
      expect(events, isEmpty);
      final exact = sampleTable(height: {'rule': 'exact', 'value': 900});
      await t.pumpWidget(showTable(exact, events.add));
      final g = await drag(
        t,
        rect(t, 0).bottomCenter - const Offset(0, 1),
        const Offset(0, -40),
      );
      expect(rect(t, 0).height, closeTo(20, .01));
      await g.up();
      await t.pumpAndSettle();
      expect(events.single['content'][0]['attrs']['height'], {
        'rule': 'exact',
        'value': 300,
      });
    },
  );

  testWidgets('stale or read-only sources cannot receive the preview', (
    t,
  ) async {
    final events = <Map>[];
    for (final replace in [true, false]) {
      final node = sampleTable();
      await t.pumpWidget(showTable(node, events.add));
      final start = rect(t, 0).centerRight;
      final g = await drag(t, start, const Offset(40, 0));
      await t.pumpWidget(
        showTable(
          replace ? sampleTable(text: 'Changed') : node,
          replace ? events.add : null,
        ),
      );
      await g.up();
      await t.pumpAndSettle();
      expect(events, isEmpty);
      expect(rect(t, 0).centerRight.dx, closeTo(start.dx, .01));
      if (!replace) expect(find.byKey(const Key('table-resize')), findsNothing);
    }
  });

  testWidgets(
    'an imported wide table can shrink back through the scroll boundary',
    (t) async {
      final events = <Map>[];
      final node = sampleTable(layout: 'fixed', widths: [3000, 3600]);
      await t.pumpWidget(showTable(node, events.add));
      await t.dragFrom(rect(t, 0).center, const Offset(-60, 0));
      await t.pumpAndSettle();
      final at = rect(t, 1).centerRight - const Offset(2, 0);
      expect(at.dx, lessThan(400));
      final g = await drag(t, at, const Offset(-80, 0));
      await g.moveBy(const Offset(-20, 0));
      await t.pump();
      await g.up();
      await t.pumpAndSettle();
      expect(events.single['attrs']['columnWidths'], [3000, 2100]);
    },
  );
}
