import 'dart:async';
import 'dart:convert';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as q;
import 'document_codec.dart';
import 'proofreading_settings.dart';
export 'proofreading_settings.dart';

class WritingIssue {
  final int start, end;
  final String text, category, message;
  final List<String> suggestions;
  WritingIssue(Map data, [int offset = 0])
    : start = (data['start'] as int) + offset,
      end = (data['end'] as int) + offset,
      text = data['text'] as String,
      category = data['category'] as String,
      message = data['message'] as String,
      suggestions = List<String>.from(data['suggestions']);
  String get key => '$start:$end:$text:$message';
  Color get color => category == 'spelling'
      ? const Color(0xffc4314b)
      : category == 'grammar'
      ? const Color(0xff185abd)
      : const Color(0xff8764b8);
}

/// Ephemeral decoration only. Diagnostics never enter document formatting or exports.
class ProofreadingController extends ChangeNotifier {
  final q.QuillController editor;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic>) check;
  final ProofreadingSettings settings;
  final bool _ownsSettings;
  final _cache = <(String, String), Map<String, dynamic>>{};
  final _ignored = <String>{};
  Set<String> get words => settings.words;
  String get language => settings.language;
  bool get enabled => settings.enabled;
  bool get grammar => settings.grammar;
  bool get style => settings.style;
  String? get settingsError => settings.error;
  List<WritingIssue> issues = [];
  String _signature = '', checkedText = '';
  String? error;
  bool busy = false, partial = false;
  bool _disposed = false;
  ({int generation, Completer<void> finished})? _running;
  static const _scanLimit = 100000;
  int _generation = 0;
  int? _extraParagraph;

  int? _paragraphBeyondLimit() {
    if (editor.document.length <= _scanLimit) return null;
    final text = editor.document.toPlainText();
    final caret = editor.selection.extentOffset.clamp(0, text.length);
    final end = text.indexOf('\n', caret);
    if ((end < 0 ? text.length : end) <= _scanLimit) return null;
    return caret == 0 ? 0 : text.lastIndexOf('\n', caret - 1) + 1;
  }

  Timer? _timer;
  ProofreadingController(
    this.editor, {
    required this.check,
    String? settingsPath,
    ProofreadingSettings? sharedSettings,
  }) : assert(settingsPath == null || sharedSettings == null),
       settings = sharedSettings ?? ProofreadingSettings(settingsPath),
       _ownsSettings = sharedSettings == null {
    editor.addListener(_changed);
    settings.addListener(_settingsChanged);
    if (settings.loaded) _settingsChanged();
  }

  void _settingsChanged() => _changed(force: true);

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _changed({bool force = false}) {
    if (_disposed) return;
    final signature = jsonEncode(editor.document.toDelta().toJson());
    final sameText = !force && signature == _signature;
    final extra = _paragraphBeyondLimit();
    // Moving into an unchecked paragraph should not require typing an edit.
    if (sameText && (extra == null || extra == _extraParagraph)) return;
    _extraParagraph = extra;
    _signature = signature;
    _generation++;
    _timer?.cancel();
    issues = [];
    if (!sameText) _ignored.clear();
    checkedText = '';
    error = null;
    busy = enabled && settings.loaded;
    _notify();
    if (busy) {
      _timer = Timer(
        const Duration(milliseconds: 175),
        () => unawaited(checkNow()),
      );
    }
  }

  Future<void> configure({
    String? language,
    bool? enabled,
    bool? grammar,
    bool? style,
  }) => settings.update(
    language: language,
    enabled: enabled,
    grammar: grammar,
    style: style,
  );

  Future<void> flushSettings() => settings.flush();

  Future<void> learn(String word) => settings.update(learn: word);

  Future<void> forget(String word) => settings.update(forget: word);

  // A recheck may create equivalent diagnostics. Revalidate the target
  // and the chosen suggestion against this editor's current result.
  bool includes(WritingIssue issue, {String? replacement}) =>
      !_disposed &&
      enabled &&
      isCurrent() &&
      issues.any(
        (candidate) =>
            candidate.key == issue.key &&
            candidate.category == issue.category &&
            (replacement == null ||
                candidate.suggestions.contains(replacement)),
      );

  WritingIssue? atSelection(
    TextSelection selection, {
    bool includeEnd = false,
  }) {
    if (!selection.isValid) return null;
    if (selection.isCollapsed) {
      return issues
          .where(
            (issue) =>
                issue.start <= selection.start &&
                (selection.start < issue.end ||
                    includeEnd && selection.start == issue.end),
          )
          .firstOrNull;
    }
    final matches = issues
        .where(
          (issue) => selection.start < issue.end && selection.end > issue.start,
        )
        .take(2)
        .toList();
    // A broad selection can span many misspellings. Show the review panel
    // command rather than offering an ambiguous stack of replacement words.
    return matches.length == 1 ? matches.single : null;
  }

  void ignore(WritingIssue issue) {
    _ignored.add(issue.key);
    issues.removeWhere((i) => i.key == issue.key);
    _notify();
  }

  bool isCurrent() =>
      checkedText == editor.document.toPlainText() &&
      _signature == jsonEncode(editor.document.toDelta().toJson());

  /// Mask code, links, embedded objects and URLs without changing UTF-16 offsets.
  static String checkableText(q.Document document) {
    final out = StringBuffer();
    final codeLines = <int>[];
    for (final op in document.toDelta().toList()) {
      final value = op.data;
      if (value is! String) {
        out.write(' ');
        continue;
      }
      final attrs = op.attributes ?? {};
      if (attrs.containsKey('code-block')) {
        for (var i = 0; i < value.length; i++) {
          if (value[i] == '\n') codeLines.add(out.length + i);
        }
      }
      out.write(
        attrs.containsKey('code') ||
                attrs.containsKey('code-block') ||
                attrs.containsKey('link')
            ? value.replaceAll(RegExp(r'[^\n]'), ' ')
            : value,
      );
    }
    var masked = out.toString();
    final filtered = StringBuffer();
    var copied = 0;
    for (final end in codeLines) {
      final start = end == 0 ? 0 : masked.lastIndexOf('\n', end - 1) + 1;
      filtered.write(masked.substring(copied, start));
      filtered.write(' ' * (end - start));
      copied = end;
    }
    if (codeLines.isNotEmpty) {
      filtered.write(masked.substring(copied));
      masked = filtered.toString();
    }
    // Try an email only at the beginning of a possible local part. Retrying
    // at every character made a long unbroken word block the UI for seconds.
    return masked.replaceAllMapped(
      RegExp(
        r'https?://\S+|www\.\S+|(?<![\w.+-])[\w.+-]+@[\w.-]+\.[A-Za-z]{2,}',
      ),
      (m) => ' ' * m.group(0)!.length,
    );
  }

  Future<void> checkNow() async {
    if (!settings.loaded) await settings.flush();
    final generation = _generation;
    // Explicit correction requests must wait for the right document version.
    // Share work for the same text. If an older check is still finishing,
    // only the first waiter starts a new check for the current edit.
    while (!_disposed && enabled && generation == _generation) {
      _timer?.cancel();
      final pending = _running;
      if (pending != null) {
        await pending.finished.future;
        if (pending.generation == generation) return;
        continue;
      }
      final finished = Completer<void>();
      _running = (generation: generation, finished: finished);
      try {
        await _checkVersion(generation);
      } finally {
        _running = null;
        finished.complete();
      }
      return;
    }
  }

  Future<void> _checkVersion(int generation) async {
    final plain = editor.document.toPlainText();
    final masked = checkableText(editor.document);
    busy = true;
    partial = false;
    error = null;
    _notify();
    final found = <WritingIssue>[];
    final caret = editor.selection.extentOffset.clamp(0, masked.length);
    final lines = <(int, String)>[];
    var offset = 0;
    (int, String)? current;
    for (final paragraph in masked.split('\n')) {
      final end = offset + paragraph.length;
      final active = caret >= offset && caret <= end;
      if (paragraph.trim().isNotEmpty) {
        if (paragraph.length > 12000 || (!active && end > _scanLimit)) {
          partial = true;
        } else if (active) {
          current = (offset, paragraph);
        } else {
          lines.add((offset, paragraph));
        }
      }
      offset = end + 1;
    }
    // Prioritize the caret even past the automatic scan limit. Never make an
    // edit at the end of a report wait for unrelated paragraphs to return.
    if (current != null) lines.insert(0, current);
    bool stale() => _disposed || generation != _generation;
    void publish() {
      if (stale()) return;
      issues = found.where((issue) => !_ignored.contains(issue.key)).toList()
        ..sort((a, b) => a.start.compareTo(b.start));
      checkedText = plain;
    }

    try {
      for (final (offset, paragraph) in lines) {
        if (stale()) return;
        final key = (language, paragraph);
        var result = _cache.remove(key);
        if (result == null) {
          result = await check({
            'op': 'proofread',
            'text': paragraph,
            'language': language,
          });
          if (stale()) return;
          if (_cache.length >= 300) _cache.remove(_cache.keys.first);
        }
        _cache[key] = result;
        partial = partial || result['truncated'] == true;
        for (final data in result['issues'] as List) {
          final issue = WritingIssue(data as Map, offset);
          if (issue.start < offset ||
              issue.end <= issue.start ||
              issue.end > offset + paragraph.length ||
              plain.substring(issue.start, issue.end) != issue.text) {
            continue;
          }
          if (issue.category == 'spelling' &&
              words.contains(issue.text.toLowerCase())) {
            continue;
          }
          if (issue.category == 'grammar' && !grammar) continue;
          if (issue.category == 'style' && !style) continue;
          found.add(issue);
        }
        if (current?.$1 == offset && found.isNotEmpty && lines.length > 1) {
          publish();
          _notify();
        }
      }
      publish();
    } catch (e) {
      if (!_disposed && generation == _generation) {
        error = 'Writing checks are unavailable: $e';
      }
    } finally {
      if (!_disposed) {
        if (generation == _generation) {
          busy = false;
          _notify();
        } else if (enabled) {
          // An edit may already have scheduled a debounce while this request
          // was in flight. Do not orphan that timer when scheduling the retry.
          _timer?.cancel();
          _timer = Timer(
            const Duration(milliseconds: 100),
            () => unawaited(checkNow()),
          );
        }
      }
    }
  }

  InlineSpan spanBuilder(
    BuildContext context,
    q.Node node,
    int offset,
    String text,
    TextStyle? style,
    GestureRecognizer? recognizer,
  ) {
    final start = node.documentOffset + offset;
    // Diagnostics are ordered and non-overlapping. Search only the visible run.
    var low = 0, high = issues.length;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (issues[mid].end <= start) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    final matching = <WritingIssue>[];
    for (
      var i = low;
      i < issues.length && issues[i].start < start + text.length;
      i++
    ) {
      matching.add(issues[i]);
    }
    if (matching.isEmpty) {
      return TextSpan(text: text, style: style, recognizer: recognizer);
    }
    final spans = <InlineSpan>[];
    var cursor = 0;
    for (final issue in matching) {
      final a = (issue.start - start).clamp(cursor, text.length);
      final b = (issue.end - start).clamp(a, text.length);
      if (a > cursor) {
        spans.add(
          TextSpan(text: text.substring(cursor, a), recognizer: recognizer),
        );
      }
      spans.add(
        TextSpan(
          text: text.substring(a, b),
          recognizer: recognizer,
          style: TextStyle(
            decoration: TextDecoration.combine([
              if (style?.decoration != null) style!.decoration!,
              TextDecoration.underline,
            ]),
            decorationStyle: TextDecorationStyle.wavy,
            decorationColor: issue.color,
            decorationThickness: 1.3,
          ),
        ),
      );
      cursor = b;
    }
    if (cursor < text.length) {
      spans.add(TextSpan(text: text.substring(cursor), recognizer: recognizer));
    }
    return TextSpan(style: style, children: spans);
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _timer?.cancel();
    editor.removeListener(_changed);
    settings.removeListener(_settingsChanged);
    if (_ownsSettings) settings.dispose();
    super.dispose();
  }
}

