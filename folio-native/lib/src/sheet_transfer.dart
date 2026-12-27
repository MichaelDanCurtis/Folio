import 'package:flutter/material.dart';

import 'working_files.dart';
import 'workspace_tabs.dart';

typedef SheetTransferResult = ({WorkspaceTab tab, String id, bool moved});

/// Review formula bindings before performing a two-workbook edit.
Future<SheetTransferResult?> showSheetTransfer(
  BuildContext context, {
  required WorkspaceTabsState host,
  required WorkspaceTab source,
  required Map sheet,
  required Future<void> Function(WorkspaceTab tab) prepare,
}) => showDialog<SheetTransferResult>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _TransferDialog(host, source, sheet, prepare),
);

class _TransferDialog extends StatefulWidget {
  final WorkspaceTabsState host;
  final WorkspaceTab source;
  final Map sheet;
  final Future<void> Function(WorkspaceTab tab) prepare;
  const _TransferDialog(this.host, this.source, this.sheet, this.prepare);
  @override
  State<_TransferDialog> createState() => _TransferState();
}

String _label(WorkspaceTab tab) {
  final book = tab.files.bound(tab.model.workspace, WorkingFileKind.xlsx);
  return book?.name ?? tab.title;
}

class _TransferState extends State<_TransferDialog> {
  final _name = TextEditingController();
  late final _options = widget.host.tabs
      .where((t) => t != widget.source)
      .toList();
  late WorkspaceTab? _target = _options.firstOrNull;
  int? _position;
  bool _move = false, _busy = false, _reviewing = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _review() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final source = widget.source;
    final selected = _target;
    final host = widget.host;
    try {
      final result = await host.withTransferDestination<SheetTransferResult>(
        source,
        selected,
        (dest) async {
          await widget.prepare(source);
          if (selected != null) await widget.prepare(dest);
          if (!mounted || !host.mounted) return null;
          for (final kind in [WorkingFileKind.xlsx, WorkingFileKind.folio]) {
            final original = source.files.bound(source.model.workspace, kind);
            final target = dest.files.bound(dest.model.workspace, kind);
            if (original != null && original.path == target?.path) {
              throw StateError(
                'This workbook is already open in the other tab. Choose a different destination.',
              );
            }
          }
          final request = <String, dynamic>{
            'sheetId': widget.sheet['id'],
            'mode': _move ? 'move' : 'copy',
            'newWorkbook': selected == null,
            if (_name.text.trim().isNotEmpty) 'name': _name.text.trim(),
            if (_position != null) 'position': _position,
          };
          final model = source.model;
          final preview = await model.transferWorksheet(
            dest.model,
            request: request,
          );
          if (!mounted || !host.mounted) return null;
          final plan = preview['plan'] as Map;
          setState(() => _reviewing = true);
          final approved = await showDialog<bool>(
            context: context,
            builder: (ctx) =>
                _Review(plan, selected == null ? 'New workbook' : _label(dest)),
          );
          if (!mounted || !host.mounted) return null;
          setState(() => _reviewing = false);
          if (approved != true) return null;
          host.rememberTransferDestination(dest);
          final response = await model.transferWorksheet(
            dest.model,
            request: request,
            preview: preview,
          );
          final id = response['sheetId'] as String;
          if (selected == null) {
            dest.sheetId = id;
            dest.spreadsheet = true;
          }
          return (tab: dest, id: id, moved: _move);
        },
      );
      if (mounted && result != null) {
        setState(() => _busy = false);
        Navigator.pop(context, result);
        return;
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = e is StateError ? e.message : e.toString());
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final movable = widget.source.model.sheets.length > 1;
    final sheets = _target?.model.sheets ?? const [];
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        title: const Text('Move or copy sheet'),
        scrollable: true,
        content: SizedBox(
          width: 420,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${widget.sheet['name']}  ·  ${_label(widget.source)}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 16),
              SegmentedButton<bool>(
                segments: [
                  const ButtonSegment(
                    value: false,
                    icon: Icon(Icons.copy_outlined),
                    label: Text('Copy'),
                  ),
                  ButtonSegment(
                    value: true,
                    enabled: movable,
                    icon: const Icon(Icons.drive_file_move_outlined),
                    label: const Text('Move'),
                  ),
                ],
                selected: {_move},
                onSelectionChanged: _busy
                    ? null
                    : (value) => setState(() {
                        _move = value.single;
                        _error = null;
                      }),
              ),
              const SizedBox(height: 8),
              Text(
                !movable
                    ? 'Keep at least one sheet in this workbook.'
                    : _move
                    ? 'Move removes this sheet from the original workbook.'
                    : 'The original sheet will stay in this workbook.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 20),
              DropdownButtonFormField<String>(
                key: const Key('transfer-destination'),
                initialValue: _target?.id ?? '',
                decoration: const InputDecoration(
                  labelText: 'To workbook',
                  border: OutlineInputBorder(),
                ),
                isExpanded: true,
                items: [
                  for (final tab in _options)
                    DropdownMenuItem(
                      value: tab.id,
                      child: Text(
                        '${_label(tab)}  ·  Tab ${widget.host.tabs.indexOf(tab) + 1}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  const DropdownMenuItem(
                    value: '',
                    child: Text('New workbook'),
                  ),
                ],
                onChanged: _busy
                    ? null
                    : (id) => setState(() {
                        _target = _options
                            .where((tab) => tab.id == id)
                            .firstOrNull;
                        _position = null;
                        _error = null;
                      }),
              ),
              if (_target != null) ...[
                const SizedBox(height: 16),
                DropdownButtonFormField<int>(
                  key: ValueKey('transfer-position-${_target!.id}'),
                  initialValue: _position ?? -1,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Position',
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    for (final (i, sheet) in sheets.indexed)
                      DropdownMenuItem(
                        value: i,
                        child: Text(
                          'Before ${sheet['name']}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    const DropdownMenuItem(
                      value: -1,
                      child: Text('At the end'),
                    ),
                  ],
                  onChanged: _busy
                      ? null
                      : (i) => setState(() {
                          _position = i == -1 ? null : i;
                          _error = null;
                        }),
                ),
              ],
              const SizedBox(height: 16),
              TextField(
                key: const Key('transfer-name'),
                controller: _name,
                enabled: !_busy,
                maxLength: 31,
                decoration: InputDecoration(
                  labelText: 'Sheet name',
                  hintText: widget.sheet['name'],
                  floatingLabelBehavior: FloatingLabelBehavior.always,
                  helperText:
                      'Leave blank to choose a free name automatically.',
                  border: const OutlineInputBorder(),
                ),
                onSubmitted: (_) => _review(),
              ),
              if (_busy && !_reviewing) const LinearProgressIndicator(),
              if (_error != null)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    _error!,
                    key: const Key('transfer-error'),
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
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('transfer-review'),
            onPressed: _busy ? null : _review,
            child: const Text('Review'),
          ),
        ],
      ),
    );
  }
}

