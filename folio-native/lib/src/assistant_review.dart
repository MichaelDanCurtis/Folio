import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as q;
import 'core.dart';
import 'document_anchor.dart';
import 'proofreading.dart';
import 'sheet_view.dart' show cellAddress, displayCell;
import 'workbook_block.dart' show parseCell;

/// One turn owns one selection. Moving the caret does not move its target.
/// Only source ranges and edit targets are retained, never an entire workbook.
class AssistantRequest {
  AssistantRequest({
    required WorkspaceModel model,
    required this.passage,
    required this.sheetId,
    required this.cell,
    required this.attachment,
    required this.prompt,
    this.grammar,
  }) : workspaceId = model.workspace['id'],
       revision = model.revision,
       session = model.documentSession,
       generation = model.snapshot['evaluatedCells'] as int {
    if (attachment != null) remember(attachment!);
  }

  final String workspaceId, sheetId, cell, prompt;
  final int revision, session, generation;
  final GrammarScope? grammar;
  WritingReviewSnapshot? writingReview;
  bool get entireDocument => grammar == GrammarScope.document;

  void checkTool(String name, Map arguments) {
    if (grammar == null) return;
    if (name == 'read_workspace') return;
    if (name == 'propose_changes' &&
        arguments['proofreadEdits'] is List &&
        arguments.keys.every(
          const {'baseRevision', 'summary', 'proofreadEdits'}.contains,
        )) {
      if ((arguments['proofreadEdits'] as List).any(
        (edit) => (edit['explanation'] as String?)?.trim().isNotEmpty != true,
      )) {
        throw StateError('Include a brief explanation for every correction.');
      }
      return;
    }
    throw StateError(
      'This review can only read the chosen passages and propose corrections.',
    );
  }

  WritingReviewSnapshot captureWriting(q.QuillController editor) {
    if (grammar == GrammarScope.passage && passage == null) {
      throw StateError('Select text or click in a paragraph for review.');
    }
    return WritingReviewSnapshot.capture(
      editor,
      revision,
      workspaceId,
      start: entireDocument ? null : passage?.start,
      end: entireDocument ? null : passage?.end,
    );
  }

  final DocumentAnchor? passage;
  final Map<String, dynamic>? attachment;
  final _sources = <(String, String), Map<String, dynamic>>{};
  Iterable<Map<String, dynamic>> get sources => _sources.values;

  Map<String, dynamic> get selection =>
      passage?.toJson() ?? {'sheetId': sheetId, 'cell': cell};

  void remember(Map<String, dynamic> range) {
    final key = (
      range['sheetId'] as String,
      (range['range'] as String).toUpperCase(),
    );
    _sources[key] = range;
  }

  bool matches(Map data) =>
      data['workspaceId'] == workspaceId &&
      data['revision'] == revision &&
      data['calculationGeneration'] == generation;

  String? conflict(WorkspaceModel model, Map? attached) {
    if (workspaceId != model.workspace['id'] ||
        session != model.documentSession) {
      return 'A different file is open.';
    }
    if (grammar == null && !identical(attachment, attached)) {
      return 'The attached range changed.';
    }
    if (passage != null &&
        (passage!.workspaceId != workspaceId ||
            passage!.revision != revision)) {
      return 'The selected passage is out of date.';
    }
    if (attachment != null && !matches(attachment!)) {
      return 'The attached figures need to be refreshed.';
    }
    if (revision != model.revision) return 'The workspace changed.';
    if (generation != model.snapshot['evaluatedCells']) {
      return 'The workbook recalculated.';
    }
    return null;
  }
}

/// Local display metadata must not be sent to the engine as edit instructions.
class ProposalReview {
  ProposalReview(
    this.request,
    WorkspaceModel model,
    Map proposal, {
    this.partial = false,
  }) : corrections = proposal['proofreadEdits'] is List
           ? CorrectionChoices(proposal['proofreadEdits'])
           : null,
       sources = List.unmodifiable(request.sources),
       before = [
         for (final change in proposal['cells'] ?? const [])
           rawCell(model, change),
       ];

