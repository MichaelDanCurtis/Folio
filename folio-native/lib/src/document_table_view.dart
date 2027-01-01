import 'command_buttons.dart';
import 'document_named_styles.dart';
import 'document_pictures.dart';
import 'document_revisions.dart';
import 'document_styles.dart';
import 'core.dart';
import 'proofreading.dart';
import 'proofreading_actions.dart';
import 'document_text_style.dart';
import 'document_paragraph_format.dart';
import 'document_paragraph_dialog.dart';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart'
    show TapGestureRecognizer, kPrimaryMouseButton;
import 'document_table_resize.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart' as q;
import 'document_codec.dart';
import 'document_links.dart';
import 'document_link_editor.dart';
import 'document_link_tips.dart';
import 'document_bookmarks.dart';
import 'document_edit_tracking.dart';
import 'document_tabs.dart';
import 'document_list_rules.dart';
import 'document_lists.dart';
import 'document_tables.dart';
import 'document_table_geometry.dart';
import 'document_table_format_dialog.dart';
import 'document_table_conversion_dialog.dart';
import 'document_table_sort.dart';
import 'document_table_sort_dialog.dart';

class DocumentTableView extends StatelessWidget {
  final WorkspaceModel? pictureModel;
  final Map node;
  final Map<Map, String>? listLabels;
  final void Function(String href)? onFollow;
  final DocumentLinkTips? tips;
  final void Function(int, int)? onCell;
  final void Function(int, int)? onAccessibleCell, onExtendCell;
  final TableArea? selection;

