import 'dart:convert';

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;

const _maxBytes = 2000000;
const _maxCells = 10000;
const _unsupported = FormatException(
  'This table cannot be pasted safely. Try Paste text or copy a smaller, '
  'rectangular range without merged cells.',
);

final _tableTag = RegExp(r'<table(?:\s|>)', caseSensitive: false);
final _hiddenStyle = RegExp(
  r'(?:^|;)\s*(?:display\s*:\s*none|visibility\s*:\s*hidden)\b',
  caseSensitive: false,
);

bool ignoredClipboardElement(Element e) =>
    const {
      'script',
      'style',
      'iframe',
      'object',
      'noscript',
      'template',
      'svg',
      'canvas',
      'img',
      'video',
      'audio',
      'input',
      'embed',
      'applet',
    }.contains(e.localName) ||
    e.attributes.containsKey('hidden') ||
    e.attributes['aria-hidden'] == 'true' ||
    _hiddenStyle.hasMatch(e.attributes['style'] ?? '');

/// Parse inert UTF-8 markup. Never create a webview, evaluate CSS or fetch URLs.
/// A non-table clipboard should keep normal plain text paste behavior.
String? clipboardTableToTsv(String source) {
  if (source.length > _maxBytes || utf8.encode(source).length > _maxBytes) {
    throw _unsupported;
  }
  if (!_tableTag.hasMatch(source)) return null;
  if ('<'.allMatches(source).take(50001).length > 50000) throw _unsupported;
  final fragment = html.parseFragment(source);
  Element? table;
  void findTable(Node parent, int depth) {
    if (depth > 64) throw _unsupported;
    for (final child in parent.nodes.whereType<Element>()) {
      if (ignoredClipboardElement(child)) continue;
      if (child.localName == 'table') {
        if (table != null) throw _unsupported;
        table = child;
      }
      findTable(child, depth + 1);
    }
  }

  findTable(fragment, 0);
  if (table == null) return null;
  final rows = <String>[];
  int? width;
  var count = 0;
  void addRow(Element row) {
    if (ignoredClipboardElement(row)) throw _unsupported;
    final cells = <String>[];
    for (final cell in row.children) {
      if (cell.localName != 'td' && cell.localName != 'th') continue;
      if (++count > _maxCells ||
          (cell.attributes['colspan'] ?? '1') != '1' ||
          (cell.attributes['rowspan'] ?? '1') != '1') {
        throw _unsupported;
      }
      cells.add(_cellText(cell));
    }
    width ??= cells.length;
    if (cells.isEmpty || cells.length != width) throw _unsupported;
    rows.add(cells.join('\t'));
  }

  for (final group in table!.children) {
    if (group.localName == 'tr') {
      addRow(group);
    } else if (const {'thead', 'tbody', 'tfoot'}.contains(group.localName)) {
      if (ignoredClipboardElement(group)) throw _unsupported;
      for (final row in group.children) {
        if (row.localName == 'tr') addRow(row);
      }
    }
  }
  if (rows.isEmpty) throw _unsupported;
  return rows.join('\r\n');
}

String _cellText(Element cell) {
  final text = StringBuffer();
  var lineBreak = false;
  void collect(Node parent) {
    for (final node in parent.nodes) {
      if (node is Text) {
        if (lineBreak && node.data.trim().isEmpty) continue;
        if (lineBreak && text.isNotEmpty) text.write('\n');
        lineBreak = false;
        text.write(node.data);
      } else if (node is Element && !ignoredClipboardElement(node)) {
        if (node.localName == 'br') {
          text.write('\n');
          lineBreak = false;
        } else {
          final block = node.localName == 'p' || node.localName == 'div';
          if (block) lineBreak = true;
          collect(node);
          if (block) lineBreak = true;
        }
      }
    }
  }

  if (ignoredClipboardElement(cell)) throw _unsupported;
  collect(cell);
  var value = text.toString();
  // HTML represents displayed values, never executable spreadsheet formulas.
  if (value.trimLeft().startsWith('=') || value.startsWith("'")) {
    value = "'$value";
  }
  if (utf8.encode(value).length > 10000) throw _unsupported;
  return '"${value.replaceAll('"', '""')}"';
}
