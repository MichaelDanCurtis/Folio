import 'package:flutter/material.dart';
import 'core.dart';

/// Kept compact so the worksheet status bar can still show selection totals.
String? iterationLabel(Map state) {
  final settings = state['settings'] as Map? ?? const {};
  if (settings['invalid'] == true) return 'Check settings';
  if (state['budgetExceeded'] == true) return 'Calculation limit';
  if (state['first'] == null) return null;
  if (settings['enabled'] != true || state['unsupported'] == true) {
    return 'Circular reference';
  }
  if (state['hitLimit'] == true) return 'Iteration limit';
  return 'Converged';
}

String iterationDescription(Map state) {
  final settings = state['settings'] as Map? ?? const {};
  final solved = state['solved'] as int? ?? 0;
  final steps = state['steps'] as int? ?? 0;
  final change = (state['lastChange'] as num?)?.toStringAsPrecision(4);
  if (settings['invalid'] == true) {
    return 'Folio disabled iteration because the saved limits are invalid. Review them before applying.';
  }
  if (state['budgetExceeded'] == true) {
    return 'The workbook exceeded the calculation budget. Unfinished loops keep their original results.';
  }
  if (state['first'] == null) {
    return 'No circular references were detected in the last calculation.';
  }
  if (settings['enabled'] != true) {
    return 'A formula refers back to itself. Check its references or enable iteration for an intentional loop.';
  }
  return [
    if (state['unsupported'] == true)
      'At least one loop could not be evaluated safely. Check its references and functions.',
    if (solved > 0)
      state['hitLimit'] == true
          ? 'The calculation reached the limit before all results stabilized. The worksheet shows the last values.'
          : 'The calculation converged.',
    if (solved > 0)
      '$solved ${solved == 1 ? 'cell' : 'cells'} · $steps ${steps == 1 ? 'step' : 'steps'} · Largest final change $change',
  ].join('\n');
}

class IterationDialog extends StatefulWidget {
  final WorkspaceModel model;
  const IterationDialog({super.key, required this.model});

  @override
  State<IterationDialog> createState() => _IterationDialogState();
}

class _IterationDialogState extends State<IterationDialog> {
  late final Map _state;
  late final _settings = _state['settings'] as Map;
  late final Map<String, dynamic> _scope;
  late final _steps = TextEditingController(
    text: _settings['maxSteps'].toString(),
  );
  late final _change = TextEditingController(
    text: _settings['maxChange'].toString(),
  );
  late bool _enabled = _settings['enabled'] == true;
  bool _busy = false;
  String? _error;
  bool get _stale =>
      widget.model.snapshot['epoch'] != _scope['baseEpoch'] ||
      widget.model.workspace['id'] != _scope['workspaceId'] ||
      widget.model.revision != _scope['baseRevision'];

  @override
  void initState() {
    super.initState();
    // Capture scope and values before a model notification can change them.
    _scope = {
      'baseRevision': widget.model.revision,
      'baseEpoch': widget.model.snapshot['epoch'],
      'workspaceId': widget.model.workspace['id'],
    };
    _state = widget.model.snapshot['iteration'] as Map;
    widget.model.addListener(_changed);
  }

  void _changed() {
    if (mounted && !_busy && _stale) setState(() {});
  }

  @override
  void dispose() {
    widget.model.removeListener(_changed);
    _steps.dispose();
    _change.dispose();
    super.dispose();
  }

  Future<void> _apply() async {
    if (_busy || _stale) return;
    final steps = _enabled
        ? int.tryParse(_steps.text.trim(), radix: 10)
        : _settings['maxSteps'] as int;
    final change = _enabled
        ? double.tryParse(_change.text.trim())
        : (_settings['maxChange'] as num).toDouble();
    if (steps == null || steps < 1 || steps > 32767) {
      setState(() => _error = 'Enter a whole number from 1 to 32,767.');
      return;
    }
    if (change == null || !change.isFinite || change < 0) {
      setState(
        () => _error = 'Maximum change must be zero or a positive number.',
      );
      return;
    }
    if (_settings['invalid'] != true &&
        _settings['enabled'] == _enabled &&
        _settings['maxSteps'] == steps &&
        _settings['maxChange'] == change) {
      Navigator.pop(context);
      return;
    }
    setState(() {
      _error = null;
      _busy = true;
    });
    try {
      await widget.model.mutate({
        'op': 'setIteration',
        ..._scope,
        'enabled': _enabled,
        'maxSteps': steps,
        'maxChange': change,
      });
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = error.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final first = _state['first'] as Map?;
    final ready = !_busy && !_stale;
    final label = iterationLabel(_state);
    final warning = label != null && label != 'Converged';
    final accent = warning ? const Color(0xff915005) : const Color(0xff126540);
    final text = Theme.of(context).textTheme;
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        key: const Key('iteration-dialog'),
        scrollable: true,
        title: const Text('Calculation Options'),
        content: SizedBox(
          width: 475,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: warning
                      ? const Color(0xfffff5e3)
                      : const Color(0xffeff8f2),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Icon(
                            warning
                                ? Icons.warning_amber_rounded
                                : Icons.check_circle_outline,
                            size: 18,
                            color: accent,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              label ?? 'Last calculation',
                              style: text.titleSmall?.copyWith(
                                color: accent,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        iterationDescription(_state),
                        style: text.bodyMedium,
                      ),
                      if (first != null)
                        TextButton.icon(
                          key: const Key('iteration-go'),
                          onPressed: ready
                              ? () => Navigator.pop(context, first)
                              : null,
                          icon: const Icon(
                            Icons.my_location_outlined,
                            size: 16,
                          ),
                          label: Text(
                            'Go to ${first['name']}!${first['address']}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              CheckboxListTile(
                key: const Key('iteration-enabled'),
                dense: true,
                title: const Text(
                  'Enable iterative calculation',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                ),
                value: _enabled,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                onChanged: ready
                    ? (v) => setState(() {
                        _enabled = v == true;
                        _error = null;
                      })
                    : null,
              ),
              const SizedBox(height: 10),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('iteration-steps'),
                      controller: _steps,
                      enabled: ready && _enabled,
                      onChanged: (_) {
                        if (_error != null) setState(() => _error = null);
                      },
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Maximum iterations',
                        border: OutlineInputBorder(),
                        isDense: true,
                        helperText: '1 to 32,767',
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      key: const Key('iteration-change'),
                      controller: _change,
                      enabled: ready && _enabled,
                      onChanged: (_) {
                        if (_error != null) setState(() => _error = null);
                      },
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Maximum change',
                        border: OutlineInputBorder(),
                        isDense: true,
                        helperText: 'For example, 0.001',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                'Applies to all sheets in this workbook. Folio starts numeric loops at zero and stops when values stabilize or reach the limit. It supports direct cell references and basic arithmetic. Other loops may still show errors.',
                style: text.bodySmall,
              ),
              if (_stale && !_busy || _error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(
                    _stale
                        ? 'The workbook changed. Reopen Calculation Options.'
                        : _error!,
                    key: const Key('iteration-error'),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            key: const Key('iteration-cancel'),
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('iteration-apply'),
            onPressed: ready ? _apply : null,
            child: Text(_busy ? 'Calculating…' : 'Apply'),
          ),
        ],
      ),
    );
  }
}
