// Cell borders and fill colour (X04.07, X04.08): the grid's painting of a
// cell's `border` style, and the Borders and Fill Color menus.
import 'package:flutter/material.dart';

/// Excel's border presets, in the order of its Borders menu.
const borderPresets = <(String, String)>[
  ('bottom', 'Bottom Border'),
  ('top', 'Top Border'),
  ('left', 'Left Border'),
  ('right', 'Right Border'),
  ('none', 'No Border'),
  ('all', 'All Borders'),
  ('outside', 'Outside Borders'),
  ('thickBox', 'Thick Box Border'),
];

/// Line styles Folio draws, with their menu labels.
const borderLineStyles = <(String, String)>[
  ('thin', 'Thin'),
  ('medium', 'Medium'),
  ('thick', 'Thick'),
  ('dashed', 'Dashed'),
  ('dotted', 'Dotted'),
  ('double', 'Double'),
  ('hair', 'Hairline'),
  ('mediumDashed', 'Medium dashed'),
  ('dashDot', 'Dash dot'),
  ('mediumDashDot', 'Medium dash dot'),
  ('dashDotDot', 'Dash dot dot'),
  ('mediumDashDotDot', 'Medium dash dot dot'),
  ('slantDashDot', 'Slanted dash dot'),
];

/// The palette shared by Fill Color and the border colour: Excel's standard
/// colours.
const standardColors = <(String, String)>[
  ('#C00000', 'Dark Red'),
  ('#FF0000', 'Red'),
  ('#FFC000', 'Orange'),
  ('#FFFF00', 'Yellow'),
  ('#92D050', 'Light Green'),
  ('#00B050', 'Green'),
  ('#00B0F0', 'Light Blue'),
  ('#0070C0', 'Blue'),
  ('#002060', 'Dark Blue'),
  ('#7030A0', 'Purple'),
  ('#000000', 'Black'),
  ('#FFFFFF', 'White'),
];

Color? _hex(Object? value) {
  if (value is! String || !RegExp(r'^#[0-9A-Fa-f]{6}$').hasMatch(value)) {
    return null;
  }
  return Color(0xff000000 | int.parse(value.substring(1), radix: 16));
}

/// Width on screen for an Excel line style, at 100% zoom.
double borderWidth(String? style) => switch (style) {
  'hair' => 0.5,
  'medium' ||
  'mediumDashed' ||
  'mediumDashDot' ||
  'mediumDashDotDot' ||
  'slantDashDot' => 2,
  'thick' || 'double' => 3,
  null || 'none' => 0,
  _ => 1,
};

BorderSide borderSide(Object? side) {
  if (side is! Map) return BorderSide.none;
  final width = borderWidth(side['style'] as String?);
  if (width == 0) return BorderSide.none;
  return BorderSide(
    color: _hex(side['color']) ?? const Color(0xff000000),
    width: width,
  );
}

/// The border a cell's `border` style paints, or null when it has none.
/// Sides without a line fall back to [gridline] so the grid stays visible.
Border? cellBorder(Map? style, BorderSide gridline, {Map? above, Map? before}) {
  final source = style?['border'];
  if (source is! Map) return null;
  // All Borders deliberately stores both representations of interior edges
  // in XLSX. Paint an identical shared line once, on its upper/left cell.
  bool shared(Object? a, Object? b) =>
      a is Map &&
      b is Map &&
      a['style'] == b['style'] &&
      borderSide(a) == borderSide(b);
  final skipTop = shared(source['top'], above?['bottom']);
  final skipLeft = shared(source['left'], before?['right']);
  final border = skipTop || skipLeft
      ? {...source, if (skipTop) 'top': null, if (skipLeft) 'left': null}
      : source;
  final top = borderSide(border['top']),
      left = borderSide(border['left']),
      bottom = borderSide(border['bottom']),
      right = borderSide(border['right']);
  if ([top, left, bottom, right].every((s) => s == BorderSide.none)) {
    return null;
  }
  final b = bottom == BorderSide.none ? gridline : bottom;
  final r = right == BorderSide.none ? gridline : right;
  String? pattern(String key) {
    final entry = border[key];
    final name = entry is Map ? entry['style'] : null;
    return switch (name) {
      null || 'none' || 'hair' || 'thin' || 'medium' || 'thick' => null,
      _ => name as String?,
    };
  }

  final styles = (
    pattern('top'),
    pattern('right'),
    pattern('bottom'),
    pattern('left'),
  );
  if (styles == (null, null, null, null)) {
    return Border(top: top, left: left, bottom: b, right: r);
  }
  return _PatternBorder(
    top: top,
    left: left,
    bottom: b,
    right: r,
    styles: styles,
  );
}

/// A popup-menu entry showing colours as a grid of swatches, like Excel's
/// palette. Choosing one returns `valuePrefix` + the colour.
class SwatchGrid extends PopupMenuEntry<String> {
  final List<(String, String)> colors;
  final String valuePrefix;
  final String? selected;
  const SwatchGrid({
    super.key,
    required this.colors,
    this.valuePrefix = '',
    this.selected,
  });

  @override
  double get height => 36.0 * ((colors.length + 5) ~/ 6) + 8;

