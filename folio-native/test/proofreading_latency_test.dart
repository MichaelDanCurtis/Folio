// Reproducible local timing probe. Measures controller notifications and the
// accepted rich-text edit, independently of window composition or disk I/O.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart' as q;
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_native/src/core.dart';
import 'package:folio_native/src/document_codec.dart';
import 'package:folio_native/src/proofreading.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(CoreBridge.initialize);
  test(
    'proofing the current paragraph of a 120-paragraph report',
    () async {
      final core = CoreBridge();
      final document = q.Document()
        ..insert(
          0,
          [
            for (var i = 1; i <= 119; i++)
              'In month $i we reviewed the operating budget and compared sales with the forecast.',
            'We received a letter.',
          ].join('\n'),
        );
      final offset = document.toPlainText().lastIndexOf('received');
      final editor = q.QuillController(
        document: document,
        selection: TextSelection.collapsed(offset: offset),
      );
      final controller = ProofreadingController(editor, check: core.call);
      addTearDown(() {
        controller.dispose();
        editor.dispose();
      });
      final delays = <int>[], apply = <int>[];
      for (var i = 0; i <= 20; i++) {
        final first = Completer<WritingIssue>();
        final done = Completer<void>();
        void changed() {
          final current = controller.issues.where(
            (issue) =>
                issue.start == offset && issue.suggestions.contains('received'),
          );
          if (!first.isCompleted && current.isNotEmpty) {
            first.complete(current.first);
          }
          if (!controller.busy && !done.isCompleted) done.complete();
        }

        controller.addListener(changed);
        final watch = Stopwatch()..start();
        final addition = 'recieved a letter on day ${i + 1}.';
        editor.replaceText(
          offset,
          editor.document.length - offset - 1,
          addition,
          TextSelection.collapsed(offset: offset + addition.length),
        );
        final issue = await first.future.timeout(const Duration(seconds: 20));
        delays.add(watch.elapsedMicroseconds);
        await done.future;
        controller.removeListener(changed);
        watch.reset();
        final updated = applyWritingEdits(editor, [
          {
            'start': issue.start,
            'end': issue.end,
            'expectedText': issue.text,
            'replacement': 'received',
          },
        ]);
        apply.add(watch.elapsedMicroseconds);
        expect(
          nodeText(updated),
          contains('We received a letter on day ${i + 1}.'),
        );
      }
      double p95(List<int> values) {
        final samples = values.skip(1).toList()..sort();
        return samples[(samples.length * .95).ceil() - 1] / 1000;
      }

      final report = {
        'paragraphs': 120,
        'warmRuns': 20,
        'firstCheckMs': delays.first / 1000,
        'readyP95Ms': p95(delays),
        'prepareCorrectionP95Ms': p95(apply),
        'readyUs': delays,
        'prepareCorrectionUs': apply,
      };
      final path = Platform.environment['FOLIO_PROOF_TIMINGS'];
      if (path != null) File(path).writeAsStringSync(jsonEncode(report));
      stdout.writeln(jsonEncode(report));
    },
    skip: Platform.environment['FOLIO_PERF'] != '1',
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