  /// Called with the table after a border is dragged (W07.06).
  final void Function(Map<String, dynamic> next)? onResize;
  const DocumentTableView({
    this.pictureModel,
    super.key,
    required this.node,
    this.listLabels,
    this.onFollow,
    this.tips,
    this.onCell,
    this.onAccessibleCell,
    this.onExtendCell,
    this.selection,
    this.onResize,
  });
  @override
  Widget build(BuildContext context) {
    final table = DocumentTable.forLayout(node);
    final labels = listLabels ?? blockListLabels(node);
    final widths = List<num>.from(
      node['attrs']?['columnWidths'] ?? List.filled(table.columns, 2400),
    );
    final cells = <Widget>[
      for (final p in table.cells)
        Semantics(
          key: ValueKey('table-cell-semantics-${p.row}-${p.col}'),
          label:
              'Table row ${p.row + 1}, column ${p.col + 1}${p.rows > 1 || p.cols > 1 ? ', spans ${p.rows} rows and ${p.cols} columns' : ''}',
          selected: selection?.includes(p) ?? false,
          onTap: (onAccessibleCell ?? onCell) == null
              ? null
              : () => (onAccessibleCell ?? onCell)!(p.row, p.col),
          customSemanticsActions: onExtendCell == null
              ? null
              : {
                  const CustomSemanticsAction(
                    label: 'Extend selection to this cell',
                  ): () =>
                      onExtendCell!(p.row, p.col),
                },
          child: Material(
            color: (selection?.includes(p) ?? false)
                ? const Color(0xffe4efff)
                : _fill(p.cell) ??
                      (p.cell['type'] == 'tableHeader'
                          ? const Color(0xffeff2f6)
                          : Colors.white),
            child: InkWell(
              excludeFromSemantics: true,
              key: ValueKey('table-cell-${p.row}-${p.col}'),
              onTap: onCell == null ? null : () => onCell!(p.row, p.col),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border.all(color: const Color(0xffb9c1cc), width: .5),
                ),
                child: ClipRect(
                  child: OverflowBox(
                    alignment: _vertical(p.cell),
                    minHeight: 0,
                    maxHeight: double.infinity,
                    fit: OverflowBoxFit.deferToChild,
                    child: LayoutBuilder(
                      builder: (context, constraints) => Padding(
                        padding: EdgeInsets.symmetric(
                          vertical: 8.5,
                          horizontal: cellHorizontalInset(constraints.maxWidth),
                        ),
                        child: DocumentBlockContent(
                          p.cell,
                          pictureModel: pictureModel,
                          listLabels: labels,
                          onFollow: onFollow,
                          tips: tips,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) => DocumentTableSurface(
        node: node,
        widths: widths,
        available: constraints.hasBoundedWidth ? constraints.maxWidth : 680.0,
        onResize: onResize,
        builder: (geometry, widths, heights) => _SpanTableLayout(
          geometry: geometry,
          positions: table.cells,
          rowHeights: heights,
          widths: widths,
          children: cells,
        ),
      ),
    );
  }

  Color? _fill(Map cell) {
    final fill = cell['attrs']?['fill'];
    if (fill == 'auto') return Colors.white;
    final value = fill is String ? int.tryParse(fill, radix: 16) : null;
    return value == null ? null : Color(0xff000000 | value);
  }

  Alignment _vertical(Map cell) => switch (cell['attrs']?['verticalAlign']) {
    'center' => Alignment.centerLeft,
    'bottom' => Alignment.bottomLeft,
    _ => Alignment.topLeft,
  };
}

/// Shared static document renderer for table cells and review projections.
class DocumentBlockContent extends StatefulWidget {
  final WorkspaceModel? pictureModel;
  final Map cell;
  final Widget Function(Map block, Widget content)? decorate;
  final Map<Map, String>? listLabels;
  final void Function(String href)? onFollow;
  final DocumentLinkTips? tips;
  const DocumentBlockContent(
    this.cell, {
    this.pictureModel,
    super.key,
    this.decorate,
    this.listLabels,
    this.onFollow,
    this.tips,
  });
  @override
  State<DocumentBlockContent> createState() => _DocumentBlockContentState();
}

class _DocumentBlockContentState extends State<DocumentBlockContent> {
  final recognizers = <String, TapGestureRecognizer>{};
  final used = <String>{};

  TapGestureRecognizer? linkRecognizer(String href) {
    if (widget.onFollow == null) return null;
    used.add(href);
    return recognizers.putIfAbsent(
      href,
      () =>
          TapGestureRecognizer(
              // An ordinary click must reach the cell editor, even over a link.
              allowedButtonsFilter: (buttons) =>
                  buttons == kPrimaryMouseButton &&
                  (HardwareKeyboard.instance.isMetaPressed ||
                      HardwareKeyboard.instance.isControlPressed),
            )
            ..onTap = () {
              widget.tips?.dismiss();
              widget.onFollow?.call(href);
            },
    );
  }

  @override
  void dispose() {
    for (final r in recognizers.values) {
      r.dispose();
    }
    super.dispose();
  }

  Color? color(dynamic value) {
    if (value is! String) return null;
    final hex = value.replaceFirst('#', '');
    final n = int.tryParse(hex, radix: 16);
    return n == null ? null : Color(n | (hex.length == 6 ? 0xff000000 : 0));
  }

  @override
  Widget build(BuildContext context) {
    used.clear();
    final blocks = widget.cell['content'] as List? ?? [];
    final labels = widget.listLabels ?? blockListLabels(widget.cell);
    final children = <Widget>[];
    Map? previous;
    for (final block in blocks) {
      if (block['attrs']?['hiddenReviewMarker'] == true) continue;
      final content = block['type'] == 'table'
          ? DocumentTableView(
              node: block,
              pictureModel: widget.pictureModel,
              listLabels: labels,
              onFollow: widget.onFollow,
              tips: widget.tips,
            )
          : buildBlock(block, labels[block], previous);
      children.add(widget.decorate?.call(block as Map, content) ?? content);
      previous = block as Map;
    }
    recognizers.removeWhere((href, r) {
      if (used.contains(href)) return false;
      r.dispose();
      return true;
    });
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }

  Widget buildBlock(Map block, String? label, Map? previous) {
    if (block['attrs']?['revisionPreview'] is List) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: RevisionPreview(spans: block['attrs']['revisionPreview']),
      );
    }
    if (block['type'] == 'officeBlock' &&
        block['attrs']?['previewPictures'] is List) {
      block = {'type': 'paragraph', 'content': preservedInlines(block)};
    }
    if (!['paragraph', 'heading'].contains(block['type'])) {
      return Text(nodeText(block), style: const TextStyle(fontSize: 14));
    }
    final inheritedRun =
        block['attrs']?['paragraphFormat']?['inheritedRun'] as Map? ?? {};
    final spans = <InlineSpan>[
      if (label != null && label.isNotEmpty) TextSpan(text: '$label '),
    ];
    for (final inline in block['content'] as List? ?? []) {
      var style = const TextStyle();
      Object? tip;
      for (final mark in inline['marks'] as List? ?? []) {
        switch (mark['type']) {
          case 'bold':
            style = style.copyWith(fontWeight: FontWeight.bold);
          case 'italic':
            style = style.copyWith(fontStyle: FontStyle.italic);
          case 'underline':
            style = style.copyWith(
              decoration: TextDecoration.combine([
                if (style.decoration != null) style.decoration!,
                TextDecoration.underline,
              ]),
            );
          case 'strike':
            style = style.copyWith(
              decoration: TextDecoration.combine([
                if (style.decoration != null) style.decoration!,
                TextDecoration.lineThrough,
              ]),
            );
          case 'textStyle':
            final a = mark['attrs'];
            style = style.copyWith(
              fontSize: double.tryParse('${a?['fontSize']}'),
              fontFamily: a?['fontFamily'],
              color: color(a?['color']),
            );
          case 'link':
            tip = mark['attrs']?['tooltip'];
            style = style.copyWith(
              color: const Color(0xff185abd),
              decoration: TextDecoration.underline,
            );
        }
      }
      final direct = <String, dynamic>{};
      for (final mark in inline['marks'] as List? ?? []) {
        if (['bold', 'italic', 'underline', 'strike'].contains(mark['type'])) {
          direct[mark['type']] = mark['attrs']?['value'] != false;
        }
        if (mark['type'] == 'textStyle' && mark['attrs']?['fontSize'] != null) {
          direct['size'] = mark['attrs']['fontSize'];
          direct['wordShading'] = mark['attrs']['shading'];
        }
        if (mark['type'] == 'highlight') {
          direct['background'] = mark['attrs']?['color'];
        }
        if (mark['type'] == 'link') direct['link'] = mark['attrs']?['href'];
      }
      style = directRunStyle(inheritedRun, direct, style);
      final href = direct['link'];
      final linked = href is String && href.isNotEmpty;
      if (inline['type'] == 'image') {
        final picture = DocumentPicture(
          node: inline,
          model: widget.pictureModel,
        );
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.bottom,
            child: linked && widget.onFollow != null
                ? GestureDetector(
                    onTap: () => widget.onFollow!(href),
                    child: picture,
                  )
                : picture,
          ),
        );
        continue;
      }
      final span = TextSpan(
        text: inline['type'] == 'hardBreak'
            ? '\n'
            : inline['text']?.toString() ?? nodeText(inline),
        style: style,
        recognizer: linked ? linkRecognizer(href) : null,
      );
      spans.add(
        linked && widget.tips != null
            ? widget.tips!.decorateLink(context, span, href, tip)
            : span,
      );
    }
    final alignment = switch (block['attrs']?['textAlign'] ??
        block['attrs']?['paragraphFormat']?['inheritedAlignment']) {
      'center' => TextAlign.center,
      'right' => TextAlign.right,
      'justify' || 'both' => TextAlign.justify,
      _ => TextAlign.left,
    };
    final p = paragraphProperties(block['attrs']?['paragraphFormat']);
    final old = paragraphProperties(previous?['attrs']?['paragraphFormat']);
    final native = nativeParagraphStyle(
      block['attrs']?['paragraphFormat']?['inheritedRun'] is! Map &&
              block['type'] == 'heading'
          ? (block['attrs']?['level'] as int? ?? 1)
          : null,
    );
    final oldNative = nativeParagraphStyle(
      previous?['attrs']?['paragraphFormat']?['inheritedRun'] is! Map &&
              previous?['type'] == 'heading'
          ? (previous?['attrs']?['level'] as int? ?? 1)
          : null,
    );
    double twips(Map values, String key, double fallback) => values[key] is num
        ? math.max(0, (values[key] as num).toDouble() / 15)
        : fallback;
    final left = twips(p, p.containsKey('start') ? 'start' : 'left', 0);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        left,
        math.max(
          0,
          twips(p, 'before', native.verticalSpacing.top) -
              (previous == null
                  ? 0
                  : twips(old, 'after', oldNative.verticalSpacing.bottom)),
        ),
        twips(p, p.containsKey('end') ? 'end' : 'right', 0),
        twips(p, 'after', native.verticalSpacing.bottom),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final scaler = MediaQuery.textScalerOf(context);
          final direction = Directionality.of(context);
          final source = TextSpan(
            children: spans.isEmpty ? [const TextSpan(text: ' ')] : spans,
            style: paragraphStyle(
              p,
              inheritedRunStyle(
                inheritedRun,
                DefaultTextStyle.of(context).style.merge(native.style),
              ),
            ),
          );
          return q.QuillLayoutText(
            text: layoutTabStops(
              source,
              maxWidth: constraints.maxWidth,
              origin: left,
              interval: DocumentTabSettings.intervalOf(context) / 15,
              stops: effectiveTabStops(block['attrs']?['tabs']),
              textDirection: direction,
              textScaler: scaler,
              locale: Localizations.maybeLocaleOf(context),
            ),
            strutStyle: paragraphStrutStyle(
              p,
              StrutStyle.fromTextStyle(source.style!),
            ),
            textAlign: alignment,
            textDirection: direction,
            textScaler: scaler,
          );
        },
      ),
    );
  }
}