  @override
  bool represents(String? value) => false;

  @override
  State<SwatchGrid> createState() => _SwatchGridState();
}

class _SwatchGridState extends State<SwatchGrid> {
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
    child: Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final (hex, name) in widget.colors)
          Tooltip(
            message: name,
            child: InkWell(
              key: Key('${widget.valuePrefix}$hex'),
              onTap: () => Navigator.pop(context, '${widget.valuePrefix}$hex'),
              child: Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: Color(
                    0xff000000 | int.parse(hex.substring(1), radix: 16),
                  ),
                  border: Border.all(
                    color: widget.selected == hex
                        ? const Color(0xff107c41)
                        : const Color(0xffc7ccd0),
                    width: widget.selected == hex ? 2.5 : 1,
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

/// Use the same stroke for the actual sheet and the ribbon samples. Coordinates
/// are sheet logical pixels, so zoom scales gaps along with the strokes.
void _paintLine(
  Canvas canvas,
  Offset start,
  double length,
  BorderSide side,
  String? style, {
  bool vertical = false,
}) {
  if (side.style == BorderStyle.none || length <= 0) return;
  final width = side.width;
  final paint = Paint()..color = side.color;
  Offset at(double x, double y) =>
      start + (vertical ? Offset(y, x) : Offset(x, y));
  void band(double from, double to, double y, double height) {
    if (to <= from) return;
    canvas.drawRect(Rect.fromPoints(at(from, y), at(to, y + height)), paint);
  }

  if (style == 'double') {
    band(0, length, 0, width / 3);
    band(0, length, 2 * width / 3, width / 3);
    return;
  }
  final pattern = switch (style) {
    'dotted' => const [1.0, 2.0],
    'dashed' => const [5.0, 3.0],
    'mediumDashed' => const [7.0, 3.0],
    'dashDot' => const [5.0, 2.0, 1.0, 2.0],
    'mediumDashDot' || 'slantDashDot' => const [7.0, 3.0, 2.0, 3.0],
    'dashDotDot' => const [5.0, 2.0, 1.0, 2.0, 1.0, 2.0],
    'mediumDashDotDot' => const [7.0, 3.0, 2.0, 3.0, 2.0, 3.0],
    _ => null,
  };
  if (pattern == null) {
    band(0, length, 0, width);
    return;
  }
  for (double x = 0; x < length;) {
    for (int i = 0; i < pattern.length && x < length; i += 2) {
      final end = (x + pattern[i]).clamp(0.0, length);
      if (style == 'slantDashDot') {
        final shift = width.clamp(0.0, end - x) * .6;
        canvas.drawPath(
          Path()..addPolygon([
            at(x + shift, 0),
            at(end, 0),
            at(end - shift, width),
            at(x, width),
          ], true),
          paint,
        );
      } else {
        band(x, end, 0, width);
      }
      x = end + pattern[i + 1];
    }
  }
}

class _PatternBorder extends Border {
  final (String?, String?, String?, String?) styles;
  const _PatternBorder({
    required super.top,
    required super.right,
    required super.bottom,
    required super.left,
    required this.styles,
  });

  @override
  void paint(
    Canvas canvas,
    Rect rect, {
    TextDirection? textDirection,
    BoxShape shape = BoxShape.rectangle,
    BorderRadius? borderRadius,
  }) {
    if (rect.isEmpty) return;
    canvas.save();
    canvas.clipRect(rect);
    _paintLine(canvas, rect.topLeft, rect.width, top, styles.$1);
    _paintLine(
      canvas,
      rect.topRight - Offset(right.width, 0),
      rect.height,
      right,
      styles.$2,
      vertical: true,
    );
    _paintLine(
      canvas,
      rect.bottomLeft - Offset(0, bottom.width),
      rect.width,
      bottom,
      styles.$3,
    );
    _paintLine(
      canvas,
      rect.topLeft,
      rect.height,
      left,
      styles.$4,
      vertical: true,
    );
    canvas.restore();
  }

  @override
  bool operator ==(Object other) =>
      other is _PatternBorder && super == other && styles == other.styles;
  @override
  int get hashCode => Object.hash(super.hashCode, styles);
}

class BorderSample extends StatelessWidget {
  final String line, color;
  const BorderSample(this.line, this.color, {super.key});
  @override
  Widget build(BuildContext context) => SizedBox(
    width: 48,
    height: 10,
    child: CustomPaint(painter: _BorderSamplePainter(line, color)),
  );
}

class _BorderSamplePainter extends CustomPainter {
  final String line, color;
  const _BorderSamplePainter(this.line, this.color);
  @override
  void paint(Canvas canvas, Size size) {
    final side = borderSide({'style': line, 'color': color});
    if (side.color.computeLuminance() > .78) {
      canvas.drawRect(
        Offset.zero & size,
        Paint()..color = const Color(0xff737d83),
      );
    }
    _paintLine(
      canvas,
      Offset(0, ((size.height - side.width) / 2).floorToDouble()),
      size.width,
      side,
      line,
    );
  }

  @override
  bool shouldRepaint(_BorderSamplePainter old) =>
      line != old.line || color != old.color;
}