class _Review extends StatelessWidget {
  final Map plan;
  final String destination;
  const _Review(this.plan, this.destination);
  @override
  Widget build(BuildContext context) {
    final move = plan['mode'] == 'move';
    final verb = move ? 'Move' : 'Copy';
    final before = plan['before'];
    final depends = plan['references'] as List;
    final names = plan['workbookNames'] as List;
    final local = plan['localNames'] as List;
    final renamed = (plan['tables'] as Map).entries
        .where((e) => e.key != e.value)
        .map((e) => '${e.key} → ${e.value}');
    final theme = Theme.of(context);
    return AlertDialog(
      key: const Key('transfer-confirmation'),
      title: Text('$verb “${plan['from']}”?'),
      scrollable: true,
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(destination, style: theme.textTheme.titleMedium),
            Text(
              '${plan['name']}  ·  ${plan['cells']} ${plan['cells'] == 1 ? 'cell' : 'cells'}  ·  ${before == null ? 'At the end' : 'Before $before'}',
            ),
            if (depends.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(
                'Formulas or links will use these sheets in the destination workbook. Results may change.',
                style: theme.textTheme.titleSmall,
              ),
              Text(depends.join(', '), key: const Key('transfer-references')),
            ],
            if (local.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text('This sheet keeps the local names ${local.join(', ')}.'),
            ],
            if (names.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                '${names.join(', ')} will apply only to this sheet. Existing workbook names stay unchanged.',
              ),
            ],
            if (renamed.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text('Renamed tables  ·  ${renamed.join(', ')}'),
            ],
            const Divider(height: 26),
            Text(
              move
                  ? 'The original sheet will be removed. Use Undo in each workbook separately to reverse both changes. Save each file to keep the move.'
                  : 'Only the destination changes. Use Undo there to remove the copy.',
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Back'),
        ),
        FilledButton(
          key: const Key('transfer-apply'),
          onPressed: () => Navigator.pop(context, true),
          child: Text(
            depends.isEmpty ? '$verb sheet' : '$verb and use destination data',
          ),
        ),
      ],
    );
  }
}