/// Text edits are validated together before a copy is changed; original document
/// and its formatting remain untouched until the caller commits the result.
Map<String, dynamic> applyWritingEdits(
  q.QuillController editor,
  List<Map<String, dynamic>> edits,
) {
  if (edits.isEmpty || edits.length > 200) {
    throw StateError('Provide between 1 and 200 corrections.');
  }
  final text = editor.document.toPlainText();
  final checkable = ProofreadingController.checkableText(editor.document);
  final sorted = [...edits]
    ..sort((a, b) => (a['start'] as int).compareTo(b['start'] as int));
  var previousEnd = -1;
  bool boundary(int index) =>
      index <= 0 ||
      index >= text.length ||
      !(text.codeUnitAt(index) >= 0xdc00 && text.codeUnitAt(index) <= 0xdfff);
  for (final edit in sorted) {
    final start = edit['start'] as int, end = edit['end'] as int;
    final expected = edit['expectedText'] as String,
        replacement = edit['replacement'] as String;
    if (start < 0 ||
        end <= start ||
        end >= text.length ||
        start < previousEnd ||
        !boundary(start) ||
        !boundary(end) ||
        text.substring(start, end) != expected ||
        checkable.substring(start, end) != expected ||
        expected.contains(RegExp('[\n\uFFFC]')) ||
        replacement.contains(RegExp('[\r\n\uFFFC]')) ||
        replacement.length > 12000) {
      throw StateError(
        'This correction no longer matches the document, overlaps another edit, or crosses a paragraph. Check again.',
      );
    }
    previousEnd = end;
  }
  final copy = q.QuillController(
    document: q.Document.fromDelta(editor.document.toDelta()),
    selection: const TextSelection.collapsed(offset: 0),
  );
  try {
    for (final edit in sorted.reversed) {
      // Keep matching prefix/suffix characters in their original rich-text runs.
      // For example "an letter" -> "a letter" only removes the extra "n".
      final before = (edit['expectedText'] as String).runes.toList();
      final after = (edit['replacement'] as String).runes.toList();
      var prefix = 0, suffix = 0;
      while (prefix < before.length &&
          prefix < after.length &&
          before[prefix] == after[prefix]) {
        prefix++;
      }
      while (suffix < before.length - prefix &&
          suffix < after.length - prefix &&
          before[before.length - 1 - suffix] ==
              after[after.length - 1 - suffix]) {
        suffix++;
      }
      final start =
          (edit['start'] as int) +
          String.fromCharCodes(before.take(prefix)).length;
      final remove = String.fromCharCodes(
        before.sublist(prefix, before.length - suffix),
      ).length;
      final insert = String.fromCharCodes(
        after.sublist(prefix, after.length - suffix),
      );
      copy.replaceText(start, remove, insert, null);
    }
    return deltaToDocument(copy.document.toDelta());
  } finally {
    copy.dispose();
  }
}

