import 'package:flutter/widgets.dart';

import 'document_codec.dart';
import 'document_page_layout.dart';

/// A compact, one-based index of physical pages. It holds no painters,
/// document snapshot or file handles. A page can exist in print with no
/// editable start (e.g. a blank verso or the middle of a long table).
class DocumentPageIndex {
  final List<int?> starts;
  final List<int> _offsets;
  final List<int> _pages;
  final bool converged;

  int get length => starts.length;

  DocumentPageIndex._(this.starts, this._offsets, this._pages, this.converged);

  int? pageAt(int editorOffset) {
    if (editorOffset < 0 || _offsets.isEmpty) return null;
    var low = 0, high = _offsets.length;
    while (low < high) {
      final middle = (low + high) ~/ 2;
      if (_offsets[middle] > editorOffset) {
        high = middle;
      } else {
        low = middle + 1;
      }
    }
    return _pages[low == 0 ? 0 : low - 1];
  }

  factory DocumentPageIndex.build(Map snapshot, Map source, {Locale? locale}) {
    final layout = DocumentPageLayout.build(snapshot, locale: locale);
    try {
      return DocumentPageIndex.fromLayout(
        layout,
        snapshot['document'] as Map,
        source,
      );
    } finally {
      layout.dispose();
    }
  }

  factory DocumentPageIndex.fromLayout(
    DocumentPageLayout layout,
    Map preview,
    Map source,
  ) {
    final starts = List<int?>.filled(layout.pages.length, null);
    final offsets = <int>[], pages = <int>[];
    DocumentPageIndex result() => DocumentPageIndex._(
      List.unmodifiable(starts),
      offsets,
      pages,
      layout.converged,
    );
    final blocks = preview['content'] as List? ?? const [];
    final anchors = _editorBlocks(source);
    // The DOCX projection can expand an unsupported object. Never use a
    // different paragraph's caret position when the projections disagree.
    if (anchors.length != blocks.length) return result();

    for (final (page, sheet) in layout.pages.indexed) {
      for (final fragment in sheet.content) {
        final index = fragment.bodyIndex;
        if (fragment.area != 'body' ||
            index == null ||
            index < 0 ||
            index >= anchors.length) {
          continue;
        }
        final anchor = anchors[index];
        final relative = fragment.paragraphOffset ?? 0;
        if (anchor.atomic && relative != 0) continue;
        if (relative < 0 || relative > anchor.length) continue;
        final position = anchor.offset + relative;
        if (offsets.isNotEmpty && position <= offsets.last) continue;
        // This may be the second fragment of a table or an opaque block.
        // Only the first occurrence can be placed in the editor.
        starts[page] ??= position;
        offsets.add(position);
        pages.add(page + 1);
      }
    }
    return result();
  }
}

typedef _EditorBlock = ({int offset, int length, bool atomic});

List<_EditorBlock> _editorBlocks(Map source) {
  final result = <_EditorBlock>[];
  var offset = 0;
  for (final block in source['content'] as List? ?? const []) {
    final delta = documentToDelta({
      'type': 'doc',
      'content': [block],
    });
    final atomic =
        delta.first.data is Map &&
        (delta.first.data as Map).containsKey('folioNode');
    var begin = offset;
    // A simple list exports one paragraph per item. A manual line
    // break, picture or note is an inline embed and stays in the paragraph.
    for (final op in delta.operations) {
      final text = op.data;
      if (text is String) {
        for (
          var i = text.indexOf('\n');
          i >= 0;
          i = text.indexOf('\n', i + 1)
        ) {
          result.add((
            offset: begin,
            length: offset + i - begin,
            atomic: atomic,
          ));
          begin = offset + i + 1;
        }
      }
      offset += op.length!;
    }
  }
  return result;
}