  final AssistantRequest request;
  final List<Map<String, dynamic>> sources;
  final List<String> before;
  final bool partial;
  final CorrectionChoices? corrections;

  static String rawCell(WorkspaceModel model, Map change) {
    final sheet = model.sheets
        .where((s) => s['id'] == change['sheetId'])
        .firstOrNull;
    if (sheet == null) return '(worksheet removed)';
    final value = sheet['cells'][(change['address'] as String).toUpperCase()];
    return value == null || value == '' ? '(empty)' : value.toString();
  }
}

String _shown(Object? value, String? formatted, String? formula, bool error) {
  final text = (formatted == null || formatted.isEmpty)
      ? displayCell(value)
      : formatted;
  final visible = text.isEmpty ? '(empty)' : text;
  return [if (error) 'Error', visible, ?formula].join('  ');
}

/// Limit the preview output, but inspect the whole bounded range so a
/// difference at the bottom of a sheet is still surfaced.
List<String> sourceComparison(
  Map source,
  WorkspaceModel model, {
  required bool compare,
}) {
  final id = source['sheetId'] as String;
  final sheet = model.sheets.where((s) => s['id'] == id).firstOrNull;
  if (compare && sheet == null) return ['Worksheet removed'];
  final (top, left) = parseCell((source['range'] as String).split(':').first);
  final rows = source['rows'] as List;
  final changes = <String>[];
  final oldErrors = (source['errorCells'] as List? ?? const []).toSet();
  final sample = <String>[];
  var differences = 0, count = 0;
  for (final (r, row) in rows.indexed) {
    for (final (c, old) in (row as List).indexed) {
      final at = cellAddress(top + r, left + c);
      final formula = source['formulas']?[at] as String?;
      final was = _shown(
        old,
        source['displayRows']?[r]?[c],
        formula,
        oldErrors.contains(at),
      );
      count++;
      if (sample.length < 6) sample.add('$at  $was');
      if (!compare) continue;
      final current = model.snapshot['calculated']?[id]?[at];
      final input = sheet['cells'][at] as String?;
      final now = _shown(
        current,
        model.snapshot['formatted']?[id]?[at]?['text'],
        input?.startsWith('=') == true ? input : null,
        model.snapshot['formatted']?[id]?[at]?['isError'] == true,
      );
      if (was != now || old != current) {
        differences++;
        if (changes.length < 6) {
          changes.add(was == now ? '$at  $old → $current' : '$at  $was → $now');
        }
      }
    }
  }
  if (!compare) {
    return [
      ...sample,
      if (count > sample.length) '+${count - sample.length} more cells',
    ];
  }
  return [
    if (sheet['name'] != source['sheetName']) 'Now on ${sheet['name']}',
    ...changes,
    if (differences > changes.length)
      '+${differences - changes.length} more changed cells',
    if (changes.isEmpty) 'The displayed figures and formulas are unchanged.',
  ];
}

/// Only the engine can supply this read-only sample. The open action navigates
/// to the current worksheet without committing the proposed inputs.
class CalculationReview extends StatelessWidget {
  const CalculationReview({
    super.key,
    required this.preview,
    required this.onOpen,
  });
  final Map preview;
  final void Function(String, String) onOpen;

