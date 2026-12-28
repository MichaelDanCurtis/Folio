import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';
import 'sheet_font.dart' show sheetFontColor;

/// SpreadsheetML pattern names. The two colours are independent of whether
/// the sheet also supplies a table band or a conditional style.
const fillPatterns = <String, String>{
  'darkGray': '75% gray',
  'mediumGray': '50% gray',
  'lightGray': '25% gray',
  'gray125': '12.5% gray',
  'gray0625': '6.25% gray',
  'darkHorizontal': 'Thick horizontal',
  'darkVertical': 'Thick vertical',
  'darkDown': 'Thick downward diagonal',
  'darkUp': 'Thick upward diagonal',
  'darkGrid': 'Thick grid',
  'darkTrellis': 'Thick diagonal grid',
  'lightHorizontal': 'Thin horizontal',
  'lightVertical': 'Thin vertical',
  'lightDown': 'Thin downward diagonal',
  'lightUp': 'Thin upward diagonal',
  'lightGrid': 'Thin grid',
  'lightTrellis': 'Thin diagonal grid',
};

const _selection = Color(0x18107c41);

/// Fills have a flat set of properties and at most one list of colour stops.
bool sameCellFill(Object? a, Object? b) {
  if (a == b) return true;
  if (a is! Map || b is! Map || a.length != b.length) return false;
  for (final key in a.keys) {
    if (key != 'stops' && a[key] != b[key]) return false;
  }
  final x = a['stops'], y = b['stops'];
  if (x == y) return true;
  if (x is! List || y is! List || x.length != y.length) return false;
  for (var i = 0; i < x.length; i++) {
    if (x[i] is! Map || y[i] is! Map || !mapEquals(x[i], y[i])) return false;
  }
  return true;
}

/// Keep the ordinary BoxDecoration for the very common plain-cell path.
BoxDecoration cellFill(
  Object? value, {
  required Color fallback,
  bool selected = false,
  BoxBorder? border,
}) {
  if (value is Map) {
    return _FillDecoration(value, selected, color: fallback, border: border);
  }
  final color = sheetFontColor(value) ?? fallback;
  return BoxDecoration(
    color: selected ? Color.alphaBlend(_selection, color) : color,
    border: border,
  );
}

class _FillDecoration extends BoxDecoration {
  final Map value;
  final bool selected;
  const _FillDecoration(this.value, this.selected, {super.color, super.border});

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) => _FillPainter(this);
  @override
  bool operator ==(Object other) =>
      other is _FillDecoration &&
      super == other &&
      sameCellFill(value, other.value) &&
      selected == other.selected;
  @override
  int get hashCode => Object.hash(super.hashCode, value['type'], selected);
}

class _FillPainter extends BoxPainter {
  final _FillDecoration spec;
  _FillPainter(this.spec);

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    final rect = offset & configuration.size!;
    paintCellFill(
      canvas,
      rect,
      spec.value,
      spec.color!,
      selected: spec.selected,
    );
    spec.border?.paint(
      canvas,
      rect,
      textDirection: configuration.textDirection,
    );
  }
}

/// Also used for the strip behind text overflowing into an empty cell. The
/// cell's full rectangle remains the origin of the effect under a narrow clip.
void paintCellFill(
  Canvas canvas,
  Rect rect,
  Object? fill,
  Color fallback, {
  bool selected = false,
}) {
  if (rect.isEmpty || !rect.isFinite) return;
  if (fill is! Map) {
    final color = sheetFontColor(fill) ?? fallback;
    canvas.drawRect(
      rect,
      Paint()..color = selected ? Color.alphaBlend(_selection, color) : color,
    );
    return;
  }
  canvas.save();
  canvas.clipRect(rect);
  canvas.translate(rect.left, rect.top);
  final bounds = Offset.zero & rect.size;
  final pattern = fill['pattern'];
  if (fill['type'] == 'pattern' &&
      pattern is String &&
      fillPatterns.containsKey(pattern)) {
    final fg = sheetFontColor(fill['foreground']) ?? Colors.black;
    final bg = sheetFontColor(fill['background']) ?? Colors.white;
    final inverted = pattern == 'darkGray';
    canvas.drawRect(bounds, Paint()..color = inverted ? fg : bg);
    _pattern(
      canvas,
      bounds,
      inverted ? 'lightGray' : pattern,
      inverted ? bg : fg,
    );
  } else if (!_gradient(canvas, bounds, fill)) {
    canvas.drawRect(bounds, Paint()..color = fallback);
  }
  if (selected) canvas.drawRect(bounds, Paint()..color = _selection);
  canvas.restore();
}

