import 'dart:convert';

import 'package:dart_quill_delta/dart_quill_delta.dart';
import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;

import 'clipboard_table.dart';
import 'document_codec.dart';
import 'document_ink.dart';
import 'document_links.dart';
import 'document_tables.dart';

const _maxBytes = 2000000;
const _maxRuns = 20000;
const _unsupported = FormatException(
  'This selection is too large or complex. Copy a smaller part or paste as plain text.',
);
const _boolMarks = ['bold', 'italic', 'underline', 'strike'];
const _alignments = {'center', 'right', 'justify'};
const _hiddenTags = {
  'head',
  'title',
  'meta',
  'link',
  'base',
  'xml',
  'textarea',
  'select',
  'button',
  'math',
};
final _hex = RegExp(r'^#[\da-f]{6}$', caseSensitive: false);
final _family = RegExp(r"^[\p{L}\p{M}0-9 ._-]{1,80}$", unicode: true);
final _colorTriple = RegExp(
  r'^rgb\(\s*(\d{1,3})\s*,\s*(\d{1,3})\s*,\s*(\d{1,3})\s*\)$',
);
final _dimension = RegExp(r'^(\d{1,4}(?:\.\d+)?)\s*(pt|px)$');

String? _color(Object? raw) {
  if (raw is! String) return null;
  final s = raw.trim().toLowerCase();
  if (_hex.hasMatch(s)) return s.toUpperCase();
  if (RegExp(r'^#[0-9a-f]{3}$').hasMatch(s)) {
    return '#${s.substring(1).split('').map((e) => e + e).join().toUpperCase()}';
  }
  final rgb = _colorTriple.firstMatch(s);
  if (rgb != null) {
    final parts = [for (int i = 1; i <= 3; i++) int.parse(rgb[i]!)];
    if (parts.every((v) => v <= 255)) {
      return '#${parts.map((v) => v.toRadixString(16).padLeft(2, '0')).join().toUpperCase()}';
    }
  }
  return const {
    'black': '#000000',
    'red': '#FF0000',
    'blue': '#0000FF',
    'green': '#008000',
    'yellow': '#FFFF00',
    'white': '#FFFFFF',
    'navy': '#000080',
    'gray': '#808080',
  }[s];
}

String? _link(Object? value) {
  if (value is! String ||
      value.length > 2048 ||
      RegExp(r'[\x00-\x20\x7F]').hasMatch(value)) {
    return null;
  }
  return switch (linkKind(value)) {
    LinkKind.web ||
    LinkKind.mail => Uri.parse(value).userInfo.isEmpty ? value : null,
    _ => null,
  };
}

Map<String, dynamic> _marks(Map? source) {
  final attrs = <String, dynamic>{};
  if (source == null) return attrs;
  for (final key in _boolMarks) {
    if (source[key] == true) attrs[key] = true;
  }
  final family = source['font'];
  if (family is String && _family.hasMatch(family)) attrs['font'] = family;
  final size = num.tryParse('${source['size']}');
  if (size != null && size.isFinite && size >= 1 && size <= 1638) {
    attrs['size'] = size;
  }
  for (final key in ['color', 'background', 'wordShading']) {
    final color = _color(source[key]);
    if (color != null) attrs[key] = color;
  }
  normalizeTextBackground(attrs);
  final link = _link(source['link']);
  if (link != null) {
    attrs['link'] = link;
    final tip = source['wordLinkTip'];
    if (tip is String && validLinkTip(tip) && tip.trim().isNotEmpty) {
      attrs['wordLinkTip'] = tip;
    }
  }
  return attrs;
}

String _escape(String text) => const HtmlEscape().convert(text);

