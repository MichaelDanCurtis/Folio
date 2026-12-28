// Document table drag-resize (W07.06). Positions are unzoomed logical pixels.
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'document_table_geometry.dart';

/// For vertical borders, -1 means the start of column zero and the other
/// indices refer to the right edge of the corresponding column.
typedef TableBorderHit = ({bool column, int index});

class TableGridGeometry {
  List<double> xs = const [], ys = const [];
  double left = 0;
  double Function(int)? naturalHeight;
  List<({int row, int col, int rows, int cols})> cells = const [];
}

const minColumnTwips = 360, minRowTwips = 60, maxDimensionTwips = 31680;

TableBorderHit? tableBorderAt(
  TableGridGeometry g,
  Offset p, {
  double slop = 4,
}) {
  if (g.xs.length < 2 || g.ys.length < 2) return null;
  final x = p.dx - g.left, y = p.dy;
  if (y < -slop || y > g.ys.last + slop || x < -slop || x > g.xs.last + slop) {
    return null;
  }
  // At a corner the vertical border wins. Prefer the closest real border
  // when an imported column is narrower than twice the hit tolerance.
  for (final vertical in [true, false]) {
    final edges = vertical ? g.xs : g.ys;
    final across = vertical ? x : y, along = vertical ? y : p.dx;
    TableBorderHit? best;
    var distance = double.infinity;
    for (var i = vertical ? 0 : 1; i < edges.length; i++) {
      final gap = (across - edges[i]).abs();
      if (gap > slop || gap >= distance) continue;
      final border = (column: vertical, index: i - 1);
      if (tableBorderSegments(
        g,
        border,
      ).any((line) => along >= line.start && along <= line.end)) {
        best = border;
        distance = gap;
      }
    }
    if (best != null) return best;
  }
  return null;
}

/// Hit testing and painting share the same visible segments. An interior
/// guide must stop at the edge of a cell merged across its path.
Iterable<({double start, double end})> tableBorderSegments(
  TableGridGeometry g,
  TableBorderHit border,
) sync* {
  final edge = border.index + 1;
  if (border.column && (edge == 0 || edge == g.xs.length - 1)) {
    yield (start: 0.0, end: g.ys.last);
    return;
  }
  if (!border.column && edge == g.ys.length - 1) {
    yield (start: g.left, end: g.left + g.xs.last);
    return;
  }
  for (final cell in g.cells) {
    if (border.column && cell.col == edge) {
      yield (start: g.ys[cell.row], end: g.ys[cell.row + cell.rows]);
    } else if (!border.column && cell.row + cell.rows == edge) {
      yield (
        start: g.left + g.xs[cell.col],
        end: g.left + g.xs[cell.col + cell.cols],
      );
    }
  }
}

Map<String, dynamic> _withAttrs(Map node, Map<String, dynamic> changes) => {
  ...Map<String, dynamic>.from(node),
  'attrs': {...?node['attrs'] as Map?, ...changes},
};

/// Move a shared border, conserving the total and untouched columns. Word
/// can import columns narrower than the usual drag minimum. A drag may
/// enlarge one of these but never makes a narrow neighbour even smaller.
Map<String, dynamic> resizeTableColumns(
  Map node,
  List<num> widths,
  int column,
  double dx,
  double width,
) {
  if (column < 0 || column + 1 >= widths.length || width <= 0) {
    return Map<String, dynamic>.from(node);
  }
  final total = widths.fold<double>(0, (a, b) => a + b);
  final a = widths[column], b = widths[column + 1];
  final delta = (dx * total / width).round().clamp(
    math.max(-math.max(0, a - minColumnTwips), b - maxDimensionTwips).ceil(),
    math.min(math.max(0, b - minColumnTwips), maxDimensionTwips - a).floor(),
  );
  if (delta == 0) return Map<String, dynamic>.from(node);
  return _withAttrs(node, {
    'columnWidths': List<num>.of(widths)
      ..[column] = a + delta
      ..[column + 1] = b - delta,
  });
}