enum GrammarScope { passage, document }

// Compare complete numeric expressions, including currency, signs, grouped
// digits, date/time separators, accounting negatives, percentages and common
// citation forms. Run this on the containing paragraph too, so editing just
// the character *beside* a number cannot silently change its value.
final _protectedWritingText = RegExp(
  r'\[[^\[\]\r\n]{1,256}\]|\([^()\r\n]{0,100}\b[12]\d{3}[a-z]?\b[^()\r\n]{0,100}\)'
  r'|(?:\([ \t]*)?(?:[+−-][ \t]*)?(?:(?:\p{Sc}|USD|GBP|EUR|CAD|AUD|JPY|INR)[ \t]*)?'
  r'(?:[+−-][ \t]*)?(?:[.,]\p{Nd}+|\p{Nd}+(?:[.,:/‐–−\x27-]\p{Nd}+|[ \u00a0\u202f]\p{Nd}{3}(?!\p{Nd}))*)'
  r'(?:[eE][+−-]?\p{Nd}+)?(?:[ \t]*(?:[%‰]|\p{Sc}|USD|GBP|EUR|CAD|AUD|JPY|INR))?(?:[ \t]*\))?',
  unicode: true,
);

bool _sameProtectedText(String left, String right) {
  final a = _protectedWritingText.allMatches(left).iterator;
  final b = _protectedWritingText.allMatches(right).iterator;
  while (a.moveNext()) {
    if (!b.moveNext() || a.current.group(0) != b.current.group(0)) return false;
  }
  return !b.moveNext();
}