String _span(String text, Map attrs) {
  var content = _escape(text);
  if (attrs['bold'] == true) content = '<strong>$content</strong>';
  if (attrs['italic'] == true) content = '<em>$content</em>';
  if (attrs['underline'] == true) content = '<u>$content</u>';
  if (attrs['strike'] == true) content = '<s>$content</s>';
  if (attrs['link'] case final String url) {
    final title = attrs['wordLinkTip'] is String
        ? ' title="${_escape(attrs['wordLinkTip'])}"'
        : '';
    content = '<a href="${_escape(url)}"$title>$content</a>';
  }
  if (attrs['background'] case final String ink) {
    content =
        '<mark style="background-color:$ink;color:inherit">$content</mark>';
  }
  final declarations = [
    if (attrs['font'] != null) "font-family:${_escape(attrs['font'])}",
    if (attrs['size'] != null) "font-size:${attrs['size']}pt",
    if (attrs['color'] != null) "color:${attrs['color']}",
    if (attrs['wordShading'] != null)
      "background-color:${attrs['wordShading']}",
  ];
  if (declarations.isNotEmpty) {
    content = '<span style="${declarations.join(';')}">$content</span>';
  }
  return content;
}

void _bounded(String s) {
  if (s.length > _maxBytes || utf8.encode(s).length > _maxBytes) {
    throw _unsupported;
  }
}

/// Render a selection without serializing the editor, workbook or file paths.
Map<String, dynamic> encodeDocumentClipboard(
  Delta selected, {
  Map<String, dynamic>? finalParagraph,
  String Function(Map attrs)? displayWorkbook,
}) {
  final rich = StringBuffer(
    '<meta charset="utf-8"><div style="white-space:pre-wrap">',
  );
  final plain = StringBuffer();
  final runs = <Map<String, dynamic>>[];
  var line = StringBuffer();
  int lineStart = 0;
  int listNumber = 0;
  bool afterBlock = false;
  void run(String text, Map<String, dynamic> attrs) {
    if (text.isEmpty) return;
    if (runs.length >= _maxRuns || text.length + plain.length > _maxBytes) {
      throw _unsupported;
    }
    plain.write(text);
    runs.add({'text': text, ...attrs});
  }

  void finish(Map attrs) {
    final align = attrs['align'];
    if (_alignments.contains(align)) {
      for (int i = lineStart; i < runs.length; i++) {
        runs[i]['align'] = align;
      }
    }
    final tag = attrs['header'] is int
        ? 'h${(attrs['header'] as int).clamp(1, 6)}'
        : 'p';
    final content = line.isEmpty ? '<br>' : line.toString();
    final style = _alignments.contains(align)
        ? ' style="text-align:$align"'
        : '';
    final list = attrs['list'];
    if (list == 'bullet' || list == 'ordered') {
      final ordered = list == 'ordered';
      final tag = ordered ? 'ol' : 'ul';
      listNumber = ordered ? listNumber + 1 : 0;
      rich.write(
        '<$tag${ordered ? ' start="$listNumber"' : ''}><li$style>$content</li></$tag>',
      );
    } else {
      listNumber = 0;
      rich.write('<$tag$style>$content</$tag>');
    }
    line = StringBuffer();
    lineStart = runs.length;
  }

  for (final op in selected.toList()) {
    final data = op.data, attrs = _marks(op.attributes);
    if (data is String) {
      final pieces = data.split('\n');
      for (var i = 0; i < pieces.length; i++) {
        if (i > 0) {
          run('\n', {});
          if (!afterBlock) finish(op.attributes ?? {});
          afterBlock = false;
        }
        final text = pieces[i];
        if (text.isNotEmpty) {
          afterBlock = false;
          run(text, attrs);
          line.write(_span(text, attrs));
        }
        if (line.length + rich.length > _maxBytes) throw _unsupported;
      }
    } else if (data is Map && data['lineBreak'] != null) {
      run('\n', {});
      line.write('<br>');
    } else if (data is Map && data['folioNode'] is String) {
      final node = jsonDecode(data['folioNode']) as Map;
      if (line.isNotEmpty) {
        finish({});
        run('\n', {});
      }
      if (node['type'] == 'table') {
        rich.write('<table><tbody>');
        var r = 0;
        for (final row in node['content'] as List) {
          if (r++ > 0) run('\n', {});
          rich.write('<tr>');
          var c = 0;
          for (final cell in row['content'] as List) {
            if (c++ > 0) run('\t', {});
            final text = nodeText(cell);
            run(text, {});
            final tag = cell['type'] == 'tableHeader' ? 'th' : 'td';
            final spans = StringBuffer();
            for (final key in ['rowspan', 'colspan']) {
              final v = cell['attrs']?[key];
              if (v is int && v > 1 && v <= 1000) spans.write(' $key="$v"');
            }
            rich.write(
              '<$tag$spans>${_escape(text).replaceAll('\n', '<br>')}</$tag>',
            );
            if (rich.length > _maxBytes) throw _unsupported;
          }
          rich.write('</tr>');
        }
        rich.write('</tbody></table>');
      } else {
        final text = node['type'] == 'workbookBlock'
            ? (displayWorkbook?.call(node['attrs']) ??
                  '[Linked workbook content]')
            : nodeText(node);
        final shown = text.isEmpty ? '[Document object]' : text;
        run(shown, {});
        rich.write('<p>${_escape(shown).replaceAll('\n', '<br>')}</p>');
      }
      afterBlock = true;
    } else {
      final label = data is Map && data.containsKey('folioImage')
          ? '[Image]'
          : '[Reference]';
      run(label, {});
      line.write(label);
    }
  }
  if (line.isNotEmpty) {
    if (finalParagraph == null) {
      rich.write(line);
    } else {
      finish(finalParagraph);
    }
  }
  rich.write('</div>');
  final text = plain.toString(), markup = rich.toString();
  _bounded(text);
  _bounded(markup);
  if (text.isEmpty) throw const FormatException('Select text to copy.');
  return {'text': text, 'html': markup, 'runs': runs};
}

