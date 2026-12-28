import 'command_buttons.dart';
import 'package:flutter/material.dart';
import 'core.dart';

/// Error Checking operates on a single, pinned worksheet. Opening a problem
/// navigates to its cell. Repairs are an explicit, separate transaction.
class FormulaProblems extends StatefulWidget {
  final WorkspaceModel model;
  final String sheetId, name;
  const FormulaProblems({
    super.key,
    required this.model,
    required this.sheetId,
    required this.name,
  });

  @override
  State<FormulaProblems> createState() => _FormulaProblemsState();
}

class _FormulaProblemsState extends State<FormulaProblems> {
  final _selected = <String>{};
  final _scroll = ScrollController();
  late final _scope = <String, dynamic>{
    'workspaceId': widget.model.workspace['id'],
    'baseRevision': widget.model.revision,
    'baseEpoch': widget.model.snapshot['epoch'],
    'calculationGeneration': widget.model.snapshot['evaluatedCells'],
    'sheetId': widget.sheetId,
  };
  late final _document = widget.model.documentEpoch;
  List<Map> _rows = const [];
  int _offset = 0, _total = 0;
  bool _busy = false, _loading = true, _protected = false;
  String? _error;

  bool get _stale =>
      widget.model.documentEpoch != _document ||
      _scope['workspaceId'] != widget.model.workspace['id'] ||
      _scope['baseRevision'] != widget.model.revision ||
      _scope['baseEpoch'] != widget.model.snapshot['epoch'] ||
      _scope['calculationGeneration'] !=
          widget.model.snapshot['evaluatedCells'];

  @override
  void initState() {
    super.initState();
    widget.model.addListener(_changed);
    _load(0);
  }

  void _changed() {
    if (mounted && !_busy && _stale) setState(() {});
  }