/// An outer edge pins the visible grid to fixed widths. Convert cumulative
/// edges so rounding cannot progressively move distant columns. Keep the
/// opposite border still even on a right- or center-aligned table.
Map<String, dynamic> resizeTableEdge(
  Map node,
  List<num> widths, {
  required bool left,
  required double dx,
  required double available,
}) {
  final original = Map<String, dynamic>.from(node);
  if (widths.isEmpty || available <= 0 || !dx.isFinite || dx == 0) {
    return original;
  }
  final bounds = documentTableBounds(node, widths, available);
  final sum = widths.fold<double>(0, (a, b) => a + b);
  final fixed = node['attrs']?['layout'] == 'fixed';
  final twips = <int>[];
  var x = 0.0, previous = 0;
  for (final width in widths) {
    x += fixed ? width : width * bounds.width * 15 / sum;
    final edge = x.round();
    final w = edge - previous;
    if (w < 1 || w > maxDimensionTwips) return original;
    twips.add(w);
    previous = edge;
  }
  var indent = (bounds.left * 15).round();
  if (indent > maxDimensionTwips) return original;
  final end = left ? 0 : twips.length - 1;
  final old = twips[end];
  final minimum = math.min(old, minColumnTwips);
  final int delta;
  if (left) {
    delta = (dx * 15).round().clamp(
      math.max(-indent, old - maxDimensionTwips),
      math.min(old - minimum, maxDimensionTwips - indent),
    );
    indent += delta;
    twips[end] -= delta;
  } else {
    // Fit the current text area. Oversize imported tables may shrink without
    // losing the part that was already outside the viewport on pointer down.
    final room = math.max(0, (available * 15).round() - previous - indent);
    delta = (dx * 15).round().clamp(
      minimum - old,
      math.min(room, maxDimensionTwips - old),
    );
    twips[end] += delta;
  }
  if (delta == 0) return original;
  // Keep the existing alignment when it anchors the untouched edge.
  final preserveRight =
      left &&
      node['attrs']?['alignment'] == 'right' &&
      bounds.width <= available;
  return _withAttrs(node, {
    'layout': 'fixed',
    'columnWidths': twips,
    if (!preserveRight) ...{'alignment': 'left', 'indentTwips': indent},
  });
}

Map<String, dynamic> resizeTableRow(Map node, int row, double height) {
  final rows = List.of(node['content'] as List);
  final r = rows[row] as Map;
  final old = r['attrs']?['height'] as Map?;
  rows[row] = _withAttrs(r, {
    'height': {
      'rule': old?['rule'] == 'exact' ? 'exact' : 'atLeast',
      'value': (height * 15).round().clamp(minRowTwips, maxDimensionTwips),
    },
  });
  return {...Map<String, dynamic>.from(node), 'content': rows};
}

typedef TableGridBuilder =
    Widget Function(
      TableGridGeometry? geometry,
      List<num> widths,
      List<Map?> heights,
    );

/// Only the table's layout changes on a pointer move. Cell widgets are
/// supplied by the parent once and reused. No document change is published
/// until a primary pointer is released over a valid, unchanged source.
class DocumentTableSurface extends StatefulWidget {
  final Map node;
  final List<num> widths;
  final double available;
  final ValueChanged<Map<String, dynamic>>? onResize;
  final TableGridBuilder builder;
  const DocumentTableSurface({
    super.key,
    required this.node,
    required this.widths,
    required this.available,
    required this.builder,
    this.onResize,
  });

  @override
  State<DocumentTableSurface> createState() => _TableSurfaceState();
}