class _SpanTableLayout extends MultiChildRenderObjectWidget {
  final List<TablePosition> positions;
  final List<Map?> rowHeights;
  final List<num> widths;
  final TableGridGeometry? geometry;
  const _SpanTableLayout({
    required this.positions,
    required this.rowHeights,
    required this.widths,
    required super.children,
    this.geometry,
  });
  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderSpanTable(positions, rowHeights, widths)..geometry = geometry;
  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderSpanTable renderObject,
  ) {
    renderObject.positions = positions;
    renderObject.rowHeights = rowHeights;
    renderObject.widths = widths;
    renderObject.geometry = geometry;
    renderObject.markNeedsLayout();
  }
}

class _TableParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderSpanTable extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _TableParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _TableParentData> {
  List<TablePosition> positions;
  List<Map?> rowHeights;
  List<num> widths;
  TableGridGeometry? geometry;
  int get rowCount => rowHeights.length;
  _RenderSpanTable(this.positions, this.rowHeights, this.widths);
  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _TableParentData) {
      child.parentData = _TableParentData();
    }
  }

  @override
  void performLayout() {
    final width = constraints.hasBoundedWidth ? constraints.maxWidth : 680.0;
    final total = widths.fold<double>(0, (a, b) => a + b);
    final xs = <double>[0];
    for (final w in widths) {
      xs.add(xs.last + width * w / total);
    }
    var child = firstChild;
    var i = 0;
    final sizes = <double>[];
    while (child != null) {
      final p = positions[i++];
      child.layout(
        BoxConstraints.tightFor(width: xs[p.col + p.cols] - xs[p.col]),
        parentUsesSize: true,
      );
      sizes.add(child.size.height);
      child = (child.parentData! as _TableParentData).nextSibling;
    }
    final heights = documentTableRowHeights(rowHeights, positions, sizes);
    final ys = <double>[0];
    for (final h in heights) {
      ys.add(ys.last + h);
    }
    child = firstChild;
    i = 0;
    while (child != null) {
      final p = positions[i++];
      child.layout(
        BoxConstraints.tight(
          Size(xs[p.col + p.cols] - xs[p.col], ys[p.row + p.rows] - ys[p.row]),
        ),
        parentUsesSize: true,
      );
      final data = child.parentData! as _TableParentData;
      data.offset = Offset(xs[p.col], ys[p.row]);
      child = data.nextSibling;
    }
    size = constraints.constrain(Size(width, ys.last));
    geometry
      ?..xs = xs
      ..ys = ys
      ..naturalHeight = (row) {
        // Measure the dragged row without its minimum, keeping the other
        // rows' rules because a merged cell may span them. Run once on down.
        final rules = List<Map?>.of(rowHeights)..[row] = null;
        return documentTableRowHeights(rules, positions, sizes)[row];
      }
      ..cells = [
        for (final p in positions)
          (row: p.row, col: p.col, rows: p.rows, cols: p.cols),
      ];
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);
  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}