// Identically sized cells share geometry, never paint or colour state.
final _paths = <(String, Size), Path>{};
void _pattern(Canvas canvas, Rect bounds, String name, Color color) {
  final dots = switch (name) {
    'mediumGray' => (2, 1),
    'lightGray' => (2, 2),
    'gray125' => (4, 2),
    'gray0625' => (4, 4),
    _ => null,
  };
  final key = (name, bounds.size);
  final paint = Paint()..color = color;
  if (dots == null) {
    paint.style = PaintingStyle.stroke;
    paint.strokeWidth = name.startsWith('dark') ? 2 : 1;
  }
  final cached = _paths[key];
  if (cached != null) {
    canvas.drawPath(cached, paint);
    return;
  }
  final clip = canvas.getLocalClipBounds().intersect(bounds);
  if (clip.isEmpty) return;
  final path = Path();
  final small =
      bounds.width * bounds.height <= 16384 && bounds.longestSide <= 1024;
  final area = small ? bounds : clip.inflate(2);
  if (dots != null) {
    final (dx, dy) = dots;
    for (var row = (area.top / dy).floor(); row * dy < area.bottom; row++) {
      final offset = dy < dx && row.isOdd ? dx / 2 : 0.0;
      for (
        var x = (area.left / dx).floor() * dx + offset;
        x < area.right;
        x += dx
      ) {
        path.addRect(Rect.fromLTWH(x, (row * dy).toDouble(), 1, 1));
      }
    }
  } else {
    // A diagonal advances on two axes. Give it enough separation to
    // leave unshaded pixels at the crossings even at 100% zoom.
    final diagonal =
        name.endsWith('Trellis') ||
        name.endsWith('Down') ||
        name.endsWith('Up');
    final pitch = (name.startsWith('dark') ? 5.0 : 7.0) + (diagonal ? 2 : 0);
    final offset = name.startsWith('dark') || diagonal ? 1.0 : .5;
    double start(double n) => (n / pitch).floor() * pitch + offset;
    if (name.endsWith('Horizontal') || name.endsWith('Grid')) {
      for (var y = start(area.top); y < area.bottom; y += pitch) {
        path.moveTo(area.left, y);
        path.lineTo(area.right, y);
      }
    }
    if (name.endsWith('Vertical') || name.endsWith('Grid')) {
      for (var x = start(area.left); x < area.right; x += pitch) {
        path.moveTo(x, area.top);
        path.lineTo(x, area.bottom);
      }
    }
    if (name.endsWith('Down') || name.endsWith('Trellis')) {
      for (
        var k = start(area.left - area.bottom);
        k < area.right - area.top;
        k += pitch
      ) {
        path.moveTo(k + area.top, area.top);
        path.lineTo(k + area.bottom, area.bottom);
      }
    }
    if (name.endsWith('Up') || name.endsWith('Trellis')) {
      for (
        var k = start(area.left + area.top);
        k < area.right + area.bottom;
        k += pitch
      ) {
        path.moveTo(k - area.top, area.top);
        path.lineTo(k - area.bottom, area.bottom);
      }
    }
  }
  if (small) {
    if (_paths.length >= 48) _paths.remove(_paths.keys.first);
    _paths[key] = path;
  }
  canvas.drawPath(path, paint);
}

bool _gradient(Canvas canvas, Rect rect, Map fill) {
  final stops = fill['stops'];
  if (stops is! List || stops.length < 2 || stops.length > 32) return false;
  final colors = <Color>[];
  final positions = <double>[];
  for (final stop in stops) {
    if (stop is! Map) return false;
    final color = sheetFontColor(stop['color']);
    final n = stop['position'];
    if (color == null ||
        n is! num ||
        !n.isFinite ||
        n < 0 ||
        n > 1 ||
        positions.isNotEmpty && n < positions.last) {
      return false;
    }
    colors.add(color);
    positions.add(n.toDouble());
  }
  if (fill['type'] == 'linear') {
    final degree = fill['degree'];
    if (degree is! num || !degree.isFinite) return false;
    final angle = (degree % 360) * math.pi / 180;
    final axis = Offset(math.cos(angle), math.sin(angle));
    final reach =
        axis * ((axis.dx.abs() * rect.width + axis.dy.abs() * rect.height) / 2);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.linear(
          rect.center - reach,
          rect.center + reach,
          colors,
          positions,
        ),
    );
    return true;
  }
  if (fill['type'] != 'path') return false;
  double edge(String key) {
    final n = fill[key];
    return n is num && n.isFinite ? n.clamp(0, 1).toDouble() : 0;
  }

  final inner = Rect.fromLTRB(
    edge('left') * rect.width,
    edge('top') * rect.height,
    edge('right') * rect.width,
    edge('bottom') * rect.height,
  );
  if (inner.left > inner.right || inner.top > inner.bottom) return false;
  // The first stop is the inner rectangle. Each side shades out through a
  // trapezoid to the cell edge. Zero-width sides are legal at a corner.
  canvas.drawRect(rect, Paint()..color = colors.first);
  void shade(Offset a, Offset b, Offset c, Offset d, Offset from, Offset to) {
    if (from == to) return;
    canvas.drawPath(
      Path()..addPolygon([a, b, c, d], true),
      Paint()
        ..isAntiAlias = false
        ..shader = ui.Gradient.linear(from, to, colors, positions),
    );
  }

  final l = inner.left, t = inner.top, r = inner.right, b = inner.bottom;
  shade(
    rect.topLeft,
    rect.topRight,
    inner.topRight,
    inner.topLeft,
    Offset(0, t),
    Offset.zero,
  );
  shade(
    rect.bottomLeft,
    rect.bottomRight,
    inner.bottomRight,
    inner.bottomLeft,
    Offset(0, b),
    rect.bottomLeft,
  );
  shade(
    rect.topLeft,
    rect.bottomLeft,
    inner.bottomLeft,
    inner.topLeft,
    Offset(l, 0),
    Offset.zero,
  );
  shade(
    rect.topRight,
    rect.bottomRight,
    inner.bottomRight,
    inner.topRight,
    Offset(r, 0),
    rect.topRight,
  );
  return true;
}