  @override
  Widget build(BuildContext context) {
    final count = preview['count'] as int;
    final changes = preview['changes'] as List;
    final errors = preview['errors'] as int;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        key: const Key('calculation-preview'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            count == 0
                ? 'No calculated values would change'
                : '$count ${count == 1 ? 'value' : 'values'} would change',
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
          if (errors > 0)
            Text(
              '$errors ${errors == 1 ? 'result would be an error' : 'results would be errors'}.',
              style: const TextStyle(fontSize: 12, color: Color(0xffa3312a)),
            ),
          if (count > 0)
            Text(
              'Current → proposed · raw values${count > changes.length ? ' · ${changes.length} shown' : ''}',
              style: const TextStyle(fontSize: 11, color: Color(0xff616161)),
            ),
          for (final change in changes.cast<Map>()) _result(change),
          if (count > 0)
            const Text(
              'Time-based and random formulas can change again when applied.',
              style: TextStyle(fontSize: 10, color: Color(0xff616161)),
            ),
        ],
      ),
    );
  }

  Widget _result(Map change) {
    final label = "${change['sheetName']}!${change['address']}";
    final before = _shown(change['before'], null, null, change['beforeError']);
    final after = _shown(change['after'], null, null, change['afterError']);
    final input = change['direct'] == true;
    final warning = change['afterError'] == true;
    return TextButton(
      key: ValueKey("effect-${change['sheetId']}-${change['address']}"),
      style: TextButton.styleFrom(
        foregroundColor: warning
            ? const Color(0xffa3312a)
            : const Color(0xff185abd),
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 3),
      ),
      onPressed: () => onOpen(change['sheetId'], change['address']),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$label · ${input ? 'Input' : 'Calculated'}',
            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
          ),
          Text(
            '$before → $after',
            style: const TextStyle(fontSize: 12, height: 1.45),
          ),
        ],
      ),
    );
  }
}

class SourceReview extends StatelessWidget {
  const SourceReview({
    super.key,
    required this.source,
    required this.model,
    required this.onOpen,
    this.compare = false,
  });
  final Map<String, dynamic> source;
  final WorkspaceModel model;
  final void Function(String, String) onOpen;
  final bool compare;

  @override
  Widget build(BuildContext context) {
    final id = source['sheetId'] as String, range = source['range'] as String;
    final available = model.sheets.any((s) => s['id'] == id);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextButton.icon(
            onPressed: available ? () => onOpen(id, range) : null,
            icon: const Icon(Icons.grid_on, size: 15),
            label: Text(
              '${source['sheetName']}!$range · r${source['revision']}',
              style: const TextStyle(fontSize: 12),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          ...sourceComparison(source, model, compare: compare).map(
            (line) => SelectableText(
              line,
              style: const TextStyle(fontSize: 11, height: 1.45),
            ),
          ),
        ],
      ),
    );
  }
}

class AssistantConflict extends StatelessWidget {
  const AssistantConflict({
    super.key,
    required this.request,
    required this.reason,
    required this.model,
    required this.editor,
    required this.onOpen,
    required this.onRefresh,
    this.review,
    this.proposal,
  });
  final AssistantRequest request;
  final String reason;
  final WorkspaceModel model;
  final q.QuillController editor;
  final ProposalReview? review;
  final Map<String, dynamic>? proposal;
  final VoidCallback? onRefresh;
  final void Function(String, String) onOpen;

