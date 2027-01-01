// Development examples are deliberately visible. Never mix these into an
// independent acceptance set or treat the counts as release certification.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart' as q;
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_native/src/core.dart';
import 'package:folio_native/src/proofreading.dart';

class _Passage {
  _Passage.clean(this.text)
    : category = 'clean',
      rule = 'clean',
      start = -1,
      end = -1,
      fixed = text;

  _Passage.marked(this.category, this.rule, String marked, String correction) {
    final target = RegExp(r'\[([^\[\]]+)\]').allMatches(marked).single;
    text = marked.replaceRange(target.start, target.end, target[1]!);
    fixed = marked.replaceRange(target.start, target.end, correction);
    start = target.start;
    end = start + target[1]!.length;
    if (text == fixed || text.contains('\n')) throw FormatException(marked);
  }

  final String category, rule;
  late final String text, fixed;
  late final int start, end;
}

Map<String, dynamic> _rate(int hits, int total) {
  if (total == 0) {
    return {'hits': hits, 'total': total, 'rate': null, 'wilson95': null};
  }
  final p = hits / total;
  const z = 1.959963984540054;
  final scale = 1 + z * z / total;
  final center = (p + z * z / (2 * total)) / scale;
  final half =
      z * math.sqrt(p * (1 - p) / total + z * z / (4 * total * total)) / scale;
  double trim(double v) => double.parse(v.clamp(0, 1).toStringAsFixed(4));
  return {
    'hits': hits,
    'total': total,
    'rate': trim(p),
    'wilson95': [trim(center - half), trim(center + half)],
  };
}

class _Scores {
  int targets = 0, hits = 0, flags = 0, topThree = 0;
  final Map<String, List<int>> byRule = {};
  void count(_Passage passage, String category, List<WritingIssue> issues) {
    flags += issues.length;
    if (passage.category != category) return;
    targets++;
    final rule = byRule.putIfAbsent(passage.rule, () => [0, 0]);
    rule[1]++;
    final matching = issues.where(
      (v) => v.start < passage.end && v.end > passage.start,
    );
    if (matching.isEmpty) return;
    hits++;
    rule[0]++;
    if (matching.any(
      (issue) => issue.suggestions
          .take(3)
          .any(
            (s) =>
                passage.text.replaceRange(issue.start, issue.end, s) ==
                passage.fixed,
          ),
    )) {
      topThree++;
    }
  }

  Map<String, dynamic> report() => {
    'flagPrecision': _rate(hits, flags),
    'flagRecall': _rate(hits, targets),
    'correctionRecallAt3': _rate(topThree, targets),
    'flagRecallByGroup': {
      for (final entry in byRule.entries)
        entry.key: _rate(entry.value[0], entry.value[1]),
    },
  };
}

