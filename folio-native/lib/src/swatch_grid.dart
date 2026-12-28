import 'package:flutter/material.dart';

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
            excludeFromSemantics: true,
            child: Semantics(
              button: true,
              label: name,
              selected: widget.selected == hex,
              child: InkWell(
                key: Key('${widget.valuePrefix}$hex'),
                onTap: () =>
                    Navigator.pop(context, '${widget.valuePrefix}$hex'),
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
          ),
      ],
    ),
  );
}
