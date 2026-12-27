import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_native/src/clipboard_table.dart';
import 'package:folio_native/src/sheet_clipboard.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('header, rows, quoted cells, tabs, significant spaces and empty edges', () {
    const html =
        '<html><body><!--StartFragment--><table>'
        '<thead><tr><th>Q1</th><th>Q2</th><th></th></tr></thead>'
        '<tbody><tr><td> "A"\tB </td><td>1<br>2</td><td>📘 &amp; &lt;</td></tr></tbody>'
        '<tfoot><tr><td></td><td><p>One</p><p>Two</p></td><td>12</td></tr></tfoot>'
        '</table><!--EndFragment--></body></html>';
    expect(
      clipboardTableToTsv(html),
      '"Q1"\t"Q2"\t""\r\n" ""A""\tB "\t"1\n2"\t"📘 & <"\r\n""\t"One\nTwo"\t"12"',
    );
  });

  test('literal values only, no formulas, hidden inline content, or links', () {
    const html =
        '<table><tr><td x:fmla="=99"><a href="file:///example">42</a>'
        '<script>hidden()</script><style>style</style><img src="https://example.invalid/">'
        '<span hidden>hidden</span><span style="display: none">hidden</span>'
        '<span aria-hidden="true">hidden</span><iframe>hide</iframe></td>'
        '<td>=1+2</td><td> =3</td><td>&apos;hi</td></tr></table>';
    expect(clipboardTableToTsv(html), '"42"\t"\'=1+2"\t"\' =3"\t"\'\'hi"');
    expect(clipboardTableToTsv('<b>Plain</b>'), isNull);
    expect(clipboardTableToTsv('<!-- <table> -->'), isNull);
  });

  test('ambiguous table geometry never silently shifts cells', () {
    const one = '<table><tr><td>1</td></tr></table>';
    for (final value in [
      '$one$one',
      '<table><tr><td>$one</td></tr></table>',
      '<table><tr><td colspan="2">1</td></tr></table>',
      '<table><tr><td rowspan="2">1</td></tr></table>',
      '<table><tr><td>A</td><td>B</td></tr><tr><td>C</td></tr></table>',
      '<table><tr><td hidden>1</td><td>2</td></tr></table>',
      '<table><tr hidden><td>1</td></tr></table>',
    ]) {
      expect(
        () => clipboardTableToTsv(value),
        throwsFormatException,
        reason: value,
      );
    }
  });

  test('size limits apply before dispatching a paste', () {
    expect(() => clipboardTableToTsv('🐦' * 500001), throwsFormatException);
    expect(
      () => clipboardTableToTsv(
        '<table><tr><td>${'🐦' * 2501}</td></tr></table>',
      ),
      throwsFormatException,
    );
    expect(
      () =>
          clipboardTableToTsv('<table><tr>${'<td></td>' * 10001}</tr></table>'),
      throwsFormatException,
    );
    expect(
      () => clipboardTableToTsv(
        '<table><tr><td>${'<span>' * 80}too deep</td></tr></table>',
      ),
      throwsFormatException,
    );
  });

  test(
    'explicit plain text and local snapshots take precedence over HTML',
    () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var data = {
        'html': '<table><tr><td>B</td></tr></table>',
        'text': 'A',
        'token': 'current',
      };
      messenger.setMockMethodCallHandler(
        SheetClipboard.channel,
        (call) async => data,
      );
      addTearDown(
        () => messenger.setMockMethodCallHandler(SheetClipboard.channel, null),
      );
      expect(await SheetClipboard.read(), {'text': 'A', 'token': 'current'});
      expect(await SheetClipboard.read(textOnly: true), {'text': 'A'});
      data.remove('token');
      expect(await SheetClipboard.read(), {'text': '"B"'});
      data.remove('text');
      expect(await SheetClipboard.read(), {'text': '"B"'});
      await expectLater(
        SheetClipboard.read(textOnly: true),
        throwsFormatException,
      );
      data = {'html': '<p>text</p>', 'text': 'ordinary text'};
      expect(await SheetClipboard.read(), {'text': 'ordinary text'});
      data = {
        'html': '<table><tr><td colspan="2">X</td></tr></table>',
        'text': 'X',
      };
      await expectLater(SheetClipboard.read(), throwsFormatException);
      expect(await SheetClipboard.read(textOnly: true), {'text': 'X'});
      data = {'html': '<table>${'<tr><td>1</td></tr>' * 1700}</table>'};
      expect(
        (await SheetClipboard.read())!['text'],
        List.filled(1700, '"1"').join('\r\n'),
      );
    },
  );
}