Map<String, dynamic> _attributes(Element e, Map inherited) {
  final next = Map<String, dynamic>.from(inherited);
  switch (e.localName) {
    case 'b':
    case 'strong':
      next['bold'] = true;
    case 'i':
    case 'em':
      next['italic'] = true;
    case 'u':
    case 'ins':
      next['underline'] = true;
    case 's':
    case 'strike':
    case 'del':
      next['strike'] = true;
    case 'mark':
      next['background'] = '#FFFF00';
    case 'a':
      next['link'] = _link(e.attributes['href']);
      next['wordLinkTip'] = e.attributes['title'];
    case 'font':
      if (e.attributes.containsKey('face')) next['font'] = e.attributes['face'];
      if (e.attributes.containsKey('color')) {
        next['color'] = e.attributes['color'];
      }
  }
  for (final part in (e.attributes['style'] ?? '').split(';')) {
    final i = part.indexOf(':');
    if (i < 0) continue;
    final key = part.substring(0, i).trim().toLowerCase();
    final value = part.substring(i + 1).trim();
    final lower = value.toLowerCase();
    switch (key) {
      case 'font-weight':
        next['bold'] =
            lower == 'bold' ||
            lower == 'bolder' ||
            (int.tryParse(value) ?? 0) >= 600;
      case 'font-style':
        next['italic'] = lower == 'italic' || lower == 'oblique';
      case 'text-decoration':
      case 'text-decoration-line':
        next['underline'] = lower.contains('underline');
        next['strike'] = lower.contains('line-through');
      case 'color':
        if (lower != 'inherit') next['color'] = value;
      case 'background-color':
      case 'background':
        next[e.localName == 'mark' ? 'background' : 'wordShading'] = value;
      case 'font-family':
        next['font'] = value
            .split(',')
            .first
            .replaceAll(RegExp("['\"]"), '')
            .trim();
      case 'font-size':
        final m = _dimension.firstMatch(lower);
        if (m != null) {
          next['size'] = double.parse(m[1]!) * (m[2] == 'px' ? 0.75 : 1);
        }
    }
  }
  return _marks(next);
}

