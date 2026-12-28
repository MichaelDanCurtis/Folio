import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:folio_native/src/document_codec.dart';
import 'package:folio_native/src/document_fields.dart';
import 'package:folio_native/src/document_lists.dart';
import 'package:folio_native/src/document_page_index.dart';
import 'package:folio_native/src/document_page_layout.dart';
import 'document_page_layout_test.dart'
    show geometry, paragraph, section, snapshot;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  DocumentPageIndex indexOf(Map preview) =>
      DocumentPageIndex.build(preview, preview['document'] as Map);

  test(
    'absolute page positions include blank pages, even if numbering restarts',
    () {
      final input = snapshot(
        [paragraph('One'), paragraph('Two')],
        [
          section(0, 0),
          section(1, 1, page: geometry(start: 'oddPage'), start: 1),
        ],
      );
      final index = indexOf(input);
      expect(index.starts, [0, null, 4]);
      expect(index.pageAt(-1), isNull);
      expect(index.pageAt(0), 1);
      expect(index.pageAt(3), 1);
      expect(index.pageAt(4), 3);
      expect(index.pageAt(7), 3);
      expect(index.converged, isTrue);
      expect(() => index.starts[0] = 1, throwsUnsupportedError);
    },
  );

  test(
    'a rich split paragraph uses UTF-16 offsets and excludes generated marks',
    () {
      final p = jsonDecode(jsonEncode(paragraph(''))) as Map;
      p['attrs']['numbering'] = {
        'numId': '6',
        'level': 0,
        'levels': defaultListLevels(start: 12),
      };
      p['content'] = [
        {'type': 'text', 'text': '📅 '},
        {...newPageField('PAGE'), 'text': '112'},
        {'type': 'text', 'text': ' report'},
        for (var i = 0; i < 48; i++) ...[
          {'type': 'hardBreak'},
          {'type': 'text', 'text': 'Line ${i.toString().padLeft(2, '0')}'},
        ],
      ];
      final input = snapshot(
        [p, paragraph('Done')],
        [section(0, 1, start: 112)],
      );
      final original = jsonEncode(input);
      final layout = DocumentPageLayout.build(input);
      addTearDown(layout.dispose);
      final doc = input['document'] as Map;
      final index = DocumentPageIndex.fromLayout(layout, doc, doc);
      final delta = documentToDelta(doc);
      expect(index.length, greaterThan(3));
      expect(index.starts.first, 0);
      for (var page = 1; page < index.length; page++) {
        final start = index.starts[page]!;
        expect(index.pageAt(start - 1), page);
        expect(index.pageAt(start), page + 1);
        final line = layout.pages[page].visibleText.trim().split('\n').first;
        expect(line, anyOf(startsWith('Line '), 'Done'));
        final selected = deltaToDocument(
          delta.slice(start, start + line.length),
        );
        expect(nodeText(selected), line, reason: 'Page ${page + 1}');
      }
      expect(jsonEncode(input), original);
    },
  );

  test(
    'a split table has one editor anchor, followed by the next paragraph',
    () {
      final table = {
        'type': 'table',
        'content': [
          {
            'type': 'tableRow',
            'content': [
              {
                'type': 'tableCell',
                'content': List.generate(28, (i) => paragraph('Entry $i')),
              },
            ],
          },
        ],
      };
      final input = snapshot(
        [
          table,
          paragraph('Done', properties: {'pageBreakBefore': true}),
        ],
        [section(0, 1)],
      );
      final index = indexOf(input);
      expect(index.length, greaterThan(2));
      expect(index.starts.first, 0);
      expect(index.starts.last, 2);
      expect(index.starts.skip(1).take(index.length - 2), everyElement(isNull));
      expect(index.pageAt(1), 1);
      expect(index.pageAt(2), index.length);
    },
  );

  test(
    'expanded projections cannot move the caret into unrelated editor content',
    () {
      final input = snapshot(
        [paragraph('One'), paragraph('Two')],
        [section(0, 1)],
      );
      final index = DocumentPageIndex.build(input, {
        'type': 'doc',
        'content': [paragraph('First')],
      });
      expect(index.length, 1);
      expect(index.starts, [null]);
      expect(index.pageAt(1), isNull);
    },
  );
}
