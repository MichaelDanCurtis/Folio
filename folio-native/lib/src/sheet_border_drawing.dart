// Home > Borders. A drag previews one rectangle in physical sheet coordinates.
// No edit is submitted until release, even when several cells are crossed.
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'sheet_borders.dart';
import 'table_controls.dart' show TableArea;

enum BorderTool {
  draw(
    'Draw Border',
    Icons.edit_outlined,
    'Click an edge or drag a line or box.',
  ),
  grid(
    'Draw Border Grid',
    Icons.border_all,
    'Drag across the cells to outline.',
  ),
  erase(
    'Erase Border',
    Icons.auto_fix_normal_outlined,
    'Click an edge or drag to erase.',
  );

  final String label, hint;
  final IconData icon;
  const BorderTool(this.label, this.icon, this.hint);

  String get selectionPreset => switch (this) {
    draw => 'outside',
    grid => 'all',
    erase => 'none',
  };
}

class BorderStroke {
  final BorderTool tool;
  final int row, col, endRow, endCol;
  final String edge;

  const BorderStroke._(
    this.tool,
    this.row,
    this.col,
    this.edge,
    this.endRow,
    this.endCol,
  );

  factory BorderStroke.start(
    BorderTool tool,
    int r,
    int c,
    Offset local,
    Size size,
  ) {
    final distances = [
      ('bottom', size.height - local.dy),
      ('top', local.dy),
      ('left', local.dx),
      ('right', size.width - local.dx),
    ];
    final edge = distances.reduce((a, b) => a.$2 <= b.$2 ? a : b).$1;
    return BorderStroke._(tool, r, c, edge, r, c);
  }

  BorderStroke to(int r, int c) => BorderStroke._(tool, row, col, edge, r, c);
  TableArea get area => TableArea(
    math.min(row, endRow),
    math.min(col, endCol),
    math.max(row, endRow),
    math.max(col, endCol),
  );

  String get preset {
    if (tool == BorderTool.grid) return 'all';
    final horizontal = edge == 'top' || edge == 'bottom';
    if (horizontal ? row == endRow : col == endCol) return edge;
    return tool == BorderTool.erase ? 'none' : 'outside';
  }

  BoxDecoration? preview(int r, int c, String line, String color) {
    final a = area;
    if (!a.contains(r, c)) return null;
    final selected = preset;
    final erase = tool == BorderTool.erase;
    final all = selected == 'all' || selected == 'none';
    final stroke = erase
        ? const {'style': 'mediumDashed', 'color': '#C43228'}
        : {'style': line, 'color': color};
    bool show(String side, bool outer) =>
        all || outer && (selected == 'outside' || side == selected);
    final border = {
      if (r == a.top && show('top', true)) 'top': stroke,
      if (show('bottom', r == a.bottom)) 'bottom': stroke,
      if (c == a.left && show('left', true)) 'left': stroke,
      if (show('right', c == a.right)) 'right': stroke,
    };
    return BoxDecoration(
      color: erase ? const Color(0x17c43228) : const Color(0x12107c41),
      border: cellBorder({'border': border}, BorderSide.none),
    );
  }
}

List<PopupMenuEntry<String>> borderMenu(
  String currentLine,
  String color,
  BorderTool? tool,
) => [
  for (final (preset, label) in borderPresets)
    PopupMenuItem(
      key: Key('border-$preset'),
      height: 32,
      value: preset,
      child: Text(label),
    ),
  const PopupMenuDivider(),
  for (final mode in BorderTool.values)
    PopupMenuItem(
      key: Key('border-tool-${mode.name}'),
      height: 34,
      value: 'tool:${mode.name}',
      child: Row(
        children: [
          Icon(mode.icon, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(mode.label, style: const TextStyle(fontSize: 13)),
          ),
          if (mode == tool) const Icon(Icons.check, size: 16),
        ],
      ),
    ),
  const PopupMenuDivider(),
  const PopupMenuItem(
    key: Key('border-more-color'),
    height: 32,
    value: 'custom',
    child: Text('More Line Colors…'),
  ),
  SwatchGrid(valuePrefix: 'color:', colors: standardColors, selected: color),
  const PopupMenuDivider(),
  for (final (line, label) in borderLineStyles)
    PopupMenuItem(
      key: Key('border-line-$line'),
      height: 32,
      value: 'line:$line',
      child: Semantics(
        selected: currentLine == line,
        child: Row(
          children: [
            SizedBox(
              width: 18,
              child: currentLine == line
                  ? const Icon(Icons.check, size: 16)
                  : null,
            ),
            const SizedBox(width: 4),
            BorderSample(line, color),
            const SizedBox(width: 10),
            Expanded(child: Text(label, style: const TextStyle(fontSize: 13))),
          ],
        ),
      ),
    ),
];

/// Keep instructions and an explicit exit in view while drawing. The range
/// comes from the current pointer stroke, independent of the active cell.
class BorderToolBar extends StatelessWidget {
  const BorderToolBar({
    super.key,
    required this.tool,
    required this.line,
    required this.color,
    required this.range,
    required this.onDone,
  });
  final BorderTool tool;
  final String line, color;
  final String? range;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) => Material(
    color: const Color(0xffe9f5ed),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          Icon(tool.icon, size: 17, color: const Color(0xff126944)),
          const SizedBox(width: 8),
          if (tool != BorderTool.erase) ...[
            BorderSample(line, color),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Semantics(
              liveRegion: true,
              child: Text(
                '${tool.label}   ${range ?? '${tool.hint} Enter applies to the selection.'}',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13),
              ),
            ),
          ),
          TextButton(
            key: const Key('border-done'),
            onPressed: onDone,
            child: const Text('Done (Esc)'),
          ),
        ],
      ),
    ),
  );
}

/// Preserve the cell's own edges by painting focus just inside the widest line.
class ActiveBorderOutline extends Decoration {
  const ActiveBorderOutline();

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) => _FocusPainter();
}

class _FocusPainter extends BoxPainter {
  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    final rect = (offset & configuration.size!).deflate(4);
    if (rect.isEmpty) return;
    canvas.drawRect(
      rect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..color = const Color(0xff107c41),
    );
  }
}