String clipboardText(String source) {
  _bounded(source);
  return source
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F\uFFFC]'), '');
}

void _inline(Delta out, String text, Map<String, dynamic> style) {
  if (text.isNotEmpty) out.insert(text, style.isEmpty ? null : style);
}

Delta decodeClipboardRuns(List runs) {
  final result = Delta();
  var length = 0;
  if (runs.length > _maxRuns) throw _unsupported;
  for (final run in runs) {
    if (run is! Map || run['text'] is! String) throw _unsupported;
    final segments = clipboardText(run['text']).split('\n');
    final attrs = _marks(run);
    length += (run['text'] as String).length;
    if (length > _maxBytes) throw _unsupported;
    for (var i = 0; i < segments.length; i++) {
      if (i > 0) {
        result.insert(
          '\n',
          _alignments.contains(run['align']) ? {'align': run['align']} : null,
        );
      }
      _inline(result, segments[i], attrs);
    }
  }
  return result;
}

bool _ignored(Element e) =>
    _hiddenTags.contains(e.localName) || ignoredClipboardElement(e);

/// Do not load resources, apply external styles, retain hidden selections or
/// convert attributes from web content into live Folio objects.
Delta decodeDocumentHtml(String source) {
  _bounded(source);
  if ('<'.allMatches(source).take(50001).length > 50000) throw _unsupported;
  // CF_HTML and Word can carry content outside the copied fragment.
  final start = source.indexOf('<!--StartFragment-->');
  if (start >= 0) {
    final end = source.indexOf('<!--EndFragment-->', start);
    if (end < 0) throw _unsupported;
    source = source.substring(start + '<!--StartFragment-->'.length, end);
  }
  final fragment = html.parseFragment(source);
  return _HtmlProjection().build(fragment.nodes);
}

class _HtmlProjection {
  final out = Delta();
  bool _open = false;
  bool _space = false;
  int _pieces = 0;
  int _length = 0;
  final _spaces = RegExp(r'[ \r\n\t]+');
  static const _paragraphs = {
    'p',
    'h1',
    'h2',
    'h3',
    'h4',
    'h5',
    'h6',
    'blockquote',
    'li',
    'pre',
  };
  static const _containers = {
    'div',
    'main',
    'section',
    'article',
    'header',
    'footer',
  };
  static final _align = RegExp(
    r'(?:^|;)\s*text-align\s*:\s*(center|justify|right|left)\b',
    caseSensitive: false,
  );

  Delta build(List<Node> nodes) {
    for (final n in nodes) {
      _visit(n, {}, {}, 0, false, null, 0);
    }
    return out;
  }

  void _count(int length) {
    _length += length;
    if (++_pieces > _maxRuns || _length > _maxBytes) throw _unsupported;
  }

  void _end(Map<String, dynamic> block) {
    _count(1);
    out.insert('\n', block.isEmpty ? null : block);
    _open = false;
    _space = false;
  }