void _guardWritingFacts(String plain, List<Map<String, dynamic>> edits) {
  final ordered = [...edits]
    ..sort((a, b) => (a['start'] as int).compareTo(b['start'] as int));
  var lineStart = 0, lineEnd = -1, cursor = 0;
  final next = StringBuffer();
  void finish() {
    if (lineEnd < 0) return;
    next.write(plain.substring(cursor, lineEnd));
    if (!_sameProtectedText(
      plain.substring(lineStart, lineEnd),
      next.toString(),
    )) {
      throw StateError(
        'A correction would change a figure or citation. Leave it unchanged.',
      );
    }
    next.clear();
  }

  for (final edit in ordered) {
    final start = edit['start'] as int, end = edit['end'] as int;
    final expected = edit['expectedText'] as String,
        replacement = edit['replacement'] as String;
    if (start < cursor ||
        expected == replacement ||
        replacement.contains(RegExp(r'[\r\n\uFFFC]')) ||
        plain.substring(start, end) != expected) {
      throw StateError(
        'Use separate corrections on visible text in the reviewed passage.',
      );
    }
    if (!_sameProtectedText(expected, replacement)) {
      throw StateError(
        'A correction would change a figure or citation. Leave it unchanged.',
      );
    }
    if (start > lineEnd) {
      finish();
      lineStart = start == 0 ? 0 : plain.lastIndexOf('\n', start - 1) + 1;
      lineEnd = plain.indexOf('\n', start);
      if (lineEnd < 0) lineEnd = plain.length;
      cursor = lineStart;
    }
    next.write(plain.substring(cursor, start));
    next.write(replacement);
    cursor = end;
  }
  finish();
}