  @override
  Widget build(BuildContext context) {
    final target = request.passage;
    final sources = review?.sources ?? request.sources;
    final edits = proposal?['cells'] as List? ?? const [];
    final changes = <String>[];
    for (final (i, entry) in edits.indexed) {
      final now = ProposalReview.rawCell(model, entry);
      final was = review!.before[i];
      if (now != was) {
        changes.add("${entry['sheetId']}!${entry['address']}  $was → $now");
      }
      if (changes.length == 6) break;
    }
    return Semantics(
      liveRegion: true,
      child: Container(
        key: const Key('assistant-conflict'),
        margin: const EdgeInsets.only(top: 8, bottom: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: const Color(0xfffff4ce),
          border: Border.all(color: const Color(0xffdbc37d)),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              reason,
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
            ),
            const SizedBox(height: 4),
            Text(
              'Revision ${request.revision} → ${model.revision} · Calculation ${request.generation} → ${model.snapshot['evaluatedCells']}',
              style: const TextStyle(fontSize: 11),
            ),
            if (target != null) ...[
              const SizedBox(height: 8),
              const Text(
                'Original passage',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 11),
              ),
              Text(
                target.text.isEmpty ? '(empty)' : target.text,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 6),
              const Text(
                'Now at that position',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 11),
              ),
              Text(
                target.previewAtOffset(editor),
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
              ),
            ],
            for (final line in changes)
              Text(line, style: const TextStyle(fontSize: 11)),
            for (final source in sources)
              SourceReview(
                source: source,
                model: model,
                onOpen: onOpen,
                compare: true,
              ),
            const SizedBox(height: 6),
            const Text(
              'Review the current selection and sources. Refresh prepares a new request for you to send.',
              style: TextStyle(fontSize: 11, height: 1.4),
            ),
            TextButton.icon(
              key: const Key('refresh-assistant-context'),
              onPressed: onRefresh,
              icon: const Icon(Icons.refresh, size: 16),
              label: const Text('Use current context'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Keep choices local to this proposal. The model cannot select corrections
/// or supply the document ultimately sent to the engine.
class CorrectionChoices {
  CorrectionChoices(List edits)
    : all = List.unmodifiable(
        edits.map((e) => Map<String, dynamic>.unmodifiable(e)),
      ),
      _chosen = {for (var i = 0; i < edits.length; ++i) i};
  final List<Map<String, dynamic>> all;
  final Set<int> _chosen;
  int get count => _chosen.length;
  bool includes(int i) => _chosen.contains(i);
  void toggle(int i, bool value) {
    if (value) {
      _chosen.add(i);
    } else {
      _chosen.remove(i);
    }
  }

  void selectAll(bool value) {
    _chosen.clear();
    if (value) _chosen.addAll(Iterable.generate(all.length));
  }

  List<Map<String, dynamic>> get selected => [
    for (final (i, edit) in all.indexed)
      if (includes(i)) edit,
  ];
}

class CorrectionReview extends StatelessWidget {
  const CorrectionReview({
    super.key,
    required this.choices,
    required this.partial,
    required this.onChanged,
  });
  final CorrectionChoices choices;
  final bool partial;
  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context) {
    final change = onChanged;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (partial)
          const Text(
            'Partial review · Embedded objects, links, code or long passages were skipped.',
            style: TextStyle(color: Color(0xff895310), fontSize: 12),
          ),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              '${choices.count} of ${choices.all.length} selected',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
            if (change != null && choices.all.length > 1)
              TextButton(
                key: const Key('grammar-select-all'),
                onPressed: () {
                  choices.selectAll(choices.count != choices.all.length);
                  change();
                },
                child: Text(
                  choices.count == choices.all.length
                      ? 'Clear all'
                      : 'Select all',
                ),
              ),
          ],
        ),
        for (final (i, edit) in choices.all.indexed) _row(i, edit, change),
      ],
    );
  }

  Widget _row(int index, Map<String, dynamic> edit, VoidCallback? change) {
    final before = edit['expectedText'] as String;
    final replacement = edit['replacement'] as String;
    final reason = (edit['explanation'] as String?)?.trim() ?? '';
    return CheckboxListTile(
      key: Key('grammar-correction-$index'),
      contentPadding: EdgeInsets.zero,
      controlAffinity: ListTileControlAffinity.leading,
      value: choices.includes(index),
      onChanged: change == null
          ? null
          : (checked) {
              choices.toggle(index, checked == true);
              change();
            },
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            before,
            semanticsLabel: 'Original, $before',
            style: const TextStyle(
              fontSize: 13,
              color: Color(0xffa4262c),
              decoration: TextDecoration.lineThrough,
            ),
          ),
          Text(
            replacement.isEmpty ? 'Remove' : replacement,
            semanticsLabel: replacement.isEmpty
                ? 'Remove original text'
                : 'Correction, $replacement',
            style: const TextStyle(fontSize: 13, color: Color(0xff107c41)),
          ),
        ],
      ),
      subtitle: reason.isEmpty
          ? null
          : Text(reason, style: const TextStyle(fontSize: 12)),
    );
  }
}