class DocumentTableDialog extends StatefulWidget {
  final ProofreadingController? proofing;
  final WorkspaceModel? pictureModel;
  final WorkspaceModel? model;
  final Map node;
  final int row, col;
  final TextSelection? initialSelection;
  final void Function(LogicalTextEdits?)? onTextEdits;
  final List<q.EmbedBuilder> embedBuilders;
  const DocumentTableDialog({
    this.proofing,
    this.pictureModel,
    super.key,
    required this.node,
    this.model,
    this.row = 0,
    this.col = 0,
    this.initialSelection,
    this.onTextEdits,
    required this.embedBuilders,
  });
  @override
  State<DocumentTableDialog> createState() => _DocumentTableDialogState();
}

class _DocumentTableDialogState extends State<DocumentTableDialog> {
  late Map<String, dynamic> node;
  late q.QuillController editor;
  final tips = DocumentLinkTips();
  final focus = FocusNode(), scroll = ScrollController();
  final retired = <q.QuillController>[];
  late DocumentEditCapture edits;
  late final DocumentEditDraft draft;
  late int row, col, anchorRow, anchorCol;
  bool selectCells = false;
  bool _stylePending = false, _applyRequested = false;
  int epoch = 0;
  Map<int, String> listLabels = {};
  String? error;
  void followLink(String href) {
    tips.dismiss();
    openDocumentAddress(context, href);
  }

