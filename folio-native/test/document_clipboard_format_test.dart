import 'dart:convert';
import 'package:dart_quill_delta/dart_quill_delta.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_native/src/document_clipboard_format.dart';
import 'package:folio_native/src/document_codec.dart';
import 'package:folio_native/src/document_tables.dart';

void main() {
  test(
    'encode only selected public marks, including Unicode, and no hidden metadata',
    () {
      final selection = Delta()
        ..insert('Hello <&> 🧭', {
          'bold': true,
          'font': 'Times New Roman',
          'size': 13.5,
          'link': 'https://example.com/?a=1&b=2',
          'background': '#fff7aa',
          'color': '#123',
          'token': 'private',
        })
        ..insert('\n', {
          'header': 1,
          'align': 'center',
          'token': 'do not publish',
        })
        ..insert('Next', {
          'italic': true,
          'link': 'file:///private',
          'font': 'url(local)',
        });
      final result = encodeDocumentClipboard(selection);
      expect(result.keys, unorderedEquals(['text', 'html', 'runs']));
      final html = result['html'] as String;
      expect(result['text'], 'Hello <&> 🧭\nNext');
      expect(html, contains('<h1 style="text-align:center">'));
      expect(html, contains('Hello &lt;&amp;&gt; 🧭'));
      expect(html, contains('font-size:13.5pt'));
      for (final hidden in [
        'do not publish',
        'private',
        'url(local)',
        'file:',
        'token',
      ]) {
        expect(jsonEncode(result), isNot(contains(hidden)));
      }
      final copied = decodeDocumentHtml(html).toJson();
      expect(copied[0]['insert'], 'Hello <&> 🧭');
      expect(copied[0]['attributes'], {
        'bold': true,
        'font': 'Times New Roman',
        'size': 13.5,
        'link': 'https://example.com/?a=1&b=2',
        'color': '#112233',
        'wordShading': '#FFF7AA',
      });
      expect(copied[1], {
        'insert': '\n',
        'attributes': {'header': 1, 'align': 'center'},
      });
      expect(copied.last, {
        'insert': 'Next',
        'attributes': {'italic': true},
      });
    },
  );
  test(
    'Word HTML fragment ignores inactive content and maps size, lists and link safety',
    () {
      final copied = decodeDocumentHtml('''
      <head><title>outside</title></head><!--StartFragment-->
      <p class="MsoNormal"><span style="font-family:'Georgia',serif;font-size:16px;color:rgb(1, 64, 255);font-weight:700">Budget</span>
      <em>report</em><span style="display: none">private</span><img src="https://example.com/x">
      <script>hidden</script><style>h1{display:none}</style><a href="javascript:steal()">ok</a></p>
      <ul><li>Cash<li>Growth</ul><p align="right"><a href="mailto:finance@example.com">Write</a></p>
      <!--EndFragment--><div>outside</div>''');
      final ops = copied.toJson();
      expect(ops.first, {
        'insert': 'Budget',
        'attributes': {
          'font': 'Georgia',
          'bold': true,
          'size': 12,
          'color': '#0140FF',
        },
      });
      expect(ops.last['attributes'], {'align': 'right'});
      expect(
        ops.where((op) => op['attributes']?['list'] == 'bullet'),
        hasLength(2),
      );
      expect(
        ops.any(
          (op) => op['attributes']?['link'] == 'mailto:finance@example.com',
        ),
        isTrue,
      );
      expect(
        ops.map((op) => op['insert']).join(),
        'Budget report ok\nCash\nGrowth\nWrite\n',
      );
      expect(jsonEncode(ops), isNot(contains('javascript:')));
    },
  );
  test(
    'displayed workbook values are exported, without a private workbook reference',
    () {
      final data = encodeDocumentClipboard(
        Delta()
          ..insert({
            'folioNode': jsonEncode({
              'type': 'workbookBlock',
              'attrs': {
                'title': 'private',
                'sheetId': 'secret',
                'range': 'B5:C6',
              },
            }),
          })
          ..insert('\n'),
        displayWorkbook: (_) => 'A\t2\nB\t4',
      );
      expect(data['text'], 'A\t2\nB\t4\n');
      for (final hidden in ['workbookBlock', 'private', 'B5:C6', 'secret']) {
        expect(jsonEncode(data), isNot(contains(hidden)));
      }
    },
  );
  test(
    'HTML tables become editable document tables with rich paragraphs and new row IDs',
    () {
      const markup =
          '<table><tr><th>Label</th><th>Actual</th></tr>'
          '<tr><td><b>April</b></td><td>=2+3</td></tr></table>';
      final delta = decodeDocumentHtml(markup);
      final node = deltaToDocument(delta)['content'].single;
      final table = DocumentTable(node);
      expect(table.cells, hasLength(4));
      expect(table.cells.first.cell['type'], 'tableHeader');
      expect(table.cells[2].cell['content'][0]['content'][0]['marks'], [
        {'type': 'bold'},
      ]);
      expect(nodeText(table.cells.last.cell), '=2+3');
      final result = encodeDocumentClipboard(delta);
      expect(result['text'], 'Label\tActual\nApril\t=2+3\n');
      expect(result['html'], contains('<td>=2+3</td>'));
      expect(result['html'], isNot(contains('folio-row')));
      expect(
        jsonEncode(deltaToDocument(decodeDocumentHtml(markup))),
        isNot(jsonEncode(deltaToDocument(delta))),
      );
    },
  );
  test(
    'unsafe and oversized fragments stop before returning a partial table',
    () {
      for (final source in [
        '<p>${'x' * 2000000}</p>',
        '<div>${'<div>' * 66}text${'</div>' * 66}</div>',
        '<table><tr><td colspan=2>no</td></tr></table>',
        '<table><tr><td>1</td><td>2</td></tr><tr><td>3</td></tr></table>',
        '<table><tr><td><table><tr><td>1</td></tr></table></td></tr></table>',
        '<!--StartFragment-->broken',
      ]) {
        expect(() => decodeDocumentHtml(source), throwsFormatException);
      }
      expect(
        decodeDocumentHtml(
          '<iframe>hidden</iframe><script>no</script><img src="file:///bad">',
        ).isEmpty,
        isTrue,
      );
    },
  );
  test('HTML carries highlighter and shading as independent color layers', () {
    final selection = Delta()
      ..insert('Cost', {
        'wordShading': '#FFFF00',
        'background': '#00FFFF',
        'color': '#112233',
        'size': 450,
      })
      ..insert(' basis', {'wordShading': '#ABCDEF'});
    final data = encodeDocumentClipboard(selection);
    expect(decodeDocumentHtml(data['html']).toJson(), selection.toJson());
    expect(decodeClipboardRuns(data['runs']).toJson(), selection.toJson());
    final pasted = decodeDocumentHtml(
      '<mark>Green</mark><span style="background-color:#ff0">Field</span>',
    );
    expect(pasted.first.attributes, {'background': '#FFFF00'});
    expect(pasted.last.attributes, {'wordShading': '#FFFF00'});
  });

  test('RTF attributes are validated again, and sizes stay in points', () {
    final rich = decodeClipboardRuns([
      {
        'text': 'the\r\n',
        'align': 'center',
        'size': 13,
        'font': 'Arial',
        'token': 'hidden',
        'bold': true,
      },
      {
        'text': 'π',
        'link': 'file:///private',
        'color': '#ffee22',
        'strike': true,
        'size': 99999,
      },
    ]).toJson();
    expect(rich, [
      {
        'insert': 'the',
        'attributes': {'size': 13, 'font': 'Arial', 'bold': true},
      },
      {
        'insert': '\n',
        'attributes': {'align': 'center'},
      },
      {
        'insert': 'π',
        'attributes': {'strike': true, 'color': '#FFEE22'},
      },
    ]);
  });
}
