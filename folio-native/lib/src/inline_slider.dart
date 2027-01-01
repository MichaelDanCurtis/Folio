import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// A desktop slider for controls that always show their value beside the track.
/// In Flutter 3.44 the Material slider creates an OverlayPortal even without a
/// label. With semantics active a detached portal can retain an entire editor.
/// Keep the thumb and value in the same tree, including the accessibility node.
class InlineSlider extends StatefulWidget {
  const InlineSlider({
    super.key,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    required this.format,
    this.onChangeEnd,
    this.divisions,
    this.label,
    this.compact = false,
  }) : assert(max >= min),
       assert(divisions == null || divisions > 0);

  final double value, min, max;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;
  final String Function(double) format;
  final int? divisions;
  final String? label;
  final bool compact;

  @override
  State<InlineSlider> createState() => _InlineSliderState();
}

class _InlineSliderState extends State<InlineSlider> {
  final _focus = FocusNode(debugLabel: 'Inline slider');
  double? _start, _current;
  @override
  void didUpdateWidget(InlineSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_enabled) _start = _current = null;
  }

  bool get _enabled => widget.onChanged != null && widget.max > widget.min;
  bool get _rtl => Directionality.of(context) == TextDirection.rtl;
  double get _range => widget.max - widget.min;
  double get _value => (_current ?? widget.value).clamp(widget.min, widget.max);
  double get _inset => widget.compact ? 6 : 14;

  double _at(double x, double width) {
    if (width <= 2 * _inset) return _value;
    var t = ((x - _inset) / (width - 2 * _inset)).clamp(0.0, 1.0);
    if (_rtl) t = 1 - t;
    final divisions = widget.divisions;
    if (divisions != null) t = (t * divisions).round() / divisions;
    return (widget.min + t * _range).clamp(widget.min, widget.max);
  }

  void _preview(double value) {
    if (!_enabled) return;
    final previous = _value;
    _start ??= previous;
    setState(() => _current = value);
    if (value != previous) widget.onChanged!(value);
  }

  void _finish(double value) {
    final previous = _value;
    setState(() => _start = _current = null);
    if (!_enabled) return;
    if (value != previous) widget.onChanged!(value);
    widget.onChangeEnd?.call(value);
  }

  double _step(int direction) {
    final step = _range / (widget.divisions ?? 20);
    return (_value + direction * step).clamp(widget.min, widget.max);
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (!_enabled || _start != null || event is KeyUpEvent) {
      return KeyEventResult.ignored;
    }
    final next = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowRight => _step(_rtl ? -1 : 1),
      LogicalKeyboardKey.arrowLeft => _step(_rtl ? 1 : -1),
      LogicalKeyboardKey.arrowUp => _step(1),
      LogicalKeyboardKey.arrowDown => _step(-1),
      LogicalKeyboardKey.pageUp => _step(10),
      LogicalKeyboardKey.pageDown => _step(-10),
      LogicalKeyboardKey.home => widget.min,
      LogicalKeyboardKey.end => widget.max,
      _ => null,
    };
    if (next == null) return KeyEventResult.ignored;
    _finish(next);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final accent = _enabled ? colors.primary : colors.outline;
    final fraction = _range > 0 ? (_value - widget.min) / _range : 0.0;
    final thumb = widget.compact ? 10.0 : 16.0;
    final thickness = widget.compact ? 2.0 : 4.0;
    final increase = _step(1), decrease = _step(-1);
    return Semantics(
      container: true,
      slider: true,
      label: widget.label,
      value: widget.format(_value),
      enabled: _enabled,
      focusable: _enabled,
      focused: _focus.hasFocus,
      onDidGainAccessibilityFocus: _enabled ? _focus.requestFocus : null,
      increasedValue: _enabled ? widget.format(increase) : null,
      decreasedValue: _enabled ? widget.format(decrease) : null,
      onIncrease: _enabled ? () => _finish(increase) : null,
      onDecrease: _enabled ? () => _finish(decrease) : null,
      child: Focus(
        focusNode: _focus,
        includeSemantics: false,
        canRequestFocus: _enabled,
        onFocusChange: (_) => setState(() {}),
        onKeyEvent: _key,
        child: MouseRegion(
          cursor: _enabled
              ? SystemMouseCursors.click
              : SystemMouseCursors.basic,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.constrainWidth(160);
              double at(Offset local) => _at(local.dx, width);
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTapUp: !_enabled
                    ? null
                    : (event) {
                        _focus.requestFocus();
                        _finish(at(event.localPosition));
                      },
                onHorizontalDragStart: !_enabled
                    ? null
                    : (event) {
                        _focus.requestFocus();
                        _preview(at(event.localPosition));
                      },
                onHorizontalDragUpdate: !_enabled
                    ? null
                    : (event) => _preview(at(event.localPosition)),
                onHorizontalDragEnd: !_enabled ? null : (_) => _finish(_value),
                onHorizontalDragCancel: !_enabled
                    ? null
                    : () {
                        if (_start != null) {
                          _finish(_start!.clamp(widget.min, widget.max));
                        }
                      },
                child: SizedBox(
                  width: width,
                  height: widget.compact ? 24 : 40,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Padding(
                        padding: EdgeInsets.symmetric(horizontal: _inset),
                        child: Container(
                          height: thickness,
                          color: colors.outlineVariant,
                          alignment: AlignmentDirectional.centerStart,
                          child: FractionallySizedBox(
                            widthFactor: fraction,
                            heightFactor: 1,
                            child: ColoredBox(color: accent),
                          ),
                        ),
                      ),
                      Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: _inset - thumb / 2,
                        ),
                        child: Align(
                          alignment: AlignmentDirectional(2 * fraction - 1, 0),
                          child: Container(
                            width: thumb,
                            height: thumb,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: accent,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }
}