Future<Map<String, dynamic>> _measure(
  CoreBridge core,
  String language,
  List<_Passage> items,
) async {
  final spelling = _Scores(), grammar = _Scores();
  final text = items.map((v) => v.text).join('\n');
  final document = q.Document()..insert(0, text);
  final editor = q.QuillController(
    document: document,
    selection: const TextSelection.collapsed(offset: 0),
  );
  final settings = ProofreadingSettings();
  await settings.update(language: language);
  final diagnostics = <Map>[];
  final started = Stopwatch()..start();
  final engine = <String>{};
  final proof = ProofreadingController(
    editor,
    sharedSettings: settings,
    check: (request) async {
      final result = await core.call(request);
      engine.add(result['engine'] as String);
      return result;
    },
  );
  try {
    final first = items.first;
    editor.formatText(first.start, first.end - first.start, q.Attribute.bold);
    await proof.checkNow();
    expect(proof.error, isNull);
    expect(proof.partial, isFalse);
    expect(proof.isCurrent(), isTrue);
    expect(editor.document.toPlainText(), '$text\n');
    expect(proof.language, language);
    var offset = 0, counted = 0, clean = 0, cleanFlagged = 0;
    for (final item in items) {
      final issues = <WritingIssue>[];
      final limit = offset + item.text.length;
      for (final issue in proof.issues.where(
        (v) => v.start >= offset && v.start < limit,
      )) {
        expect(issue.end, lessThanOrEqualTo(limit));
        expect(text.substring(issue.start, issue.end), issue.text);
        issues.add(
          WritingIssue({
            'start': issue.start - offset,
            'end': issue.end - offset,
            'text': issue.text,
            'category': issue.category,
            'message': issue.message,
            'suggestions': issue.suggestions,
          }),
        );
      }
      counted += issues.length;
      if (item.category == 'clean') {
        clean++;
        if (issues.isNotEmpty) cleanFlagged++;
      }
      spelling.count(
        item,
        'spelling',
        issues.where((v) => v.category == 'spelling').toList(),
      );
      grammar.count(
        item,
        'grammar',
        issues.where((v) => v.category == 'grammar').toList(),
      );
      if (item.category != 'clean' || issues.isNotEmpty) {
        diagnostics.add({
          'text': item.text,
          'expected': item.fixed,
          'category': item.category,
          'group': item.rule,
          'issues': [
            for (final issue in issues)
              {
                'category': issue.category,
                'start': issue.start,
                'end': issue.end,
                'text': issue.text,
                'why': issue.message,
                'suggestions': issue.suggestions,
              },
          ],
        });
      }
      offset = limit + 1;
    }
    expect(counted, proof.issues.length);
    return {
      'language': language,
      'engine': engine.single,
      'passages': items.length,
      'elapsedMs': started.elapsedMilliseconds,
      'spelling': spelling.report(),
      'grammar': grammar.report(),
      'cleanFlagged': _rate(cleanFlagged, clean),
      'diagnostics': diagnostics,
    };
  } finally {
    proof.dispose();
    editor.dispose();
    settings.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(CoreBridge.initialize);
  test(
    'One error gets at most one hit and only exact fixes count in top three',
    () {
      final item = _Passage.marked(
        'spelling',
        'spelling',
        '😀 We [recieved] it.',
        'received',
      );
      final issue = WritingIssue({
        'start': item.start,
        'end': item.end,
        'text': 'recieved',
        'category': 'spelling',
        'message': 'Check spelling.',
        'suggestions': ['a', 'b', 'c', 'received'],
      });
      final scores = _Scores()..count(item, 'spelling', [issue, issue]);
      expect(scores.hits, 1);
      expect(scores.flags, 2);
      expect(scores.topThree, 0);
      expect(_rate(1, 2)['wilson95'], [0.0945, 0.9055]);
      expect(_rate(0, 0)['rate'], isNull);
      issue.suggestions.insert(0, 'received');
      scores.count(item, 'spelling', [issue]);
      expect(scores.topThree, 1);
      expect(item.text.substring(item.start, item.end), 'recieved');
    },
  );
  test(
    'Local spelling and grammar cover the development examples without incomplete scans',
    () async {
      final source =
          jsonDecode(
                File(
                  'test/fixtures/proofreading-development.json',
                ).readAsStringSync(),
              )
              as Map;
      final errors = [
        for (final pair in source['spelling'])
          _Passage.marked('spelling', 'spelling', pair[0], pair[1]),
        for (final triple in source['grammar'])
          _Passage.marked('grammar', triple[0], triple[1], triple[2]),
      ];
      final core = CoreBridge();
      final reports = <Map>[];
      for (final language in proofreadingLanguages.keys) {
        final items = [
          ...errors,
          for (final item in errors) _Passage.clean(item.fixed),
          for (final text in source['clean']) _Passage.clean(text),
          for (final text in source['dialect'][language]) _Passage.clean(text),
        ];
        expect(items.map((e) => e.text).toSet(), hasLength(items.length));
        final report = await _measure(core, language, items);
        reports.add(report);
        // Regression floors for these public examples only. The independent
        // accuracy target and sample size are specified in the roadmap.
        expect(
          report['spelling']['correctionRecallAt3']['hits'],
          greaterThanOrEqualTo(39),
          reason: language,
        );
        expect(
          report['grammar']['flagRecall']['hits'],
          greaterThanOrEqualTo(22),
          reason: language,
        );
        expect(report['cleanFlagged']['hits'], 0, reason: language);
        stdout.writeln(
          '$language top3 ${report['spelling']['correctionRecallAt3']['hits']} grammar ${report['grammar']['flagRecall']['hits']} clean flagged ${report['cleanFlagged']['hits']}',
        );
      }
      final output = Platform.environment['FOLIO_PROOF_REPORT'];
      if (output != null) {
        File(output).createSync(exclusive: true);
        File(output).writeAsStringSync(
          const JsonEncoder.withIndent(
            '  ',
          ).convert({'set': 'development', 'reports': reports}),
        );
      }
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
