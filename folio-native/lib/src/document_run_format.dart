import 'package:dart_quill_delta/dart_quill_delta.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_quill/flutter_quill.dart' as q;

import 'document_lists.dart';
import 'document_styles.dart';

const fontPointSteps = <double>[
  8,
  9,
  10,
  10.5,
  11,
  12,
  14,
  16,
  18,
  20,
  22,
  24,
  26,
  28,
  36,
  48,
  72,
];

String displayPoints(double value) => value == value.truncateToDouble()
    ? value.toStringAsFixed(0)
    : value.toString();

double? parsePointSize(String input) {
  final text = input.trim().replaceFirst(',', '.');
  if (!RegExp(r'^[0-9]+(?:\.[0-9]+)?$').hasMatch(text)) return null;
  final value = double.tryParse(text);
  if (value == null ||
      !value.isFinite ||
      value < 1 ||
      value > 1638 ||
      (value * 2) % 1 != 0) {
    return null;
  }
  return value;
}

// Quill's former size menu wrote these strings. Its defaults were in
// logical pixels. Match those appearances when editing existing documents.
double? directPointSize(dynamic value) => switch (value) {
  'small' => 7.5,
  'large' => 13.5,
  'huge' => 16.5,
  _ => double.tryParse('$value'),
};

double stepFontSize(double current, {required bool grow, bool single = false}) {
  if (!current.isFinite) return 12;
  if (!single && current >= 8 && current <= 72) {
    final steps = grow ? fontPointSteps : fontPointSteps.reversed;
    for (final step in steps) {
      if (grow ? step > current : step < current) return step;
    }
  }
  final amount = !single && (current > 72 || (current == 72 && grow)) ? 10 : 1;
  final changed = current + (grow ? amount : -amount);
  if (!single && !grow && current > 72 && changed < 72) return 72;
  if (!single && grow && current < 8 && changed > 8) return 8;
  return ((changed * 2).round() / 2).clamp(1.0, 1638.0);
}

typedef _TextSpan = ({
  int start,
  int length,
  double points,
  String family,
  Map<String, q.Attribute> attributes,
  Map inherited,
});

/// Walk only the selected text. Newlines and editor atoms have offsets but
/// never receive text properties. No whole-document delta on caret changes.
Iterable<_TextSpan> _selectedRuns(
  q.QuillController editor,
  TextSelection selection,
) sync* {
  if (!selection.isValid || selection.end > editor.document.length) return;
  final hit = editor.document.queryChild(selection.start);
  var start = selection.start - hit.offset;
  var line = hit.node as q.Line?;
  while (line != null) {
    final attributes = line.style.attributes;
    final inherited =
        listMetadata(
              attributes['token']?.value,
            )['paragraphFormat']?['inheritedRun']
            as Map?;
    final level = attributes['header']?.value;
    final size = inherited?['sz'];
    final fallback = size is num && size > 0
        ? size / 2
        : inherited != null || level is! int
        ? 12.0
        : (nativeParagraphStyle(level).style.fontSize ?? 16) * .75;
    final fonts = inherited?['rFonts'] as Map?;
    final family = fonts?['ascii'] ?? fonts?['hAnsi'] ?? 'Aptos';

    _TextSpan span(int at, int length, Map<String, q.Attribute> direct) {
      final points = directPointSize(direct['size']?.value);
      return (
        start: at,
        length: length,
        points: points != null && points.isFinite && points > 0
            ? points
            : fallback,
        family: (direct['font']?.value ?? family).toString(),
        attributes: direct,
        inherited: inherited ?? const {},
      );
    }

    if (selection.isCollapsed) {
      yield span(selection.start, 0, editor.getSelectionStyle().attributes);
      return;
    }
    var offset = start;
    for (final run in line.children) {
      if (offset >= selection.end) return;
      final end = offset + run.length;
      if (run is q.QuillText && end > selection.start) {
        final from = offset.clamp(selection.start, selection.end);
        final to = end.clamp(selection.start, selection.end);
        if (to > from) yield span(from, to - from, run.style.attributes);
      }
      offset = end;
    }
    start += line.length;
    if (start >= selection.end) return;
    line = line.nextLine;
  }
}

const documentMarkKeys = ['bold', 'italic', 'underline', 'strike'];

/// The toolbar shows a blank size or family for a mixed selection.
class DocumentRunSummary {
  double? points;
  String? family;
  final enabled = <String>{};
  DocumentRunSummary(q.QuillController editor) {
    bool first = true;
    for (final run in _selectedRuns(editor, editor.selection)) {
      if (first) {
        points = run.points;
        family = run.family;
        enabled.addAll(documentMarkKeys);
        first = false;
      }
      if (points != run.points) points = null;
      if (family != run.family) family = null;
      enabled.removeWhere((key) {
        final direct = run.attributes[key]?.value;
        if (direct is bool) return !direct;
        if (key == 'underline') {
          return run.inherited['u'] == null || run.inherited['u'] == 'none';
        }
        return run.inherited[key] != true;
      });
      if (points == null && family == null && enabled.isEmpty) break;
    }
  }
}

void _editRuns(
  q.QuillController editor,
  TextSelection range,
  String key,
  Object? Function(_TextSpan) compute,
) {
  final changes = Delta();
  var offset = 0;
  for (final run in _selectedRuns(editor, range)) {
    final value = compute(run);
    if (run.attributes[key]?.value == value && !range.isCollapsed) continue;
    if (range.isCollapsed) {
      editor.formatSelection(q.Attribute.fromKeyValue(key, value)!);
      return;
    }
    if (run.start > offset) changes.retain(run.start - offset);
    changes.retain(run.length, {key: value});
    offset = run.start + run.length;
  }
  if (changes.isNotEmpty) {
    editor.compose(changes, editor.selection, q.ChangeSource.local);
  }
}

void applyRunProperty(
  q.QuillController editor,
  String key,
  Object? value, {
  TextSelection? target,
}) {
  _editRuns(editor, target ?? editor.selection, key, (_) => value);
}

void adjustFontSize(
  q.QuillController editor, {
  required bool grow,
  bool single = false,
}) {
  _editRuns(editor, editor.selection, 'size', (run) {
    final next = stepFontSize(run.points, grow: grow, single: single);
    return next == run.points ? run.attributes['size']?.value : next;
  });
}