  @override
  void dispose() {
    widget.model.removeListener(_changed);
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load(int offset) async {
    if (_stale || _busy) return;
    setState(() {
      _error = null;
      _loading = true;
    });
    try {
      final response = await widget.model.core.call({
        'op': 'formulaProblems',
        ..._scope,
        'offset': offset,
      });
      if (!mounted) return;
      setState(() {
        _total = response['total'] as int;
        _offset = response['offset'] as int;
        _rows = (response['entries'] as List).cast<Map>();
        _protected = response['protected'] == true;
        _selected.clear();
      });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _apply() async {
    if (_stale || _busy || _loading || _selected.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.model.mutate({
        'op': 'repairDecimals',
        ..._scope,
        'offset': _offset,
        'selected': [
          for (final row in _rows)
            if (_selected.contains(row['address'])) row,
        ],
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

  String _reason(String code) => switch (code) {
    '#REF!' => 'Check for a deleted cell, sheet or range.',
    '#DIV/0!' => 'The divisor is zero or blank.',
    '#VALUE!' => 'Check the input types and sizes of the referenced ranges.',
    '#CIRC!' => 'This formula depends on itself. Check its references.',
    '#N/A' => 'The requested value is unavailable.',
    '#NAME?' => 'Check the function or defined name.',
    '#NUM!' => 'Check the numeric inputs and calculation limits.',
    '#NULL!' => 'The ranges may have no cells in common.',
    '#SPILL!' => 'Check the cells where the formula needs room to expand.',
    '#ERROR!' => 'Folio could not interpret this formula.',
    _ => 'Inspect the formula and its source cells.',
  };

  String _value(num value) {
    if (value == 0) return '0';
    final n = double.parse(value.toStringAsPrecision(15));
    return n.abs() < 1e15 && n == n.truncateToDouble()
        ? n.toInt().toString()
        : n.toString();
  }

  Widget _row(Map row) {
    final at = row['address'] as String;
    final code = row['error'].toString();
    final fix = row['replacement'] as String?;
    final saved = row['savedValue'] as num?;
    final next = row['value'] as num?;
    final changed =
        saved != null &&
        next != null &&
        (saved - next).abs() > 1e-9 * (1 + saved.abs());
    final canAct = !_busy && !_stale;
    final input = row['input'].toString();
    final enabled = _selected.contains(at);
    return ColoredBox(
      color: enabled ? const Color(0xffedf7f0) : Colors.transparent,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 8, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 44,
              child: fix == null
                  ? const Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: Icon(
                        Icons.error_outline,
                        size: 19,
                        color: Color(0xffa84919),
                      ),
                    )
                  : Checkbox(
                      key: Key('correct-$at'),
                      value: enabled,
                      semanticLabel: 'Correct the decimal separator at $at',
                      activeColor: const Color(0xff107c41),
                      onChanged: canAct
                          ? (on) => setState(() {
                              if (on == true) {
                                _selected.add(at);
                              } else {
                                _selected.remove(at);
                              }
                            })
                          : null,
                    ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 5),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 12,
                      children: [
                        Text(
                          at,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        Text(
                          code,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            color: Color(0xff953b17),
                          ),
                        ),
                      ],
                    ),
                    if (input.isNotEmpty && input != code)
                      Text(
                        input,
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 13,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    const SizedBox(height: 3),
                    if (fix != null && next != null) ...[
                      Text(
                        '$fix  →  ${_value(next)}',
                        style: const TextStyle(
                          fontSize: 13,
                          color: Color(0xff0b6232),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (saved != null)
                        Text(
                          changed
                              ? 'Different from the saved value of ${_value(saved)}.'
                              : 'Matches the saved value.',
                          style: TextStyle(
                            fontSize: 12,
                            color: changed
                                ? const Color(0xff913811)
                                : const Color(0xff52625a),
                          ),
                        ),
                    ] else
                      Text(_reason(code), style: const TextStyle(fontSize: 13)),
                  ],
                ),
              ),
            ),
            TextButton(
              key: Key('locate-$at'),
              onPressed: canAct
                  ? () => Navigator.pop(context, {'address': at})
                  : null,
              child: const Text('Go to cell'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final stale = !_busy && _stale;
    final canAct = !_busy && !stale && !_loading;
    final candidates = _rows.where((e) => e['replacement'] != null).toList();
    final all = _selected.length == candidates.length;
    final end = _offset + _rows.length;
    final paged = _offset > 0 || end < _total;
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        key: const Key('error-checking-dialog'),
        insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
        contentPadding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
        title: const Text('Error Checking'),
        content: SizedBox(
          width: 620,
          height: 432,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${widget.name}  ·  ${_loading ? "Checking…" : "$_total ${_total == 1 ? "error" : "errors"}"}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              if (stale || _error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    stale
                        ? 'The workbook changed. Close and reopen Error Checking.'
                        : _error!,
                    key: const Key('error-checking-notice'),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Color(0xff983514),
                      fontSize: 13,
                    ),
                  ),
                ),
              if (!_loading && _protected)
                const Text(
                  'This sheet is protected. You can inspect errors here.',
                  style: TextStyle(fontSize: 13),
                ),
              if (!_loading && candidates.isNotEmpty) ...[
                const SizedBox(height: 6),
                const Text(
                  'Check whether the comma represents a decimal point. Apply the selected changes together or undo them in one step.',
                  style: TextStyle(fontSize: 13),
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    key: const Key('toggle-decimal-fixes'),
                    onPressed: canAct
                        ? () => setState(() {
                            _selected.clear();
                            if (!all) {
                              _selected.addAll(
                                candidates.map((e) => e['address'] as String),
                              );
                            }
                          })
                        : null,
                    child: Text(
                      all
                          ? 'Clear selection'
                          : 'Select suggestions on this page (${candidates.length})',
                    ),
                  ),
                ),
              ] else
                const SizedBox(height: 10),
              const Divider(height: 1),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : _rows.isEmpty
                    ? Center(
                        child: Text(
                          _error == null
                              ? 'No calculation errors on this sheet.'
                              : 'Error list unavailable.',
                        ),
                      )
                    : Scrollbar(
                        controller: _scroll,
                        child: ListView.separated(
                          controller: _scroll,
                          key: ValueKey(_offset),
                          itemCount: _rows.length,
                          itemBuilder: (_, i) => _row(_rows[i]),
                          separatorBuilder: (_, _) => const Divider(height: 1),
                        ),
                      ),
              ),
              if (!_loading && paged)
                Row(
                  children: [
                    Text(
                      '${_offset + 1}–$end of $_total',
                      style: const TextStyle(fontSize: 12),
                    ),
                    const Spacer(),
                    if (_selected.isNotEmpty)
                      const Flexible(
                        child: Text(
                          'Apply or clear to change pages.',
                          style: TextStyle(fontSize: 12),
                        ),
                      ),
                    commandButton(
                      tooltip: 'Previous errors',
                      onPressed: canAct && _offset > 0 && _selected.isEmpty
                          ? () => _load((_offset - 100).clamp(0, _offset))
                          : null,
                      icon: const Icon(Icons.chevron_left),
                    ),
                    commandButton(
                      tooltip: 'More errors',
                      onPressed: canAct && end < _total && _selected.isEmpty
                          ? () => _load(end)
                          : null,
                      icon: const Icon(Icons.chevron_right),
                    ),
                  ],
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: const Text('Close'),
          ),
          if (candidates.isNotEmpty)
            FilledButton(
              key: const Key('apply-decimal-fixes'),
              onPressed: canAct && _selected.isNotEmpty ? _apply : null,
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xff107c41),
              ),
              child: Text(
                _busy ? 'Applying…' : 'Apply selected (${_selected.length})',
              ),
            ),
        ],
      ),
    );
  }
}