class _TableSurfaceState extends State<DocumentTableSurface>
    with WidgetsBindingObserver {
  final geometry = TableGridGeometry();
  TableBorderHit? hover, drag;
  Offset down = Offset.zero;
  double rowStart = 0, rowMinimum = 0, widthStart = 0;
  bool scrollable = false;
  int? pointer;
  Map<String, dynamic>? preview;
  String? source;

  void start(PointerDownEvent event) {
    if (pointer != null ||
        widget.onResize == null ||
        event.buttons != kPrimaryMouseButton) {
      return;
    }
    final b = tableBorderAt(geometry, event.localPosition);
    if (b == null) return;
    source = jsonEncode(widget.node);
    down = event.localPosition;
    widthStart = geometry.xs.last;
    if (!b.column) {
      rowStart = geometry.ys[b.index + 1] - geometry.ys[b.index];
      final rule = widget.node['content'][b.index]['attrs']?['height']?['rule'];
      rowMinimum = rule == 'exact'
          ? minRowTwips / 15
          : geometry.naturalHeight?.call(b.index) ?? 0;
    }
    pointer = event.pointer;
    FocusManager.instance.addEarlyKeyEventHandler(keyEvent);
    WidgetsBinding.instance.addObserver(this);
    setState(() => drag = b);
  }

  void update(PointerMoveEvent event) {
    final b = drag;
    if (event.pointer != pointer || b == null) return;
    final delta = event.localPosition - down;
    final motion = b.column ? delta.dx : delta.dy;
    final columns = widget.widths;
    final height = math.max(rowMinimum, rowStart + motion);
    final next =
        motion.abs() < 1.5 ||
            (!b.column && ((height - rowStart) * 15).round() == 0)
        ? null
        : !b.column
        ? resizeTableRow(widget.node, b.index, height)
        : b.index < 0 || b.index == columns.length - 1
        ? resizeTableEdge(
            widget.node,
            columns,
            left: b.index < 0,
            dx: motion,
            available: widget.available,
          )
        : resizeTableColumns(widget.node, columns, b.index, motion, widthStart);
    setState(() => preview = next);
  }

  void clear() {
    if (pointer == null) return;
    FocusManager.instance.removeEarlyKeyEventHandler(keyEvent);
    WidgetsBinding.instance.removeObserver(this);
    pointer = null;
    drag = null;
    source = null;
    preview = null;
    hover = null;
  }

  void end({bool commit = false}) {
    if (pointer == null) return;
    final result = preview;
    final unchanged = source == jsonEncode(widget.node);
    setState(clear);
    if (commit &&
        unchanged &&
        result != null &&
        jsonEncode(widget.node) != jsonEncode(result)) {
      widget.onResize?.call(result);
    }
  }

  KeyEventResult keyEvent(KeyEvent event) {
    if (event is KeyDownEvent && pointer != null) {
      end();
      if (event.logicalKey == LogicalKeyboardKey.escape) {
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && mounted) end();
  }

  @override
  void didUpdateWidget(DocumentTableSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (pointer != null &&
        (widget.onResize == null ||
            oldWidget.available != widget.available ||
            source != jsonEncode(widget.node))) {
      clear();
    }
  }

  @override
  void dispose() {
    clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final view = preview ?? widget.node;
    final widths = preview == null
        ? widget.widths
        : List<num>.from(view['attrs']?['columnWidths'] ?? widget.widths);
    final heights = <Map?>[
      for (final row in view['content'] as List)
        row['attrs']?['height'] as Map?,
    ];
    final bounds = documentTableBounds(view, widths, widget.available);
    final contentWidth = math.max(widget.available, bounds.left + bounds.width);
    final enabled = widget.onResize != null;
    geometry.left = bounds.left;
    final active = drag ?? hover;
    final grid = SizedBox(
      width: contentWidth,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Padding(
            padding: EdgeInsets.only(left: bounds.left),
            child: SizedBox(
              width: bounds.width,
              child: widget.builder(enabled ? geometry : null, widths, heights),
            ),
          ),
          if (enabled)
            Positioned.fill(
              child: MouseRegion(
                key: const Key('table-resize'),
                opaque: false,
                hitTestBehavior: HitTestBehavior.deferToChild,
                cursor: active == null
                    ? MouseCursor.defer
                    : active.column
                    ? SystemMouseCursors.resizeColumn
                    : SystemMouseCursors.resizeRow,
                onHover: (e) {
                  final b = tableBorderAt(geometry, e.localPosition);
                  if (b != hover) setState(() => hover = b);
                },
                onExit: (_) {
                  if (hover != null) setState(() => hover = null);
                },
                child: Listener(
                  behavior: HitTestBehavior.deferToChild,
                  onPointerDown: start,
                  onPointerMove: update,
                  onPointerUp: (e) {
                    if (e.pointer == pointer) end(commit: true);
                  },
                  onPointerCancel: (e) {
                    if (e.pointer == pointer) end();
                  },
                  onPointerSignal: (_) => end(),
                  child: RawGestureDetector(
                    behavior: HitTestBehavior.deferToChild,
                    gestures: {
                      EagerGestureRecognizer:
                          GestureRecognizerFactoryWithHandlers<
                            EagerGestureRecognizer
                          >(
                            () => EagerGestureRecognizer(
                              allowedButtonsFilter: (buttons) =>
                                  buttons == kPrimaryMouseButton,
                            ),
                            (_) {},
                          ),
                    },
                    child: _BorderHits(
                      geometry: geometry,
                      guide: preview == null ? null : drag,
                      anchor: down,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    // Keep the pointer's render target mounted if a wide imported table
    // shrinks to fit while the mouse button is still down.
    if (pointer == null) scrollable = contentWidth > widget.available + .04;
    if (scrollable) {
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: grid,
      );
    }
    return grid;
  }
}

/// Hit only near an actual border. Read the geometry at paint time so the
/// guide and size follow the constrained layout, even in a merged row.
class _BorderHits extends LeafRenderObjectWidget {
  final TableGridGeometry geometry;
  final TableBorderHit? guide;
  final Offset anchor;
  const _BorderHits({required this.geometry, this.guide, required this.anchor});
  @override
  _RenderBorderHits createRenderObject(BuildContext context) =>
      _RenderBorderHits(geometry, guide, anchor);
  @override
  void updateRenderObject(BuildContext context, _RenderBorderHits r) {
    r
      ..geometry = geometry
      ..anchor = anchor
      ..guide = guide
      ..markNeedsPaint();
  }
}

class _RenderBorderHits extends RenderBox {
  _RenderBorderHits(this.geometry, this.guide, this.anchor);
  Offset anchor;
  TableGridGeometry geometry;
  TableBorderHit? guide;
  @override
  bool get sizedByParent => true;
  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;
  @override
  bool hitTestSelf(Offset position) =>
      tableBorderAt(geometry, position) != null;
  @override
  void paint(PaintingContext context, Offset offset) {
    final b = guide;
    if (b == null) return;
    final edges = b.column ? geometry.xs : geometry.ys;
    final i = math.max(0, b.index);
    if (i + 1 >= edges.length) return;
    final start = geometry.left, right = geometry.xs.last + start;
    final at = (b.column ? start : 0) + edges[b.index + 1];
    final ink = Paint()
      ..color = const Color(0xff185abd)
      ..strokeWidth = 2;
    final canvas = context.canvas;
    for (final line in tableBorderSegments(geometry, b)) {
      canvas.drawLine(
        offset + (b.column ? Offset(at, line.start) : Offset(line.start, at)),
        offset + (b.column ? Offset(at, line.end) : Offset(line.end, at)),
        ink,
      );
    }
    // Show the physical width or height in points at the moving edge.
    final points = ((edges[i + 1] - edges[i]) * 0.75).toStringAsFixed(1);
    final label = TextPainter(
      text: TextSpan(
        text: '${b.column ? "Column" : "Row"} ${i + 1}  ·  $points pt',
        style: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: Colors.white,
        ),
      ),
      maxLines: 1,
      textDirection: TextDirection.ltr,
    )..layout();
    final w = label.width + 18, h = label.height + 10;
    // Keep the label clear of the dragged edge and near the pointer even
    // when the first row is scrolled out of view. Favor the end of a row,
    // where a merged heading typically has room to spare.
    final near = b.column ? at : anchor.dx;
    final far = math.min(right - w - 6, near + 160);
    final x = (far > near + 8 ? far : near - w - 8).clamp(
      0.0,
      math.max(0.0, size.width - w),
    );
    final y = (b.column ? anchor.dy - h - 18 : at - h - 5).clamp(
      3.0,
      math.max(3.0, size.height - h - 3),
    );
    if (w <= size.width && h <= size.height) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          (offset + Offset(x.toDouble(), y.toDouble())) & Size(w, h),
          const Radius.circular(5),
        ),
        ink,
      );
      label.paint(canvas, offset + Offset(x + 9, y + 5));
    }
    label.dispose();
  }
}
