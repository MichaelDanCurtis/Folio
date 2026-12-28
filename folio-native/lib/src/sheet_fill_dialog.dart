import 'command_buttons.dart';
import 'package:flutter/material.dart';
import 'draft_text_field.dart';
import 'sheet_borders.dart';
import 'sheet_fills.dart';
import 'sheet_font.dart' show sheetFontColor;

final _colors = <(String, String)>[
  ('#FFFFFF', 'White'),
  ('#F2F2F2', 'Silver'),
  ('#BFBFBF', 'Gray'),
  ('#808080', 'Dark gray'),
  ('#404040', 'Charcoal'),
  ('#000000', 'Black'),
  ('#FCE4D6', 'Peach'),
  ('#FFF2CC', 'Cream'),
  ('#E2F0D9', 'Pale green'),
  ('#DDEBF7', 'Pale blue'),
  ('#E4DFEC', 'Lavender'),
  ('#F4CCCC', 'Rose'),
  ...standardColors.take(10),
];

String? _normal(String text) {
  final code = text.trim().toUpperCase();
  final value = code.startsWith('#') ? code : '#$code';
  return sheetFontColor(value) == null ? null : value;
}

/// Shared by the fill editor and border ink.
class _ColorField extends StatefulWidget {
  final String initial, label, id;
  final ValueChanged<String> onChanged;
  const _ColorField({
    super.key,
    required this.id,
    required this.initial,
    required this.label,
    required this.onChanged,
  });
  @override
  State<_ColorField> createState() => _ColorFieldState();
}