  Future<void> editLink() async {
    final target = editor;
    if (_stylePending || _applyRequested || target.readOnly) return;
    tips.dismiss();
    await editDocumentLink(
      context: context,
      editor: target,
      focus: focus,
      current: () =>
          mounted && editor == target && !_applyRequested && !_stylePending,
      bookmarkSource: widget.model?.workspace['document'] as Map?,
    );
  }

  DocumentTable get table => DocumentTable(node);
  TableArea get selection => table.area(anchorRow, anchorCol, row, col);
  @override
  void initState() {
    super.initState();
    focus.addListener(tips.dismiss);
    scroll.addListener(tips.dismiss);
    node = copyTableNode(widget.node);
    draft = DocumentEditDraft({
      'type': 'doc',
      'content': [node],
    });
    row = anchorRow = widget.row;
    col = anchorCol = widget.col;
    loadCell();
    final selection = widget.initialSelection;
    if (selection != null) {
      final limit = editor.document.length - 1;
      editor.updateSelection(
        TextSelection(
          baseOffset: selection.start.clamp(0, limit),
          extentOffset: selection.end.clamp(0, limit),
        ),
        q.ChangeSource.local,
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) focus.requestFocus();
      });
    }
  }

  void loadCell() {
    final cell = table.at(row, col);
    row = cell.row;
    col = cell.col;
    editor = q.QuillController(
      document: q.Document.fromDelta(
        documentToDelta({'type': 'doc', 'content': cell.cell['content']}),
      ),
      selection: const TextSelection.collapsed(offset: 0),
    );
    configureDocumentLists(
      editor.document,
      styleCatalog: () =>
          widget.model?.workspace['document']?['attrs']?['wordStyles'] as Map?,
    );
    edits = DocumentEditCapture.attach(editor.document);
    listLabels = documentListLabels(editor.document.toDelta());
    editor.addListener(saveCell);
  }

  void saveCell() {
    if (!edits.hasChanges) return;
    tips.dismiss();
    final selected = table.at(row, col);
    final before = {'type': 'doc', 'content': selected.cell['content']};
    final after = deltaToDocument(editor.document.toDelta());
    final cellEdits = edits.take(before, after);
    if (sameDocumentContent(before, after)) return;
    final oldTable = {
      'type': 'doc',
      'content': [copyTableNode(node)],
    };
    final offset = DocumentBookmarkIndex(
      oldTable,
    ).rangeAtPath([0, selected.row, selected.index])?.start;
    node['content'][selected.row]['content'][selected.index]['content'] =
        after['content'];
    draft.record(
      oldTable,
      {
        'type': 'doc',
        'content': [node],
      },
      cellEdits == null || offset == null
          ? null
          : [
              for (final edit in cellEdits)
                {
                  ...edit,
                  'start': edit['start'] + offset,
                  'end': edit['end'] + offset,
                },
            ],
    );
    listLabels = documentListLabels(editor.document.toDelta());
    if (mounted) setState(() {});
  }

  void _applyTable() {
    // The picker closes before the engine finishes formatting the cell.
    // Keep a quick Apply click and finish it only after a successful preview.
    if (_stylePending) {
      setState(() => _applyRequested = true);
      return;
    }
    if (ModalRoute.of(context)?.isCurrent != true) return;
    saveCell();
    widget.onTextEdits?.call(
      draft.finish({
        'type': 'doc',
        'content': [node],
      }),
    );
    Navigator.pop(context, node);
  }

  Future<void> editStyles() async {
    if (widget.model == null || _stylePending) return;
    final original = editor;
    final selection = editor.selection;
    setState(() {
      _stylePending = true;
      error = null;
    });
    var applied = false;
    final before = editor.document.toDelta();
    try {
      final data = await widget.model!.core.call({'op': 'documentStyles'});
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      if (!identical(original, editor) || before != editor.document.toDelta()) {
        throw const FormatException(
          'The cell changed. Reopen Styles and try again.',
        );
      }
      final document = deltaToDocument(before);
      final paths = selectedStylePaths(document, selection);
      final result = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (_) => DocumentStylesDialog(
          data: data,
          currentId: selectionStyleId(document, paths),
          paragraphs: paths.length,
          manage: false,
        ),
      );
      if (result == null || !mounted) return;
      if (!identical(original, editor) || before != editor.document.toDelta()) {
        throw const FormatException(
          'The cell changed. Reopen Styles and try again.',
        );
      }
      final preview = await widget.model!.core.call({
        'op': 'documentStylePreview',
        ...result,
        'document': document,
        'paths': paths,
        'workspaceId': data['workspaceId'],
        'baseRevision': data['revision'],
      });
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      if (!identical(original, editor) || before != editor.document.toDelta()) {
        throw const FormatException(
          'The cell changed. Reopen Styles and try again.',
        );
      }
      final after = documentToDelta(preview['document'] as Map);
      editor.compose(before.diff(after), selection, q.ChangeSource.local);
      editor.updateSelection(selection, q.ChangeSource.local);
      applied = true;
    } catch (e) {
      if (mounted) {
        setState(() => error = e is FormatException ? e.message : '$e');
      }
    } finally {
      if (mounted) {
        final finish = applied && _applyRequested;
        setState(() {
          _stylePending = false;
          _applyRequested = false;
        });
        if (finish) {
          _applyTable();
        } else if (ModalRoute.of(context)?.isCurrent == true) {
          focus.requestFocus();
        }
      }
    }
  }

  Future<void> editParagraphFormat() async {
    try {
      final sourceEditor = editor;
      final selection = editor.selection;
      final before = editor.document.toDelta();
      final styles = documentEditorStyles();
      final lines = listLines(before)
          .where(
            (l) =>
                l.end >= selection.start &&
                (selection.isCollapsed
                    ? l.start <= selection.start
                    : l.start < selection.end),
          )
          .toList();
      if (lines.isEmpty) return;
      changeParagraphFormat(before, selection, {});
      final patch = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (_) => DocumentParagraphDialog(
          formats: [
            for (final line in lines)
              paragraphFormatForAttrs(line.attrs, defaults: styles),
          ],
          sample: before.slice(lines.first.start, lines.first.end + 1),
          styles: styles,
        ),
      );
      if (!mounted || patch == null || patch.isEmpty) return;
      if (editor != sourceEditor || editor.document.toDelta() != before) {
        throw const FormatException(
          'The cell changed. Reopen Paragraph and try again.',
        );
      }
      final change = changeParagraphFormat(
        before,
        selection,
        patch,
        defaults: styles,
      );
      if (change.isEmpty) return;
      editor.compose(change, selection, q.ChangeSource.local);
      focus.requestFocus();
    } catch (e) {
      if (mounted) {
        setState(() => error = e is FormatException ? e.message : '$e');
      }
    }
  }

  void retireEditor() {
    saveCell();
    editor.removeListener(saveCell);
    final old = editor;
    retired.add(old);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (retired.remove(old)) {
        old.dispose();
      }
    });
  }

  void select(int r, int c, {bool? extend}) {
    retireEditor();
    final extendSelection =
        extend ?? (selectCells || HardwareKeyboard.instance.isShiftPressed);
    setState(() {
      row = r;
      col = c;
      if (!extendSelection) {
        anchorRow = r;
        anchorCol = c;
      }
      epoch++;
      error = null;
      loadCell();
    });
  }

  void command(String action) {
    try {
      saveCell();
      final next = table.change(action, selection);
      retireEditor();
      draft.invalidate();
      setState(() {
        node = next;
        selectCells = false;
        final grid = table;
        row = row.clamp(0, grid.rows.length - 1);
        col = col.clamp(0, grid.columns - 1);
        final cell = grid.at(row, col);
        row = anchorRow = cell.row;
        col = anchorCol = cell.col;
        epoch++;
        error = null;
        loadCell();
      });
    } on FormatException catch (e) {
      setState(() => error = e.message);
    }
  }

  Future<void> formatSelection() async {
    saveCell();
    final patch = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => DocumentTableFormatDialog(table: table, area: selection),
    );
    if (!mounted || patch == null || patch.isEmpty) return;
    try {
      final next = table.format(
        selection,
        columnWidth: patch['columnWidth'],
        equalColumns: patch['equalColumns'] == true,
        height: patch['height'],
        fill: patch['fill'],
        verticalAlign: patch['verticalAlign'],
        alignment: patch['alignment'],
        indentTwips: patch['indentTwips'],
        header: patch['header'],
        cantSplit: patch['cantSplit'],
      );
      setState(() {
        node = next;
        error = null;
      });
    } on FormatException catch (e) {
      setState(() => error = e.message);
    }
  }

  Future<void> convertRows() async {
    saveCell();
    final area = selection;
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => DocumentTableConversionDialog(
        table: node,
        firstRow: area.top,
        lastRow: area.bottom,
        applyTableEdits: true,
      ),
    );
    if (!mounted || result == null) return;
    Navigator.pop(context, result);
  }

  Future<void> sortRows() async {
    saveCell();
    final result = await showDialog<TableSortResult>(
      context: context,
      builder: (_) =>
          DocumentTableSortDialog(table: table, selection: selection),
    );
    if (!mounted || result == null || sameDocumentContent(node, result.node)) {
      return;
    }
    retireEditor();
    draft.invalidate();
    setState(() {
      node = result.node;
      row = anchorRow = result.order.indexOf(row);
      col = anchorCol = table.at(row, col).col;
      selectCells = false;
      epoch++;
      error = null;
      loadCell();
    });
  }

  @override
  void dispose() {
    editor.removeListener(saveCell);
    editor.dispose();
    for (final c in retired) {
      c.dispose();
    }
    tips.dispose();
    focus.dispose();
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Dialog(
    child: SizedBox(
      width: 900,
      height: 640,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Edit table',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                commandMenu<String>(
                  key: const Key('table-structure'),
                  tooltip: 'Rows and columns',
                  onSelected: command,
                  itemBuilder: (_) => [
                    for (final e in {
                      'rowBefore': 'Insert row above',
                      'rowAfter': 'Insert row below',
                      'columnBefore': 'Insert column left',
                      'columnAfter': 'Insert column right',
                      'deleteRows': 'Delete selected rows',
                      'deleteColumns': 'Delete selected columns',
                    }.entries)
                      PopupMenuItem(value: e.key, child: Text(e.value)),
                  ],
                  child: const Padding(
                    padding: EdgeInsets.all(10),
                    child: Text('Rows and columns ▾'),
                  ),
                ),
                FilterChip(
                  key: const Key('table-select-cells'),
                  label: const Text('Select cells'),
                  selected: selectCells,
                  onSelected: (v) => setState(() => selectCells = v),
                ),
                TextButton(
                  key: const Key('table-merge'),
                  onPressed: () => command('merge'),
                  child: const Text('Merge cells'),
                ),
                TextButton(
                  key: const Key('table-split'),
                  onPressed: () => command('split'),
                  child: const Text('Split cell'),
                ),
                TextButton(
                  key: const Key('table-format'),
                  onPressed: formatSelection,
                  child: const Text('Table properties'),
                ),
                TextButton(
                  key: const Key('table-convert-rows'),
                  onPressed: convertRows,
                  child: const Text('Convert rows to text'),
                ),
                TextButton.icon(
                  key: const Key('table-sort'),
                  onPressed: sortRows,
                  icon: const Icon(Icons.sort_by_alpha, size: 16),
                  label: const Text('Sort…'),
                ),
                Padding(
                  padding: const EdgeInsets.all(10),
                  child: Text(
                    '${table.rows.length} rows × ${table.columns} columns',
                  ),
                ),
              ],
            ),
            const Text(
              'Click a cell to edit it. Shift-click, or use Select cells, to extend the selection.',
              style: TextStyle(fontSize: 12),
            ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(error!, style: const TextStyle(color: Colors.red)),
              ),
            const SizedBox(height: 8),
            Expanded(
              child: ProofreadDraft(
                editorKey: ValueKey('table-rich-editor-$epoch'),
                source: widget.proofing,
                tips: tips,
                controller: editor,
                focusNode: focus,
                scrollController: scroll,
                config: q.QuillEditorConfig(
                  // Pinned Quill 11.6.0; retain imported numbering in the cell editor.
                  // ignore: experimental_member_use
                  customLeadingBlockBuilder: (node, config) {
                    final label = listLabels[node.documentOffset];
                    if (label == null) return null;
                    return SizedBox(
                      width: config.width,
                      child: OverflowBox(
                        fit: OverflowBoxFit.deferToChild,
                        alignment: AlignmentDirectional.topEnd,
                        minWidth: 0,
                        maxWidth: double.infinity,
                        child: Text(
                          label,
                          style: config.style,
                          maxLines: 1,
                          softWrap: false,
                        ),
                      ),
                    );
                  },
                  padding: const EdgeInsets.all(12),
                  customStyles: documentEditorStyles(),
                  textSpanBuilder: tips.decorate(),
                  transformLink: (link) => link,
                  onLaunchUrl: followLink,
                  customShortcuts: {...documentMarkShortcuts, ...linkShortcuts},
                  customActions: {
                    ...documentMarkActions(editor, focus),
                    ...documentLinkActions(editor, editLink, followLink),
                  },
                  embedBuilders: widget.embedBuilders,
                ),
                layout: (field, status) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      flex: 4,
                      child: SingleChildScrollView(
                        child: DocumentTableView(
                          node: node,
                          pictureModel: widget.pictureModel ?? widget.model,
                          selection: selection,
                          onCell: select,
                          // Accessible activation has no pointer event to refresh
                          // native modifiers. Range selection is an explicit action.
                          onAccessibleCell: (r, c) =>
                              select(r, c, extend: selectCells),
                          onExtendCell: (r, c) => select(r, c, extend: true),
                        ),
                      ),
                    ),
                    const Divider(height: 24),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Row ${row + 1}, column ${col + 1}',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                        TextButton(
                          key: const Key('table-edit-cell'),
                          onPressed: () {
                            setState(() {
                              selectCells = false;
                              anchorRow = row;
                              anchorCol = col;
                            });
                            focus.requestFocus();
                          },
                          child: const Text('Edit cell'),
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        Expanded(
                          child: DocumentTextToolbar(
                            controller: editor,
                            focus: focus,
                            onLink: editLink,
                          ),
                        ),
                        TextButton(
                          key: const Key('table-styles'),
                          onPressed: widget.model == null || _stylePending
                              ? null
                              : editStyles,
                          child: const Text('Styles…'),
                        ),
                        TextButton.icon(
                          key: const Key('table-paragraph'),
                          onPressed: editParagraphFormat,
                          icon: const Icon(Icons.format_line_spacing, size: 16),
                          label: const Text('Paragraph…'),
                        ),
                      ],
                    ),
                    Expanded(
                      flex: 3,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          border: Border.all(color: const Color(0xffb9c1cc)),
                        ),
                        child: field,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        if (status != null) Expanded(child: status),
                        TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('Cancel'),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          key: const Key('table-apply'),
                          onPressed: _applyRequested ? null : _applyTable,
                          child: Text(
                            _applyRequested
                                ? 'Applying style…'
                                : 'Apply changes',
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
