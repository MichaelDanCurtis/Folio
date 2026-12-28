import 'dart:math' as math;

import 'document_tables.dart';

/// Some Word files use a one-pixel column for a spacer image. Fixed
/// eight-pixel margins would push its entire content outside the cell.
double cellHorizontalInset(double width) => ((width - 1) / 2).clamp(0.0, 8.0);

double cellContentWidth(double width) =>
    math.max(.01, width - 2 * cellHorizontalInset(width));

/// The editor and print preview use the same horizontal geometry, in
/// unzoomed logical pixels. Only left alignment uses the stored Word inset.
({double left, double width}) documentTableBounds(
  Map node,
  List<num> widths,
  double available,
) {
  final attrs = node['attrs'] as Map?;
  final alignment = attrs?['alignment'];
  final indent = alignment == 'right' || alignment == 'center'
      ? 0.0
      : ((attrs?['indentTwips'] as num? ?? 0) / 15).clamp(0.0, 2112.0);
  final width = attrs?['layout'] == 'fixed'
      ? widths.fold<double>(0, (a, b) => a + b) / 15
      : math.max(1.0, available - indent);
  final space = math.max(0.0, available - width);
  final left = switch (alignment) {
    'right' => space,
    'center' => space / 2,
    _ => indent,
  };
  return (left: left, width: width);
}

/// Resolve row heights in logical pixels after measuring each cell's contents,
/// including its padding. Exact rows never grow, including within merged cells.
/// Word's automatic rule ignores a stored height and sizes from the contents.
List<double> documentTableRowHeights(
  List<Map?> rows,
  List<TablePosition> cells,
  List<double> contentHeights,
) {
  assert(cells.length == contentHeights.length);
  final heights = [
    for (final height in rows)
      height != null && ['exact', 'atLeast'].contains(height['rule'])
          ? (height['value'] as num).toDouble() / 15
          : 0.0,
  ];
  bool exact(int row) => rows[row]?['rule'] == 'exact';
  // Resolve ordinary cells before distributing merged-cell overflow. Otherwise
  // later ordinary cells can unnecessarily inflate the merged group's height.
  for (var i = 0; i < cells.length; i++) {
    final cell = cells[i];
    if (cell.rows == 1 &&
        !exact(cell.row) &&
        contentHeights[i] > heights[cell.row]) {
      heights[cell.row] = contentHeights[i];
    }
  }
  for (var i = 0; i < cells.length; i++) {
    final cell = cells[i];
    if (cell.rows == 1) continue;
    final available = heights
        .skip(cell.row)
        .take(cell.rows)
        .fold<double>(0, (a, b) => a + b);
    if (contentHeights[i] <= available) continue;
    final flexible = [
      for (var row = cell.row; row < cell.row + cell.rows; row++)
        if (!exact(row)) row,
    ];
    if (flexible.isEmpty) continue;
    final extra = (contentHeights[i] - available) / flexible.length;
    for (final row in flexible) {
      heights[row] += extra;
    }
  }
  return heights;
}
