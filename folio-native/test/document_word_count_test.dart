import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_native/src/document_codec.dart';
import 'package:folio_native/src/document_word_count.dart';

void main() {
  test('counts match Word', () {
    final stats = TextStatistics.of([
      'Two  words\tand a tab',
      '',
      'Line\nbreak ￼',
    ]);
    expect(stats.words, 7);
    expect(stats.characters, 'Twowordsandatab'.length + 'Linebreak'.length);
    expect(
      stats.charactersWithSpaces,
      'Two  words\tand a tab'.length + 'Linebreak '.length,
    );
    expect(stats.paragraphs, 2);
    expect(TextStatistics.of(['👍🏽 ok']).characters, 3);
  });

  test(
    'selection slices text, embedded tables and manual breaks in either direction',
    () {
      Map text(String value) => {'type': 'text', 'text': value};
      Map para(List content) => {'type': 'paragraph', 'content': content};
      final doc = {
        'type': 'doc',
        'content': [
          para([
            text('📅 plan'),
            {'type': 'hardBreak'},
            text('ends'),
          ]),
          {
            'type': 'table',
            'content': [
              {
                'type': 'tableRow',
                'content': [
                  {
                    'type': 'tableCell',
                    'content': [
                      para([text('First cell')]),
                      para([text('Line')]),
                    ],
                  },
                  {
                    'type': 'tableCell',
                    'content': [
                      para([
                        text('Neigh'),
                        {
                          ...text('bor'),
                          'marks': [
                            {'type': 'bold'},
                          ],
                        },
                      ]),
                    ],
                  },
                ],
              },
            ],
          },
          para([
            text('Page '),
            {
              'type': 'pageField',
              'text': '114',
              'attrs': {'kind': 'PAGE'},
            },
          ]),
        ],
      };
      final delta = documentToDelta(doc);
      expect(documentWordCount(doc), 9);
      expect(documentParagraphs(doc), [
        '📅 plan\nends',
        'First cell',
        'Line',
        'Neighbor',
        'Page 114',
      ]);
      final table = selectedParagraphs(
        delta,
        const TextSelection(baseOffset: 14, extentOffset: 13),
      );
      expect(table, ['First cell', 'Line', 'Neighbor']);
      final part = selectedParagraphs(
        delta,
        const TextSelection(baseOffset: 3, extentOffset: 14),
      );
      expect(part, ['plan\nends', 'First cell', 'Line', 'Neighbor']);
      final stats = TextStatistics.of(part!);
      expect(stats.words, 6);
      expect(stats.paragraphs, 4);
      expect(
        selectedParagraphs(
          delta,
          const TextSelection(baseOffset: 20, extentOffset: 21),
        ),
        ['114'],
      );
      expect(
        selectedParagraphs(delta, const TextSelection.collapsed(offset: 4)),
        isNull,
      );
      expect(
        selectedParagraphs(
          delta,
          const TextSelection(baseOffset: 2, extentOffset: 90),
        ),
        isNull,
      );
    },
  );

  test(
    'body and box paragraphs count once. Line breaks are not paragraph breaks',
    () {
      final doc = {
        'type': 'doc',
        'content': [
          {
            'type': 'officeBlock',
            'attrs': {
              'bodyParagraphs': ['Before after'],
              'textBoxParagraphs': ['Box\ntext'],
            },
            'content': [
              {
                'type': 'paragraph',
                'content': [
                  {'type': 'text', 'text': 'Before Box text after'},
                ],
              },
            ],
          },
          {
            'type': 'officeBlock',
            'content': [
              {
                'type': 'paragraph',
                'content': [
                  {'type': 'text', 'text': 'Read-only text'},
                ],
              },
            ],
          },
        ],
      };
      final body = documentParagraphs(doc);
      expect(body, ['Before after', 'Read-only text']);
      expect(documentWordCount(doc), 4);
      final notes = notesParagraphs({
        'textBoxes': ['Box\ntext'],
        'footnotes': ['One\nTwo'],
      });
      final stats = TextStatistics.of([...body, ...notes]);
      expect(stats.paragraphs, 5);
      expect(stats.words, 8);
    },
  );

  test('notes are counted by paragraph', () {
    expect(
      notesParagraphs({
        'footnotes': ['One\nTwo'],
        'endnotes': ['End'],
        'textBoxes': ['Box'],
      }),
      ['Box', 'One', 'Two', 'End'],
    );
  });

  testWidgets('the checkbox adds text boxes and notes', (t) async {
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => const DocumentWordCountDialog(
                document: ['Body text here'],
                notes: ['A footnote'],
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    String value(String key) => t.widget<Text>(find.byKey(Key(key))).data!;
    expect(value('word-count-words'), '5');
    expect(value('word-count-paragraphs'), '2');
    expect(value('word-count-pages'), 'Unavailable');
    await t.tap(find.byKey(const Key('word-count-include-notes')));
    await t.pump();
    expect(value('word-count-words'), '3');
    expect(value('word-count-characters-spaces'), '14');
  });

  testWidgets('a selection is counted without pages or lines', (t) async {
    await t.pumpWidget(
      const MaterialApp(
        home: DocumentWordCountDialog(
          document: ['Ignored body'],
          notes: ['Ignored note'],
          selection: ['One two', 'three'],
        ),
      ),
    );
    expect(find.text('Selection'), findsOneWidget);
    expect(find.byKey(const Key('word-count-pages')), findsNothing);
    expect(t.widget<Text>(find.byKey(const Key('word-count-words'))).data, '3');
  });
}