class _ColorFieldState extends State<_ColorField> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void didUpdateWidget(_ColorField old) {
    super.didUpdateWidget(old);
    if (widget.initial != old.initial && widget.initial != _controller.text) {
      _controller.text = widget.initial;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final selected = _normal(_controller.text);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        draftTextField(
          key: Key('${widget.id}-hex'),
          controller: _controller,
          onChanged: (text) {
            setState(() {});
            widget.onChanged(text);
          },
          decoration: InputDecoration(
            labelText: widget.label,
            isDense: true,
            hintText: '#0070C0',
            errorText: selected == null ? 'Enter six hex digits' : null,
            prefixIcon: Padding(
              padding: const EdgeInsets.all(10),
              child: Container(
                width: 20,
                height: 20,
                decoration: BoxDecoration(
                  color: sheetFontColor(selected),
                  border: Border.all(color: const Color(0xffb4bcc4)),
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ),
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 4,
          runSpacing: 4,
          children: [
            for (final (hex, name) in _colors)
              Tooltip(
                message: name,
                child: Semantics(
                  button: true,
                  selected: selected == hex,
                  label: '${widget.label} $name',
                  child: InkWell(
                    key: Key('${widget.id}-$hex'),
                    onTap: () {
                      setState(() => _controller.text = hex);
                      widget.onChanged(hex);
                    },
                    child: Ink(
                      width: 24,
                      height: 24,
                      decoration: BoxDecoration(
                        color: sheetFontColor(hex),
                        borderRadius: BorderRadius.circular(3),
                        border: Border.all(color: const Color(0x38000000)),
                      ),
                      child: selected == hex
                          ? Icon(
                              Icons.check,
                              size: 16,
                              color:
                                  sheetFontColor(hex)!.computeLuminance() > .45
                                  ? Colors.black
                                  : Colors.white,
                            )
                          : null,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

Future<String?> chooseBorderColor(BuildContext context, String initial) {
  var color = initial;
  return showDialog<String>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, set) => AlertDialog(
        title: const Text('Line color'),
        content: SizedBox(
          width: 328,
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(top: 8),
            child: _ColorField(
              id: 'border-ink',
              initial: color,
              label: 'Hex color',
              onChanged: (s) => set(() => color = s),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('apply-border-color'),
            onPressed: _normal(color) == null
                ? null
                : () => Navigator.pop(context, _normal(color)),
            child: const Text('Choose'),
          ),
        ],
      ),
    ),
  );
}

class SheetFillDialog extends StatefulWidget {
  final Object? initial;
  final String range;
  final bool mixed;
  const SheetFillDialog({
    super.key,
    required this.initial,
    required this.range,
    this.mixed = false,
  });

  @override
  State<SheetFillDialog> createState() => _SheetFillDialogState();
}

class _Stop {
  double position;
  String color;
  _Stop(this.position, this.color);
}

class _SheetFillDialogState extends State<SheetFillDialog> {
  String mode = 'solid', pattern = 'lightDown';
  String solid = '#FFF2CC', foreground = '#0070C0', background = '#DDEBF7';
  double angle = 90;
  int index = 0;
  List<_Stop> stops = [_Stop(0, '#FFFFFF'), _Stop(1, '#0070C0')];
  final bounds = {'left': .5, 'right': .5, 'top': .5, 'bottom': .5};
  bool get gradient => mode == 'linear' || mode == 'path';

  @override
  void initState() {
    super.initState();
    final value = widget.initial;
    if (sheetFontColor(value) != null) {
      solid = value as String;
      background = solid;
      stops[0].color = solid;
    } else if (value is Map &&
        value['type'] == 'pattern' &&
        fillPatterns.containsKey(value['pattern'])) {
      mode = 'pattern';
      pattern = value['pattern'];
      foreground = value['foreground'] is String
          ? value['foreground']
          : foreground;
      background = value['background'] is String
          ? value['background']
          : background;
    } else if (value is Map &&
        ['linear', 'path'].contains(value['type']) &&
        value['stops'] is List &&
        (value['stops'] as List).length >= 2 &&
        (value['stops'] as List).length <= 32) {
      final list = <_Stop>[];
      for (final s in value['stops']) {
        if (s is! Map ||
            s['position'] is! num ||
            sheetFontColor(s['color']) == null) {
          return;
        }
        final pos = (s['position'] as num).toDouble();
        if (!pos.isFinite ||
            pos < 0 ||
            pos > 1 ||
            list.isNotEmpty && pos < list.last.position) {
          return;
        }
        list.add(_Stop(pos, s['color']));
      }
      mode = value['type'];
      stops = list;
      if (value['degree'] is num) {
        angle = (value['degree'] as num).clamp(0, 360).toDouble();
      }
      for (final key in bounds.keys) {
        if (value[key] is num) {
          bounds[key] = (value[key] as num).clamp(0, 1).toDouble();
        }
      }
    }
  }

  Object? get value {
    if (mode == 'solid') return _normal(solid);
    if (mode == 'pattern') {
      if (_normal(foreground) == null || _normal(background) == null) {
        return null;
      }
      return {
        'type': 'pattern',
        'pattern': pattern,
        'foreground': _normal(foreground),
        'background': _normal(background),
      };
    }
    if (stops.any((s) => _normal(s.color) == null)) return null;
    if (mode == 'path' &&
        (bounds['left']! > bounds['right']! ||
            bounds['top']! > bounds['bottom']!)) {
      return null;
    }
    return {
      'type': mode,
      if (mode == 'linear') 'degree': angle else ...bounds,
      'stops': [
        for (final s in stops)
          {'position': s.position, 'color': _normal(s.color)},
      ],
    };
  }

  void _addStop() {
    // Split a large interval even if the selected pair is coincident.
    var largest = -1.0, at = 0;
    for (var i = 0; i < stops.length - 1; i++) {
      final gap = stops[i + 1].position - stops[i].position;
      if (gap > largest) {
        largest = gap;
        at = i;
      }
    }
    final a = stops[at], b = stops[at + 1];
    final mid = Color.lerp(
      sheetFontColor(_normal(a.color)),
      sheetFontColor(_normal(b.color)),
      .5,
    )!;
    final hex = mid.toARGB32().toRadixString(16).substring(2).toUpperCase();
    setState(() {
      index = at + 1;
      stops.insert(index, _Stop((a.position + b.position) / 2, '#$hex'));
    });
  }

  String percent(double v) =>
      '${(v * 100).toStringAsFixed(1).replaceFirst(RegExp(r'\.0$'), '')}%';

  Widget _slider(
    String name,
    double n,
    ValueChanged<double> change, {
    double upper = 1,
    double lower = 0,
    int steps = 100,
    bool degrees = false,
  }) => Row(
    children: [
      SizedBox(
        width: 74,
        child: Text(name, style: const TextStyle(fontSize: 13)),
      ),
      Expanded(
        child: Slider(
          key: Key('fill-$name'),
          label: degrees ? '${n.round()}°' : percent(n),
          value: n.clamp(lower, upper),
          min: lower,
          max: upper,
          divisions: steps,
          onChanged: lower == upper ? null : change,
          semanticFormatterCallback: (n) =>
              degrees ? '${n.round()} degrees' : percent(n),
        ),
      ),
      SizedBox(
        width: 62,
        child: Text(
          degrees
              ? '${n.toStringAsFixed(1).replaceFirst(RegExp(r'\.0$'), '')}°'
              : percent(n),
          textAlign: TextAlign.end,
          style: const TextStyle(fontSize: 13),
        ),
      ),
    ],
  );

  Widget _gradientEditor() {
    final current = stops[index];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (mode == 'linear')
          _slider(
            'Angle',
            angle,
            (v) => setState(() => angle = v),
            upper: 360,
            steps: 360,
            degrees: true,
          ),
        if (mode == 'path')
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('Center rectangle'),
            children: [
              for (final k in bounds.keys)
                _slider(
                  k,
                  bounds[k]!,
                  (v) => setState(() {
                    bounds[k] = v;
                    if (k == 'left' && v > bounds['right']!) {
                      bounds['right'] = v;
                    }
                    if (k == 'right' && v < bounds['left']!) bounds['left'] = v;
                    if (k == 'top' && v > bounds['bottom']!) {
                      bounds['bottom'] = v;
                    }
                    if (k == 'bottom' && v < bounds['top']!) bounds['top'] = v;
                  }),
                ),
            ],
          ),
        Row(
          children: [
            Expanded(
              child: DropdownButton<int>(
                key: const Key('fill-stops'),
                isExpanded: true,
                value: index,
                items: [
                  for (var i = 0; i < stops.length; i++)
                    DropdownMenuItem(
                      value: i,
                      child: Row(
                        children: [
                          DecoratedBox(
                            decoration: BoxDecoration(
                              color: sheetFontColor(_normal(stops[i].color)),
                              border: Border.all(color: Colors.grey),
                            ),
                            child: const SizedBox.square(dimension: 17),
                          ),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Text(
                              'Stop ${i + 1}  ·  ${percent(stops[i].position)}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
                onChanged: (v) => setState(() => index = v!),
              ),
            ),
            commandButton(
              key: const Key('fill-add-stop'),
              tooltip: 'Add gradient stop',
              onPressed: stops.length < 32 && value != null ? _addStop : null,
              icon: const Icon(Icons.add),
            ),
            commandButton(
              key: const Key('fill-remove-stop'),
              tooltip: 'Remove gradient stop',
              onPressed: stops.length == 2
                  ? null
                  : () => setState(() {
                      stops.removeAt(index);
                      index = index.clamp(0, stops.length - 1);
                    }),
              icon: const Icon(Icons.remove),
            ),
          ],
        ),
        _slider(
          'Position',
          current.position,
          (v) => setState(() => current.position = v),
          lower: index == 0 ? 0 : stops[index - 1].position,
          upper: index == stops.length - 1 ? 1 : stops[index + 1].position,
        ),
        const SizedBox(height: 6),
        _ColorField(
          key: ObjectKey(current),
          id: 'stop',
          initial: current.color,
          label: 'Stop color',
          onChanged: (v) => setState(() => current.color = v),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final fill = value;
    return AlertDialog(
      title: Text('Fill  ·  ${widget.range}'),
      content: SizedBox(
        width: 510,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.mixed)
                const Padding(
                  padding: EdgeInsets.only(bottom: 8),
                  child: Text(
                    'Mixed fills. Apply replaces the fill in each selected cell.',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final (id, label) in const [
                    ('solid', 'Solid'),
                    ('pattern', 'Pattern'),
                    ('linear', 'Linear'),
                    ('path', 'From center'),
                  ])
                    ChoiceChip(
                      key: Key('fill-mode-$id'),
                      label: Text(label),
                      showCheckmark: false,
                      selected: mode == id,
                      onSelected: (_) => setState(() => mode = id),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Container(
                key: const Key('fill-preview'),
                height: 70,
                decoration: cellFill(
                  fill,
                  fallback: Colors.white,
                  border: Border.all(color: const Color(0xffa7b4c1)),
                ),
              ),
              const SizedBox(height: 16),
              if (mode == 'solid')
                _ColorField(
                  id: 'solid',
                  initial: solid,
                  label: 'Hex color',
                  onChanged: (s) => setState(() => solid = s),
                ),
              if (mode == 'pattern') ...[
                DropdownButtonFormField<String>(
                  key: const Key('fill-pattern'),
                  initialValue: pattern,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Pattern',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    for (final pattern in fillPatterns.entries)
                      DropdownMenuItem(
                        value: pattern.key,
                        child: Row(
                          children: [
                            Container(
                              width: 42,
                              height: 20,
                              decoration: cellFill({
                                'type': 'pattern',
                                'pattern': pattern.key,
                                'foreground': '#273540',
                                'background': '#F7FAFC',
                              }, fallback: Colors.white),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                pattern.value,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                  onChanged: (v) => setState(() => pattern = v!),
                ),
                const SizedBox(height: 16),
                LayoutBuilder(
                  builder: (_, size) {
                    final fg = _ColorField(
                      id: 'pattern',
                      initial: foreground,
                      label: 'Pattern color',
                      onChanged: (v) => setState(() => foreground = v),
                    );
                    final bg = _ColorField(
                      id: 'background',
                      initial: background,
                      label: 'Background',
                      onChanged: (v) => setState(() => background = v),
                    );
                    return size.maxWidth > 400
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(child: fg),
                              const SizedBox(width: 16),
                              Expanded(child: bg),
                            ],
                          )
                        : Column(
                            children: [fg, const SizedBox(height: 14), bg],
                          );
                  },
                ),
              ],
              if (gradient) _gradientEditor(),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const Key('fill-clear'),
          onPressed: () => Navigator.pop(context, 'none'),
          child: const Text('No Fill'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('apply-cell-fill'),
          onPressed: fill == null ? null : () => Navigator.pop(context, fill),
          child: const Text('Apply'),
        ),
      ],
    );
  }
}