class WritingReviewSnapshot {
  final int revision;
  final String workspaceId, plain;
  final List<Map<String, dynamic>> blocks;
  final bool partial;
  WritingReviewSnapshot._(
    this.revision,
    this.workspaceId,
    this.plain,
    this.blocks,
    this.partial,
  );
  factory WritingReviewSnapshot.capture(
    q.QuillController editor,
    int revision,
    String workspaceId, {
    int? start,
    int? end,
  }) {
    final plain = editor.document.toPlainText();
    final checkable = ProofreadingController.checkableText(editor.document);
    final blocks = <Map<String, dynamic>>[];
    var offset = 0, total = 0;
    var partial = false;
    for (final paragraph in plain.split('\n')) {
      final a = offset.clamp(start ?? 0, end ?? plain.length);
      final b = (offset + paragraph.length).clamp(
        start ?? 0,
        end ?? plain.length,
      );
      if (a < b) {
        if (plain.substring(a, b).contains('\uFFFC')) {
          partial = true;
          offset += paragraph.length + 1;
          continue;
        }
        final text = checkable.substring(a, b);
        if (text != plain.substring(a, b)) partial = true;
        if (text.trim().isEmpty) {
          offset += paragraph.length + 1;
          continue;
        }
        if (total + text.length <= 60000 && text.length <= 12000) {
          blocks.add({'id': 'p$a', 'start': a, 'end': b, 'text': text});
          total += text.length;
        } else {
          partial = true;
        }
      }
      offset += paragraph.length + 1;
    }
    return WritingReviewSnapshot._(
      revision,
      workspaceId,
      plain,
      blocks,
      partial,
    );
  }
  Map<String, dynamic> grammarContext() => {
    'revision': revision,
    'proofreading': toJson(),
  };

  Map<String, dynamic> toJson() => {
    'blocks': blocks,
    'baseRevision': revision,
    'partial': partial,
    'instructions':
        'Use proofreadEdits with blockId, a unique exact expectedText inside that block, replacement and a brief explanation. Make small corrections. Preserve meaning, voice, names, figures and citations. Embedded objects, code and links are excluded.',
  };
  List<Map<String, dynamic>> resolve(
    q.QuillController editor,
    int currentRevision,
    String currentId,
    List<dynamic> edits,
  ) {
    if (currentRevision != revision ||
        currentId != workspaceId ||
        editor.document.toPlainText() != plain) {
      throw StateError(
        'The document changed after review. Read the workspace again.',
      );
    }
    if (edits.isEmpty || edits.length > 200) {
      throw StateError('Provide between 1 and 200 corrections.');
    }
    final resolved = edits.map((e) {
      final block = blocks.where((b) => b['id'] == e['blockId']).firstOrNull;
      final expected = e['expectedText'] as String;
      if (block == null || expected.isEmpty) {
        throw StateError('Unknown review paragraph or empty correction.');
      }
      final text = block['text'] as String;
      final index = text.indexOf(expected);
      if (index < 0 || text.indexOf(expected, index + 1) >= 0) {
        throw StateError(
          'Use an exact, unique phrase from the review paragraph.',
        );
      }
      return <String, dynamic>{
        'start': (block['start'] as int) + index,
        'end': (block['start'] as int) + index + expected.length,
        'expectedText': expected,
        'replacement': e['replacement'] as String,
      };
    }).toList();
    _guardWritingFacts(plain, resolved);
    return resolved;
  }
}