  void _visit(
    Node n,
    Map<String, dynamic> marks,
    Map<String, dynamic> block,
    int depth,
    bool preserve,
    String? list,
    int indent,
  ) {
    if (depth > 64 || indent > 8) throw _unsupported;
    if (n is Text) {
      final data = clipboardText(n.data);
      if (preserve) {
        final parts = data.split('\n');
        for (int i = 0; i < parts.length; i++) {
          if (i > 0) _end(block);
          if (parts[i].isEmpty) continue;
          _count(parts[i].length);
          _inline(out, parts[i], marks);
          _open = true;
        }
        return;
      }
      final joined = data.replaceAll(_spaces, ' ');
      final value = joined
          .replaceFirst(RegExp(r'^ '), '')
          .replaceFirst(RegExp(r' $'), '');
      if (value.isNotEmpty) {
        final space = _open && (_space || joined.startsWith(' '));
        _count(value.length + (space ? 1 : 0));
        // Keep whitespace between adjacent formatted spans.
        if (_space && _open) out.insert(' ');
        _inline(out, space && !_space ? ' $value' : value, marks);
        _open = true;
      }
      if (joined.isNotEmpty) _space = _open && joined.endsWith(' ');
      return;
    }
    if (n is! Element || _ignored(n)) return;
    final tag = n.localName!;
    if (tag == 'br') {
      _end(block);
      return;
    }
    if (tag == 'table') {
      if (depth > 48) throw _unsupported;
      if (_open) _end(block);
      final node = _table(n);
      _count(1);
      out.insert({'folioNode': jsonEncode(node)});
      _end({});
      return;
    }
    final paragraph = _paragraphs.contains(tag);
    final container = _containers.contains(tag);
    final newList = tag == 'ol' || tag == 'ul';
    if ((paragraph || container || newList) && _open) _end(block);
    final s = n.attributes['style'] ?? '';
    final next = _attributes(n, marks);
    final line = {...block};
    final align = (_align.firstMatch(s)?[1] ?? n.attributes['align'])
        ?.toLowerCase();
    if (_alignments.contains(align)) line['align'] = align;
    if (tag.length == 2 && tag.startsWith('h') && paragraph) {
      line['header'] = int.parse(tag[1]);
    }
    if (tag == 'li') {
      line['list'] = list ?? 'bullet';
      if (indent > 0) line['indent'] = indent;
    }
    if (newList) {
      line.remove('list');
      line.remove('indent');
      if (list != null) indent++;
      list = tag == 'ol' ? 'ordered' : 'bullet';
    }
    final pre =
        preserve ||
        tag == 'pre' ||
        RegExp(r'white-space\s*:\s*pre', caseSensitive: false).hasMatch(s);
    final before = _pieces;
    for (final child in n.nodes) {
      _visit(child, next, line, depth + 1, pre, list, indent);
    }
    if (paragraph && (_open || before == _pieces)) _end(line);
    if (container && _open && depth > 0) _end(line);
  }

  Map<String, dynamic> _table(Element table) {
    if (table.querySelector('table') != null) throw _unsupported;
    final rows = <Map<String, dynamic>>[];
    int? width;
    int total = 0;
    for (final group in table.children) {
      if (_ignored(group)) continue;
      if (!{'tbody', 'thead', 'tfoot', 'tr'}.contains(group.localName)) {
        if (group.localName == 'caption' && group.text.trim().isNotEmpty) {
          throw _unsupported;
        }
        continue;
      }
      for (final row in group.localName == 'tr' ? [group] : group.children) {
        if (row.localName != 'tr' || _ignored(row)) throw _unsupported;
        final cells = <Map<String, dynamic>>[];
        for (final cell in row.children) {
          if (!{'th', 'td'}.contains(cell.localName)) continue;
          if (_ignored(cell) ||
              (cell.attributes['rowspan'] ?? '1') != '1' ||
              (cell.attributes['colspan'] ?? '1') != '1' ||
              ++total > 10000 ||
              cells.length >= 1000) {
            throw _unsupported;
          }
          final contents = _HtmlProjection();
          final attrs = _attributes(cell, {});
          contents._visit(cell, attrs, {}, 0, false, null, 0);
          _count(contents._length);
          final delta = contents.out;
          if (contents._open || delta.isEmpty) delta.insert('\n');
          final paragraphs = deltaToDocument(delta)['content'];
          if ((paragraphs as List).any(
            (p) => !{'paragraph', 'heading'}.contains(p['type']),
          )) {
            throw _unsupported;
          }
          cells.add({
            'type': cell.localName == 'th' ? 'tableHeader' : 'tableCell',
            'attrs': {'rowspan': 1, 'colspan': 1},
            'content': paragraphs,
          });
        }
        width ??= cells.length;
        if (cells.isEmpty || width != cells.length || rows.length >= 1000) {
          throw _unsupported;
        }
        rows.add(newDocumentTableRow(cells));
      }
    }
    if (rows.isEmpty) throw _unsupported;
    return {'type': 'table', 'content': rows};
  }
}
