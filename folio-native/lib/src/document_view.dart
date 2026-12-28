import 'command_buttons.dart';
import 'document_references.dart';
import 'workspace_focus.dart';
import 'document_notes.dart';
import 'dart:async';
import 'dart:math' as math;
import 'document_case.dart' show documentText, wordAtCaret;
import 'document_fields.dart';
import 'document_formatting_marks.dart';
import 'document_links.dart';
import 'document_link_tips.dart';
import 'document_link_editor.dart';
import 'document_pictures.dart';
import 'format_painter.dart';
import 'format_painter_controls.dart';
import 'package:flutter/gestures.dart' show kPrimaryMouseButton;
import 'sheet_zoom.dart';
import 'document_page_setup.dart';
import 'document_revisions.dart';
import 'document_named_styles.dart';
import 'document_text_style.dart';
import 'document_highlighter.dart';
import 'document_run_format.dart';
import 'document_paragraph_format.dart';
import 'document_paragraph_dialog.dart';
import 'draft_text_field.dart';
import 'dart:convert';
import 'package:dart_quill_delta/dart_quill_delta.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show OverflowBoxFit;
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart' as q;
import 'document_codec.dart';
import 'document_clipboard.dart';
import 'document_bookmarks.dart';
import 'document_edit_tracking.dart';
import 'document_tabs.dart';
import 'document_styles.dart';
import 'document_tabs_dialog.dart';
import 'document_table_view.dart';
import 'document_tables.dart';
import 'document_table_conversion.dart';
import 'document_table_conversion_dialog.dart';
import 'document_lists.dart';
import 'document_list_rules.dart';
import 'core.dart';
import 'workbook_block.dart';
import 'proofreading.dart';
import 'search.dart';

/// Command/Ctrl with + and − zoom the document (W17.02).
class ZoomDocumentIntent extends Intent {
  final bool up;
  const ZoomDocumentIntent(this.up);
}

const documentZoomSteps = [10, 25, 50, 75, 100, 125, 150, 200, 300, 400, 500];

const documentZoomShortcuts = <ShortcutActivator, Intent>{
  SingleActivator(LogicalKeyboardKey.equal, meta: true): ZoomDocumentIntent(
    true,
  ),
  SingleActivator(LogicalKeyboardKey.equal, control: true): ZoomDocumentIntent(
    true,
  ),
  SingleActivator(LogicalKeyboardKey.equal, meta: true, shift: true):
      ZoomDocumentIntent(true),
  SingleActivator(LogicalKeyboardKey.equal, control: true, shift: true):
      ZoomDocumentIntent(true),
  SingleActivator(LogicalKeyboardKey.numpadAdd, meta: true): ZoomDocumentIntent(
    true,
  ),
  SingleActivator(LogicalKeyboardKey.numpadAdd, control: true):
      ZoomDocumentIntent(true),
  SingleActivator(LogicalKeyboardKey.minus, meta: true): ZoomDocumentIntent(
    false,
  ),
  SingleActivator(LogicalKeyboardKey.minus, control: true): ZoomDocumentIntent(
    false,
  ),
  SingleActivator(LogicalKeyboardKey.numpadSubtract, meta: true):
      ZoomDocumentIntent(false),
  SingleActivator(LogicalKeyboardKey.numpadSubtract, control: true):
      ZoomDocumentIntent(false),
};

class _ShowCorrections extends Intent {
  const _ShowCorrections();
}

class UndoWorkspace extends Intent {
  final bool redo;
  const UndoWorkspace([this.redo = false]);
}

class DocumentView extends StatefulWidget {
  final q.QuillController controller;
  final VoidCallback undo, redo;
  final VoidCallback? onBookmarks;
  final Future<void> Function()? onFlush;
  final Future<void> Function(Map<String, dynamic>)? onInsertPicture;
  final bool Function()? isActive;
  final WorkspaceModel? model;
  final void Function(String)? onContextAction;
  final void Function(String, String)? onOpenSource;
  final String ribbon;
  final ProofreadingController? proofreading;
  final void Function(WritingIssue, String)? onWritingFix;
  final void Function(WritingIssue)? onLearnWord;

  /// The zoom percentage, shared with the status bar.
  final ValueNotifier<int>? zoom;
  final bool draft;
  const DocumentView({
    this.draft = false,
    super.key,
    required this.controller,
    required this.undo,
    required this.redo,
    this.onBookmarks,
    this.onFlush,
    this.onInsertPicture,
    this.isActive,
    this.model,
    this.onContextAction,
    this.onOpenSource,
    this.ribbon = 'Home',
    this.proofreading,
    this.onWritingFix,
    this.onLearnWord,
    this.zoom,
  });
  @override
  State<DocumentView> createState() => DocumentViewState();
}

class DocumentViewState extends State<DocumentView> {
  final _tips = DocumentLinkTips();
  final _focus = EditorSurfaceFocus(), _scroll = ScrollController();

  /// Restore keyboard input without moving the caret or changing a selection.
  void requestEditorFocus() => _focus.requestFocus();
  final _editorKey = GlobalKey<q.EditorState>();

  // Zoom is kept per document for the session; Word doesn't save it.
  static final _zooms = <Object?, int>{};
  final _ownZoom = ValueNotifier<int>(100);
  ValueNotifier<int> get zoom => widget.zoom ?? _ownZoom;
  Object? _zoomDocument = const Object();
  Size? _viewport;

  void _restoreZoom() {
    final id = model?.workspace['id'];
    if (id == _zoomDocument) return;
    _zoomDocument = id;
    final saved = _zooms[id] ?? 100;
    if (zoom.value == saved) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) zoom.value = saved;
    });
  }

  void setZoom(int percent) {
    final value = clampZoom(percent, max: documentZoomSteps.last);
    _zooms[_zoomDocument] = value;
    zoom.value = value;
  }

  DocumentPageGeometry get _geometry =>
      DocumentPageGeometry.fromDocument(model?.workspace['document'] as Map?);

  /// Page Width: the page fills the view's width.
  void zoomToPageWidth() {
    final view = _viewport;
    if (view == null) return;
    setZoom(((view.width - 48) / _geometry.width * 100).floor());
  }

  /// Whole Page: one page fits the view.
  void zoomToWholePage() {
    final view = _viewport;
    if (view == null) return;
    final g = _geometry;
    setZoom(
      (math.min((view.width - 48) / g.width, (view.height - 64) / g.height) *
              100)
          .floor(),
    );
  }

  /// Format Painter: the copied formatting, and whether it stays on for
  /// more than one selection (a double-click) until Esc.
  PaintedFormat? painter;
  bool painterSticky = false;

  bool _explicitPainter = false;
  int? _paintPointer;
  String? _ink;
  bool get _painting => painter != null || _ink != null;
  void _useHighlighter(String? ink) {
    setState(() {
      _forgetPainter();
      _ink = ink;
    });
    _focus.requestFocus();
  }

  void startPainter({bool sticky = false, bool explicit = false}) {
    if (!controller.selection.isValid) return;
    setState(() {
      _forgetPainter();
      painter = captureFormat(
        controller.document.toDelta(),
        controller.selection,
      );
      painterSticky = sticky;
      _explicitPainter = explicit;
    });
    _focus.requestFocus();
  }

  void _forgetPainter() {
    painter = null;
    _ink = null;
    painterSticky = false;
    _explicitPainter = false;
    _paintPointer = null;
  }

  void stopPainter() {
    setState(_forgetPainter);
    _focus.requestFocus();
  }

  void _finishPaint(PointerUpEvent event) {
    if (event.pointer != _paintPointer) return;
    _paintPointer = null;
    final format = painter, ink = _ink;
    // Quill finishes the selection during pointer dispatch. Commit before
    // the next platform event so an immediate Undo targets this paint.
    scheduleMicrotask(() {
      if (mounted &&
          _painting &&
          painter == format &&
          _ink == ink &&
          _focus.hasFocus &&
          _paintPointer == null &&
          ModalRoute.of(context)?.isCurrent == true) {
        _paintSelection();
      }
    });
  }

  void _paintSelection() {
    final format = painter;
    if (_ink case final ink?) {
      final selection = controller.selection;
      final target = selection.isCollapsed
          ? wordAtCaret(documentText(controller.document.toDelta()), selection)
          : selection;
      if (target.isValid && !target.isCollapsed) {
        applyRunProperty(
          controller,
          'background',
          ink.isEmpty ? null : ink,
          target: target,
        );
      }
      return;
    }
    if (format == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Copy formatting first with $painterModifier+C.'),
        ),
      );
      return;
    }
    final selection = controller.selection;
    final delta = controller.document.toDelta();
    if (!selection.isValid) return;
    final target = selection.isCollapsed
        ? wordAtCaret(documentText(delta), selection)
        : selection;
    final change = paintFormat(delta, target, format);
    if (!painterSticky) setState(_forgetPainter);
    if (change.isNotEmpty) {
      controller.compose(change, selection, q.ChangeSource.local);
    }
    _focus.requestFocus();
  }

  /// Show/Hide ¶, for the session.
  bool showMarks = false;
  void toggleMarks() => setState(() => showMarks = !showMarks);

  Map<int, String> _listLabels = {};
  q.Document? _configuredDocument;
  void _listsChanged() {
    if (!identical(_configuredDocument, controller.document)) {
      configureDocumentLists(
        controller.document,
        styleCatalog: () =>
            model?.workspace['document']?['attrs']?['wordStyles'] as Map?,
        sectionBoundaries: () => {
          for (final section
              in model?.workspace['document']?['attrs']?['pageLayout']?['sections']
                      as List? ??
                  [])
            if (section['endOfficeId'] is String)
              section['endOfficeId'] as String,
        },
      );
      _configuredDocument = controller.document;
    }
    _listLabels = documentListLabels(controller.document.toDelta());
  }

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_tips.dismiss);
    _focus.addListener(_tips.dismiss);
    _listsChanged();
    controller.addListener(_listsChanged);
    controller.addListener(_tips.dismiss);
  }

  @override
  void didUpdateWidget(DocumentView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != controller) {
      _forgetPainter();
      _tips.dismiss();
      oldWidget.controller.removeListener(_tips.dismiss);
      controller.addListener(_tips.dismiss);
      oldWidget.controller.removeListener(_listsChanged);
      controller.addListener(_listsChanged);
    }
    _listsChanged();
  }

  Future<void> _numbering(String action) async {
    final selection = controller.selection;
    var start = 1, format = 'decimal';
    final lines = listLines(controller.document.toDelta());
    final current = lines
        .where((l) => selection.start >= l.start && selection.start <= l.end)
        .firstOrNull;
    if (current?.attrs['list'] != 'ordered') {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Select a numbered paragraph first.')),
      );
      return;
    }
    final n = numberingForLine(current!.attrs);
    final level = current.attrs['indent'] as int? ?? 0;
    final config = n?['levels']?[level] as Map?;
    format =
        config?['format'] as String? ??
        ['decimal', 'lowerLetter', 'lowerRoman'][level % 3];
    if (action == 'set') {
      final result = await showDialog<(int, String)>(
        context: context,
        builder: (_) => _NumberingDialog(
          start: config?['start'] as int? ?? 1,
          format: config?['format'] as String? ?? 'decimal',
        ),
      );
      if (result == null || !mounted) return;
      start = result.$1;
      format = result.$2;
    }
    try {
      final delta = changeNumbering(
        controller.document.toDelta(),
        selection.start,
        start: start,
        format: format,
        continuePrevious: action == 'continue',
        instance: 'folio-${DateTime.now().microsecondsSinceEpoch}',
      );
      controller.compose(delta, selection, q.ChangeSource.local);
      _focus.requestFocus();
    } on FormatException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  Future<void> editStyles() async {
    if (model == null) return;
    final selection = controller.selection;
    try {
      await model!.flush();
      final before = controller.document.toDelta();
      final data = await model!.core.call({'op': 'documentStyles'});
      if (!mounted) return;
      final document = model!.workspace['document'] as Map;
      final paths = selectedStylePaths(document, selection);
      final result = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (_) => DocumentStylesDialog(
          data: data,
          currentId: selectionStyleId(document, paths),
          paragraphs: paths.length,
        ),
      );
      if (result == null || !mounted) return;
      if (controller.document.toDelta() != before ||
          model!.revision != data['revision'] ||
          model!.workspace['id'] != data['workspaceId']) {
        throw const FormatException(
          'The document changed. Reopen Styles and try again.',
        );
      }
      await model!.mutate({
        'op': 'documentStyle',
        ...result,
        if (result['action'] == 'apply') 'paths': paths,
        'workspaceId': data['workspaceId'],
        'baseRevision': data['revision'],
      }, refreshDocument: true);
      controller.updateSelection(selection, q.ChangeSource.local);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e is FormatException ? e.message : '$e')),
        );
      }
    } finally {
      if (mounted) _focus.requestFocus();
    }
  }

  Future<void> editParagraphFormat() async {
    try {
      await model?.flush();
      if (!mounted) return;
      final selection = controller.selection;
      final before = controller.document.toDelta();
      final revision = model?.revision;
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
          formats: [for (final l in lines) paragraphFormatForAttrs(l.attrs)],
          sample: before.slice(lines.first.start, lines.first.end + 1),
        ),
      );
      if (patch == null || patch.isEmpty || !mounted) return;
      if (before != controller.document.toDelta() ||
          revision != model?.revision) {
        throw const FormatException(
          'The document changed. Reopen Paragraph and try again.',
        );
      }
      final change = changeParagraphFormat(before, selection, patch);
      if (change.isEmpty) return;
      if (model != null) {
        final document = deltaToDocument(
          before.compose(change),
          attributes: model!.workspace['document']['attrs'] as Map?,
        );
        await model!.mutate({
          'op': 'document',
          'document': document,
          'baseRevision': revision,
        }, refreshDocument: true);
      } else {
        controller.compose(change, selection, q.ChangeSource.local);
      }
      controller.updateSelection(selection, q.ChangeSource.local);
      _focus.requestFocus();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e is FormatException ? e.message : '$e')),
        );
      }
    }
  }

  Future<void> editTabStops() async {
    try {
      await model?.flush();
      if (!mounted) return;
      final selection = controller.selection;
      final before = controller.document.toDelta();
      final revision = model?.revision;
      final selected = listLines(before)
          .where(
            (l) =>
                l.end >= selection.start &&
                (selection.isCollapsed
                    ? l.start <= selection.start
                    : l.start < selection.end),
          )
          .toList();
      if (selected.isEmpty) return;
      // Reject preserved objects before opening a misleading paragraph preview.
      changeTabStops(before, selection, const []);
      final first = effectiveTabStops(
        listMetadata(selected.first.attrs['token'])['tabs'],
      );
      final firstStops = jsonEncode(first.map((s) => s.toJson()).toList());
      final oldInterval = model == null
          ? DocumentTabSettings.intervalOf(context)
          : documentTabInterval(model!.workspace['document']);
      final result = await showDialog<TabStopsResult>(
        context: context,
        builder: (_) => DocumentTabsDialog(
          stops: first,
          interval: oldInterval,
          paragraphCount: selected.length,
          sample: before.slice(selected.first.start, selected.first.end + 1),
          editDefault: model != null,
          mixed: selected
              .skip(1)
              .any(
                (l) =>
                    jsonEncode(
                      effectiveTabStops(
                        listMetadata(l.attrs['token'])['tabs'],
                      ).map((s) => s.toJson()).toList(),
                    ) !=
                    firstStops,
              ),
        ),
      );
      if (result == null || !mounted) return;
      if (before != controller.document.toDelta() ||
          revision != model?.revision) {
        throw const FormatException(
          'The document changed. Reopen Tab stops and try again.',
        );
      }
      final change = changeTabStops(before, selection, result.stops);
      if (change.isEmpty && oldInterval == result.interval) return;
      if (model != null) {
        final attrs = Map<String, dynamic>.from(
          model!.workspace['document']['attrs'] as Map? ?? {},
        );
        if (oldInterval != result.interval) {
          attrs['defaultTabStop'] = result.interval;
        }
        final document = deltaToDocument(
          before.compose(change),
          attributes: attrs.isEmpty ? null : attrs,
        );
        await model!.mutate({
          'op': 'document',
          'document': document,
          'baseRevision': revision,
        }, refreshDocument: true);
      } else {
        controller.compose(change, selection, q.ChangeSource.local);
      }
      controller.updateSelection(selection, q.ChangeSource.local);
      _focus.requestFocus();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e is FormatException ? e.message : '$e')),
        );
      }
    }
  }

  bool _pickingPicture = false;

  /// Capture the destination before crossing the system file picker. A
  /// delayed picker must never edit another tab, document, or selection.
  Future<void> insertPicture() async {
    await _insertPicture();
  }

  Future<bool> pastePicture(Uint8List bytes, {String alt = ''}) =>
      _insertPicture(bytes: bytes, alt: alt);

  Future<bool> _insertPicture({Uint8List? bytes, String alt = ''}) async {
    final target = model;
    final editor = controller;
    if (target == null ||
        editor.readOnly ||
        _pickingPicture ||
        widget.isActive?.call() == false) {
      return false;
    }
    _pickingPicture = true;
    try {
      final session = target.documentSession;
      final initialDoc = editor.document;
      final selection = editor.selection;
      final before = initialDoc.toDelta();
      final id = target.workspace['id'];
      void validateTarget() {
        if (!mounted ||
            !identical(target, model) ||
            target.workspace['id'] != id ||
            target.documentSession != session ||
            !identical(controller, editor) ||
            editor.readOnly ||
            widget.isActive?.call() == false ||
            !identical(editor.document, initialDoc) ||
            editor.selection != selection ||
            editor.document.toDelta() != before) {
          throw const FormatException(
            'The selection changed. Choose where to insert the picture again.',
          );
        }
      }

      await (widget.onFlush ?? target.flush)();
      validateTarget();
      final revision = target.revision;
      bytes ??= (await choosePictureFile())?.bytes;
      if (bytes == null || !mounted) return false;
      if (bytes.length > maxPictureBytes) {
        throw const FormatException('Pictures are limited to 10 MB.');
      }
      validateTarget();
      if (target.revision != revision) {
        throw const FormatException(
          'The document changed. Insert the picture again.',
        );
      }
      final start = selection.start.clamp(0, initialDoc.length - 1);
      final end = selection.end.clamp(start, initialDoc.length - 1);
      final change = Delta()
        ..retain(start)
        ..delete(end - start)
        ..insert({'folioImage': jsonEncode(pendingPicture(alt: alt))});
      final document = deltaToDocument(
        before.compose(change),
        attributes: target.workspace['document']['attrs'] as Map?,
      );
      final geometry = _geometry;
      final request = <String, dynamic>{
        'op': 'documentImageAdd',
        'document': document,
        'bytes': base64Encode(bytes),
        'textEdits': ?bookmarkDeltaEdits(before, change),
        'maxWidth': geometry.width - geometry.margins.horizontal,
        'baseRevision': revision,
        'workspaceId': id,
      };
      final insert = widget.onInsertPicture;
      if (insert == null) {
        await target.mutate(request, refreshDocument: true);
      } else {
        await insert(request);
      }
      if (!mounted ||
          !identical(editor, controller) ||
          !identical(target, model) ||
          target.documentSession != session ||
          target.workspace['id'] != id ||
          widget.isActive?.call() == false) {
        return true;
      }
      // A later keystroke can arrive while a large picture is decoding.
      // Let the queued edit keep the user's new caret in that case.
      if (target.revision != revision + 1 ||
          editor.document.toDelta() !=
              documentToDelta(target.workspace['document'])) {
        return true;
      }
      editor.updateSelection(
        TextSelection.collapsed(
          offset: (start + 1).clamp(0, editor.document.length - 1),
        ),
        q.ChangeSource.local,
      );
      _focus.requestFocus();
      return true;
    } catch (e) {
      if (mounted && widget.isActive?.call() != false) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              e is FormatException
                  ? e.message
                  : e is StateError
                  ? e.message
                  : '$e',
            ),
          ),
        );
      }
      return false;
    } finally {
      _pickingPicture = false;
    }
  }

  /// The References menu (W10.03–W10.05, W11.01).
  Future<void> references(String choice) async {
    try {
      switch (choice) {
        case 'footnote' || 'endnote':
          await insertNote(context, controller, choice);
        case 'caption':
          await insertCaption(context, model!, controller);
        case 'crossReference':
          await insertCrossReference(context, model!, controller);
        case 'toc':
          await insertTableOfContents(model!, controller);
        case 'updateFields':
          await updateFields(model!);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e is FormatException ? e.message : '$e')),
        );
      }
    }
  }

  /// Insert or edit the hyperlink at the selection (Ctrl/Cmd+K).
  Future<void> editLink() {
    _tips.dismiss();
    final editor = controller;
    return editDocumentLink(
      context: context,
      editor: editor,
      focus: _focus,
      body: model,
      current: () => mounted && controller == editor,
    );
  }

  /// Follows [href]: web and mail links open outside Folio, and a link to a
  /// bookmark moves the caret there.
  Future<void> followLink(String href) async {
    _tips.dismiss();
    void say(String message) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
      }
    }

    switch (linkKind(href)) {
      case LinkKind.internal:
        final target = model;
        final session = target?.documentSession;
        try {
          await target?.flush();
        } catch (_) {
          say('Could not prepare this link. Save your edits and try again.');
          return;
        }
        if (!mounted || model != target || model?.documentSession != session) {
          return;
        }
        final document = model?.workspace['document'] as Map?;
        final name = href.substring(1).toLowerCase();
        final bookmark = document == null
            ? null
            : documentBookmarks(document)
                  .where((b) => (b['name'] as String).toLowerCase() == name)
                  .firstOrNull;
        if (bookmark == null) {
          say('This link\'s destination is no longer in the document.');
          return;
        }
        await revealBookmark(document!, bookmark);
      case LinkKind.web || LinkKind.mail || LinkKind.blocked:
        await openDocumentAddress(context, href);
    }
  }

  void reveal(int start, int end, {bool requestFocus = false}) {
    if (requestFocus) _focus.requestFocus();
    final limit = controller.document.length - 1;
    controller.updateSelection(
      TextSelection(
        baseOffset: start.clamp(0, limit),
        extentOffset: end.clamp(0, limit),
      ),
      q.ChangeSource.local,
    );
    revealCaret(start);
  }

  void revealCaret(int start) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final limit = controller.document.length - 1;
      final render = _editorKey.currentState?.renderEditor;
      if (render == null) return;
      render.showOnScreen(
        rect: render
            .getLocalRectForCaret(TextPosition(offset: start.clamp(0, limit)))
            .inflate(24),
        duration: const Duration(milliseconds: 150),
      );
    });
  }

  Future<void> revealBookmark(Map document, Map bookmark) async {
    final locations = DocumentBookmarkIndex(document);
    final start = bookmark['start'] as int, end = bookmark['end'] as int;
    final selected = locations.editorSelection(start, end);
    if (selected == null) {
      throw StateError('The bookmark destination is unavailable.');
    }
    reveal(selected.start, selected.end, requestFocus: true);
    final paragraph = locations.paragraph(start)!;
    final path = paragraph.path;
    final top = document['content'][path.first] as Map;
    if (!paragraph.embedded || top['type'] != 'table' || path.length < 4) {
      return;
    }
    final table = DocumentTable(top);
    final cell = table.cells
        .where((p) => p.row == path[1] && p.index == path[2])
        .firstOrNull;
    if (cell == null) return;
    final cellIndex = DocumentBookmarkIndex({
      'type': 'doc',
      'content': cell.cell['content'],
    });
    final localParagraph = cellIndex.atPath(path.sublist(3));
    if (localParagraph == null) return;
    final cellStart = paragraph.start - localParagraph.start;
    final cellEnd = cellIndex.text.length - 1;
    final selection = cellIndex.editorSelection(
      start - cellStart,
      (end - cellStart).clamp(0, cellEnd),
    );
    await FolioEmbedBuilder(model: model, onOpen: onOpenSource).editTableAt(
      context,
      controller,
      selected.start,
      top,
      cell.row,
      cell.col,
      initialSelection: selection,
    );
    if (mounted) _focus.requestFocus();
  }

  q.QuillController get controller => widget.controller;
  WorkspaceModel? get model => widget.model;
  String get ribbon => widget.ribbon;
  ProofreadingController? get proofreading => widget.proofreading;
  void Function(String)? get onContextAction => widget.onContextAction;
  void Function(String, String)? get onOpenSource => widget.onOpenSource;
  void Function(WritingIssue, String)? get onWritingFix => widget.onWritingFix;
  VoidCallback get undo => widget.undo;
  VoidCallback get redo => widget.redo;
  @override
  void dispose() {
    controller.removeListener(_listsChanged);
    controller.removeListener(_tips.dismiss);
    _tips.dispose();
    _ownZoom.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _showCorrections() async {
    final proof = proofreading;
    if (proof == null) return;
    final selection = controller.selection;
    if (!proof.isCurrent()) await proof.checkNow();
    if (!mounted || !_focus.hasFocus || selection != controller.selection) {
      return;
    }
    final issue = proof.atSelection(selection, includeEnd: true);
    final render = _editorKey.currentState?.renderEditor;
    if (issue == null || render == null) {
      onContextAction?.call('proofread');
      return;
    }
    final rect = render.getLocalRectForCaret(TextPosition(offset: issue.start));
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final anchor = render.localToGlobal(rect.bottomLeft, ancestor: overlay);
    final index = await showMenu<int>(
      context: context,
      popUpAnimationStyle: AnimationStyle.noAnimation,
      requestFocus: true,
      semanticLabel: 'Corrections for ${issue.text}',
      position: RelativeRect.fromRect(
        anchor & Size.zero,
        Offset.zero & overlay.size,
      ),
      items: [
        PopupMenuItem<int>(
          enabled: false,
          child: Text(
            issue.text,
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        ),
        for (final (i, suggestion) in issue.suggestions.indexed)
          PopupMenuItem<int>(
            key: Key('keyboard-correction-$i'),
            value: i,
            child: Text(
              suggestion.isEmpty ? 'Remove ${issue.text}' : suggestion,
              semanticsLabel: suggestion.isEmpty
                  ? 'Remove ${issue.text}'
                  : 'Replace ${issue.text} with $suggestion',
            ),
          ),
        const PopupMenuDivider(),
        const PopupMenuItem<int>(value: -1, child: Text('Ignore once')),
        if (issue.category == 'spelling' && widget.onLearnWord != null)
          const PopupMenuItem<int>(value: -2, child: Text('Add to dictionary')),
        const PopupMenuItem<int>(value: -3, child: Text('Spelling & grammar')),
      ],
    );
    if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
    if (_focus.canRequestFocus) _focus.requestFocus();
    if (index == null || !proof.includes(issue)) return;
    switch (index) {
      case -1:
        proof.ignore(issue);
      case -2:
        widget.onLearnWord?.call(issue);
      case -3:
        onContextAction?.call('proofread');
      default:
        onWritingFix?.call(issue, issue.suggestions[index]);
    }
  }

  Widget _contextMenu(BuildContext context, q.QuillRawEditorState raw) {
    final selection = controller.selection;
    final issue = proofreading?.atSelection(selection);
    final suggestions = <ContextMenuButtonItem>[
      if (issue != null) ...[
        for (final replacement in issue.suggestions.take(4))
          ContextMenuButtonItem(
            label: replacement.isEmpty ? 'Remove ${issue.text}' : replacement,
            onPressed: () {
              raw.hideToolbar();
              onWritingFix?.call(issue, replacement);
            },
          ),
        ContextMenuButtonItem(
          label: 'Ignore once',
          onPressed: () {
            raw.hideToolbar();
            if (proofreading?.includes(issue) == true) {
              proofreading?.ignore(issue);
            }
          },
        ),
        if (issue.category == 'spelling' && widget.onLearnWord != null)
          ContextMenuButtonItem(
            label: 'Add to dictionary',
            onPressed: () {
              raw.hideToolbar();
              widget.onLearnWord!(issue);
            },
          ),
      ],
    ];
    ContextMenuButtonItem action(String label, String name) =>
        ContextMenuButtonItem(
          label: label,
          onPressed: () {
            raw.hideToolbar();
            onContextAction?.call(name);
          },
        );
    final link = linkAt(controller.document.toDelta(), selection.start);
    ContextMenuButtonItem run(String label, VoidCallback onPressed) =>
        ContextMenuButtonItem(
          label: label,
          onPressed: () {
            raw.hideToolbar();
            onPressed();
          },
        );
    final editing = raw.contextMenuButtonItems.where((item) {
      if (!selection.isCollapsed && selection.isValid) return true;
      return item.type != ContextMenuButtonType.cut &&
          item.type != ContextMenuButtonType.copy;
    }).toList();
    if (controller case final FolioDocumentController rich
        when !rich.readOnly) {
      var paste = editing.indexWhere(
        (item) => item.type == ContextMenuButtonType.paste,
      );
      // An HTML-only or RTF-only pasteboard has no plain-text availability
      // flag. The native reader can still handle it.
      if (paste == -1) {
        paste = editing.length;
        editing.add(run('Paste', () => unawaited(rich.paste())));
      }
      editing.insert(
        paste + 1,
        run('Paste as Plain Text', () => unawaited(rich.paste(plain: true))),
      );
    }
    final actions = <ContextMenuButtonItem>[
      ...editing,
      if (link != null) ...[
        run('Open link', () => followLink(link)),
        if (!controller.readOnly) run('Edit link…', editLink),
        if (!controller.readOnly)
          run('Remove link', () {
            if (controller.readOnly || selection != controller.selection) {
              return;
            }
            final range = linkRangeAt(
              controller.document.toDelta(),
              selection.start,
            );
            if (range != null) {
              controller.compose(
                removeLinkDelta(range),
                selection,
                q.ChangeSource.local,
              );
            }
          }),
      ] else if (!controller.readOnly)
        run('Link…', editLink),
      action('New comment', 'comment'),
      action('Spelling & grammar', 'proofread'),
      action('Check grammar with AI', 'grammar'),
      action('Ask assistant', 'ask'),
      action('Use workbook data', 'workbook'),
    ];
    return AdaptiveTextSelectionToolbar(
      anchors: raw.contextMenuAnchors,
      children: [
        // Quill dismisses its overlay on a desktop outside pointer-down.
        // Its menu buttons must belong to the same tap region as the editor
        // so mouse-up can activate the suggestion before the menu is removed.
        for (final button in AdaptiveTextSelectionToolbar.getAdaptiveButtons(
          context,
          suggestions,
        ))
          TextFieldTapRegion(child: button),
        if (suggestions.isNotEmpty)
          const TextFieldTapRegion(
            child: Divider(
              key: Key('proofreading-menu-divider'),
              height: 13,
              thickness: 1,
              indent: 4,
              endIndent: 4,
              color: Color(0xffc5cbd3),
            ),
          ),
        for (final button in AdaptiveTextSelectionToolbar.getAdaptiveButtons(
          context,
          actions,
        ))
          TextFieldTapRegion(child: button),
      ],
    );
  }

  void insertTable() {
    final node = {
      'type': 'table',
      'content': List.generate(
        3,
        (r) => newDocumentTableRow(
          List.generate(
            3,
            (_) => {
              'type': r == 0 ? 'tableHeader' : 'tableCell',
              'attrs': {'colspan': 1, 'rowspan': 1},
              'content': [
                {'type': 'paragraph'},
              ],
            },
          ),
        ),
      ),
    };
    final index = controller.selection.baseOffset.clamp(
      0,
      controller.document.length - 1,
    );
    controller.replaceText(
      index,
      0,
      q.BlockEmbed('folioNode', jsonEncode(node)),
      TextSelection.collapsed(offset: index + 1),
    );
  }

  Future<void> convertSelectionToTable() async {
    try {
      final before = controller.document.toDelta();
      final selected = controller.selection;
      final captured = TextTableSelection(before, selected.start, selected.end);
      final result = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (_) => DocumentTableConversionDialog(selection: captured),
      );
      if (!mounted || result == null) return;
      if (jsonEncode(controller.document.toDelta()) != jsonEncode(before)) {
        throw const FormatException(
          'The document changed. Select the text and try again.',
        );
      }
      final edit = captured.replaceWith(result);
      controller.compose(
        edit.change,
        TextSelection.collapsed(offset: edit.caret),
        q.ChangeSource.local,
      );
      // Quill 11 transforms the prior selection in compose, ignoring the
      // requested caret. Collapse it explicitly so typing keeps the new table.
      controller.updateSelection(
        TextSelection.collapsed(
          offset: edit.caret.clamp(0, controller.document.length - 1),
        ),
        q.ChangeSource.local,
      );
      _focus.requestFocus();
    } on FormatException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    _restoreZoom();
    final page = DocumentPageGeometry.fromDocument(
      model?.workspace['document'] as Map?,
    );
    return Column(
      children: [
        Container(
          color: const Color(0xfffafafa),
          constraints: const BoxConstraints(minHeight: 84),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (ribbon == 'Home')
                DocumentTextToolbar(
                  controller: controller,
                  activeInk: _ink,
                  onInk: _useHighlighter,
                  focus: _focus,
                  styles: () =>
                      model?.workspace['document']?['attrs']?['wordStyles']
                          as Map?,
                ),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 4,
                children: [
                  TextButton(
                    key: const Key('document-styles'),
                    onPressed: model == null ? null : editStyles,
                    child: const Text('Styles…'),
                  ),
                  Tooltip(
                    message:
                        'Format Painter (double-click to keep it on, $painterModifier+C / V)',
                    child: Semantics(
                      button: true,
                      selected: painter != null,
                      child: InkWell(
                        key: const Key('document-format-painter'),
                        customBorder: const CircleBorder(),
                        onTap: () =>
                            painter == null ? startPainter() : stopPainter(),
                        onDoubleTap: () => startPainter(sticky: true),
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: Icon(
                            Icons.format_paint,
                            semanticLabel: 'Format Painter',
                            size: 19,
                            color: painter == null
                                ? null
                                : Theme.of(context).colorScheme.primary,
                          ),
                        ),
                      ),
                    ),
                  ),
                  commandButton(
                    key: const Key('document-formatting-marks'),
                    tooltip: 'Show/Hide ¶ (Ctrl+Shift+8)',
                    isSelected: showMarks,
                    onPressed: toggleMarks,
                    icon: const Icon(
                      Icons.format_textdirection_l_to_r,
                      size: 19,
                    ),
                  ),
                  commandButton(
                    key: const Key('document-link'),
                    tooltip: 'Link (Ctrl+K)',
                    onPressed: editLink,
                    icon: const Icon(Icons.link, size: 19),
                  ),
                  commandButton(
                    key: const Key('insert-picture'),
                    tooltip: 'Insert picture',
                    onPressed: model == null || controller.readOnly
                        ? null
                        : insertPicture,
                    icon: const Icon(Icons.image_outlined, size: 19),
                  ),
                  commandMenu<String>(
                    key: const Key('document-references'),
                    tooltip: 'References',
                    icon: const Icon(Icons.menu_book_outlined, size: 19),
                    onSelected: references,
                    itemBuilder: (context) => [
                      const PopupMenuItem(
                        value: 'footnote',
                        child: Text('Insert footnote'),
                      ),
                      const PopupMenuItem(
                        value: 'endnote',
                        child: Text('Insert endnote'),
                      ),
                      if (model != null) ...const [
                        PopupMenuDivider(),
                        PopupMenuItem(
                          value: 'caption',
                          child: Text('Insert caption…'),
                        ),
                        PopupMenuItem(
                          value: 'crossReference',
                          child: Text('Cross-reference…'),
                        ),
                        PopupMenuItem(
                          value: 'toc',
                          child: Text('Table of contents'),
                        ),
                        PopupMenuItem(
                          value: 'updateFields',
                          child: Text('Update fields'),
                        ),
                      ],
                    ],
                  ),
                  commandButton(
                    key: const Key('insert-table'),
                    tooltip: 'Insert table',
                    onPressed: insertTable,
                    icon: const Icon(Icons.table_chart_outlined, size: 19),
                  ),
                  TextButton(
                    key: const Key('text-to-table'),
                    onPressed: convertSelectionToTable,
                    child: const Text('Text to table'),
                  ),
                  TextButton.icon(
                    onPressed: () => onContextAction?.call('workbook'),
                    icon: const Icon(Icons.add_link, size: 17),
                    label: const Text('Workbook data'),
                  ),
                  commandMenu<String>(
                    key: const Key('document-numbering-menu'),
                    tooltip: 'Numbering',
                    onSelected: _numbering,
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: 'restart',
                        child: Text('Restart at 1'),
                      ),
                      PopupMenuItem(
                        value: 'continue',
                        child: Text('Continue previous list'),
                      ),
                      PopupMenuItem(
                        value: 'set',
                        child: Text('Set numbering…'),
                      ),
                    ],
                    child: const Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      child: Text('Numbering ▾'),
                    ),
                  ),
                  TextButton(
                    key: const Key('document-paragraph'),
                    onPressed: editParagraphFormat,
                    child: const Text('Paragraph…'),
                  ),
                  TextButton(
                    key: const Key('document-tab-stops'),
                    onPressed: editTabStops,
                    child: const Text('Tab stops…'),
                  ),
                  TextButton.icon(
                    key: const Key('document-bookmarks'),
                    onPressed: widget.onBookmarks,
                    icon: const Icon(Icons.bookmark_border, size: 17),
                    label: const Text('Bookmarks…'),
                  ),
                  TextButton.icon(
                    onPressed: () => onContextAction?.call('ask'),
                    icon: const Icon(Icons.auto_awesome, size: 17),
                    label: const Text('Ask about selection'),
                  ),
                ],
              ),
            ],
          ),
        ).inWorkspacePane(WorkspacePane.commands),
        if (_ink case final ink?)
          HighlightBar(
            key: const Key('document-highlight-status'),
            ink: ink,
            onStop: stopPainter,
          ).inWorkspacePane(WorkspacePane.commands),
        if (painter != null)
          PainterBar(
            key: const Key('document-painter-status'),
            sticky: painterSticky,
            explicit: _explicitPainter,
            accent: const Color(0xff1656a6),
            onApply: _paintSelection,
            onCancel: stopPainter,
          ).inWorkspacePane(WorkspacePane.commands),
        Expanded(
          child: ValueListenableBuilder<int>(
            valueListenable: zoom,
            builder: (context, percent, editor) => DocumentPageFrame(
              geometry: page,
              draft: widget.draft,
              zoom: percent / 100,
              onViewport: (size) => _viewport = size,
              child: Stack(
                children: [
                  Listener(
                    onPointerDown: (event) {
                      _tips.dismiss();
                      if (!_painting || _explicitPainter) return;
                      if (event.buttons == kPrimaryMouseButton) {
                        _paintPointer = event.pointer;
                      } else {
                        stopPainter();
                      }
                    },
                    onPointerCancel: (event) {
                      if (_paintPointer == event.pointer) _paintPointer = null;
                    },
                    onPointerUp: _finishPaint,
                    child: editor!,
                  ),
                  if (showMarks)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: FormattingMarksOverlay(
                          key: const Key('formatting-marks'),
                          controller: controller,
                          editorKey: _editorKey,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            child: q.QuillEditor.basic(
              key: const Key('document-editor'),
              focusNode: _focus,
              scrollController: _scroll,
              controller: controller,
              config: q.QuillEditorConfig(
                editorKey: _editorKey,
                // Our vendored Quill forwards custom shortcuts before its editor bindings.
                // ignore: experimental_member_use
                onKeyPressed: (event, _) {
                  if (event is KeyDownEvent) _tips.dismiss();
                  if (event is KeyDownEvent &&
                      event.logicalKey == LogicalKeyboardKey.escape) {
                    final raw = _editorKey.currentState;
                    if (raw?.selectionOverlay?.toolbar != null) {
                      raw!.hideToolbar();
                      return KeyEventResult.handled;
                    }
                    if (_painting) {
                      stopPainter();
                      return KeyEventResult.handled;
                    }
                  }
                  final command = painterCommand(event);
                  if (command != null) {
                    if (event is KeyDownEvent) {
                      switch (command) {
                        case PainterCommand.capture:
                          startPainter(sticky: true, explicit: true);
                        case PainterCommand.apply:
                          _paintSelection();
                      }
                    }
                    return KeyEventResult.handled;
                  }
                  final keyboard = HardwareKeyboard.instance;
                  if (controller case final FolioDocumentController rich
                      when event.logicalKey == LogicalKeyboardKey.keyV &&
                          (keyboard.isControlPressed ||
                              keyboard.isMetaPressed) &&
                          keyboard.isShiftPressed) {
                    if (event is KeyDownEvent) {
                      unawaited(rich.paste(plain: true));
                    }
                    return KeyEventResult.handled;
                  }
                  return null;
                },
                contextMenuBuilder: _contextMenu,
                scrollable: false,
                textSpanBuilder: _tips.decorate(proofreading?.spanBuilder),
                placeholder: 'Start writing…',
                onLaunchUrl: followLink,
                transformLink: (link) => link,
                // Pinned Quill 11.6.0; the callback has widget coverage.
                // ignore: experimental_member_use
                customLeadingBlockBuilder: (node, config) {
                  final label = _listLabels[node.documentOffset];
                  if (label == null) return null;
                  return Container(
                    key: ValueKey('list-marker-${node.documentOffset}'),
                    width: config.width,
                    padding: EdgeInsetsDirectional.only(
                      end: config.padding ?? 0,
                    ),
                    alignment: AlignmentDirectional.topEnd,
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
                minHeight: page.contentHeight,
                customStyles: documentEditorStyles(),
                embedBuilders: [
                  const PageFieldEmbedBuilder(),
                  DocumentPictureBuilder(model: model),
                  const NoteEmbedBuilder(),
                  FolioEmbedBuilder(
                    model: model,
                    onOpen: onOpenSource,
                    onFollow: followLink,
                    tips: _tips,
                  ),
                ],
                customShortcuts: {
                  const SingleActivator(
                    LogicalKeyboardKey.f7,
                    includeRepeats: false,
                  ): const _ShowCorrections(),
                  const SingleActivator(
                    LogicalKeyboardKey.f10,
                    shift: true,
                    includeRepeats: false,
                  ): const _ShowCorrections(),
                  ...searchShortcuts,
                  ...bookmarkShortcuts,
                  ...documentMarkShortcuts,
                  ...linkShortcuts,
                  ...documentZoomShortcuts,
                  ...formattingMarkShortcuts,
                  const SingleActivator(LogicalKeyboardKey.keyZ, meta: true):
                      const UndoWorkspace(),
                  const SingleActivator(
                    LogicalKeyboardKey.keyZ,
                    meta: true,
                    shift: true,
                  ): const UndoWorkspace(
                    true,
                  ),
                },
                customActions: {
                  _ShowCorrections: CallbackAction<_ShowCorrections>(
                    onInvoke: (_) {
                      unawaited(_showCorrections());
                      return null;
                    },
                  ),
                  ...documentMarkActions(controller, _focus),
                  ToggleFormattingMarks: CallbackAction<ToggleFormattingMarks>(
                    onInvoke: (_) {
                      toggleMarks();
                      return null;
                    },
                  ),
                  ZoomDocumentIntent: CallbackAction<ZoomDocumentIntent>(
                    onInvoke: (intent) {
                      setZoom(
                        stepZoom(
                          zoom.value,
                          up: intent.up,
                          steps: documentZoomSteps,
                        ),
                      );
                      return null;
                    },
                  ),
                  ...documentLinkActions(controller, editLink, followLink),
                  UndoWorkspace: CallbackAction<UndoWorkspace>(
                    onInvoke: (intent) {
                      intent.redo ? redo() : undo();
                      return null;
                    },
                  ),
                },
              ),
            ).inWorkspacePane(WorkspacePane.editor),
          ),
        ),
      ],
    );
  }
}

class FolioEmbedBuilder extends q.EmbedBuilder {
  final WorkspaceModel? model;
  final void Function(String, String)? onOpen;
  final ValueChanged<String>? onFollow;
  final DocumentLinkTips? tips;
  // A header draft can read media without gaining access to body commands.
  final WorkspaceModel? pictureModel;
  FolioEmbedBuilder({
    this.model,
    this.pictureModel,
    this.onOpen,
    this.onFollow,
    this.tips,
  });
  @override
  String get key => 'folioNode';
  @override
  String toPlainText(q.Embed node) => nodeText(jsonDecode(node.value.data));
  @override
  Widget build(BuildContext context, q.EmbedContext embedContext) {
    final node = jsonDecode(embedContext.node.value.data) as Map;
    if (node['attrs']?['hiddenReviewMarker'] == true) {
      return const SizedBox.shrink();
    }
    if (node['type'] == 'workbookBlock' && model != null) {
      return WorkbookBlock(
        model: model!,
        attributes: node['attrs'],
        onOpen: onOpen,
      );
    }
    if (node['type'] == 'tableOfContents') {
      return TableOfContentsView(
        node: node,
        onUpdate: model == null ? null : () => updateFields(model!),
      );
    }
    if (node['type'] == 'table') {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            DocumentTableView(
              node: node,
              pictureModel: pictureModel ?? model,
              onFollow: onFollow,
              tips: tips,
              onCell: (row, col) =>
                  _editTable(context, embedContext, node, row, col),
              onResize:
                  embedContext.readOnly || embedContext.controller.readOnly
                  ? null
                  : (next) => _resizeTable(embedContext, node, next),
            ),
            Wrap(
              children: [
                TextButton(
                  key: const Key('table-to-text'),
                  onPressed: () => _convertTable(context, embedContext, node),
                  child: const Text(
                    'Convert to text',
                    style: TextStyle(fontSize: 10),
                  ),
                ),
                TextButton(
                  onPressed: () =>
                      _editTable(context, embedContext, node, 0, 0),
                  child: const Text(
                    'Edit table',
                    style: TextStyle(fontSize: 10),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }
    return Container(
      padding: const EdgeInsets.all(15),
      color: const Color(0xfff3f0e6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            node['attrs']?['label']?.toString() ??
                'Preserved ${node['type']} block',
            style: const TextStyle(fontSize: 10, color: Color(0xff978d76)),
          ),
          const SizedBox(height: 8),
          if (node['attrs']?['revisionPreview'] is List)
            RevisionPreview(
              spans: node['attrs']['revisionPreview'],
              selectable: false,
            )
          else if (node['attrs']?['previewPictures'] is List)
            DocumentBlockContent({
              'content': [node],
            }, pictureModel: pictureModel ?? model)
          else
            Text(nodeText(node), style: const TextStyle(fontSize: 14)),
        ],
      ),
    );
  }

  Future<void> _editTable(
    BuildContext context,
    q.EmbedContext embed,
    Map original,
    int row,
    int col,
  ) async {
    await editTableAt(
      context,
      embed.controller,
      embed.node.documentOffset,
      original,
      row,
      col,
    );
  }

  Future<void> editTableAt(
    BuildContext context,
    q.QuillController controller,
    int index,
    Map original,
    int row,
    int col, {
    TextSelection? initialSelection,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    final parentEditor = context
        .findAncestorStateOfType<q.QuillRawEditorState>();
    void changed() {
      if (messenger.mounted) {
        messenger.showSnackBar(
          const SnackBar(
            content: Text('The table changed. Reopen it and try again.'),
          ),
        );
      }
    }

    LogicalTextEdits? tableEdits;
    final initialDocument = controller.document;
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => DocumentTableDialog(
        node: original,
        model: model,
        row: row,
        col: col,
        initialSelection: initialSelection,
        onTextEdits: (edits) => tableEdits = edits,
        pictureModel: pictureModel ?? model,
        embedBuilders: [
          const PageFieldEmbedBuilder(),
          DocumentPictureBuilder(model: pictureModel ?? model),
          this,
        ],
      ),
    );
    if (context.mounted && parentEditor?.mounted == true) {
      parentEditor!.widget.config.focusNode.requestFocus();
    }
    if (result == null || jsonEncode(result) == jsonEncode(original)) return;
    // Do not replace another block if this document changed while the dialog was open.
    if (!identical(controller.document, initialDocument) ||
        index >= controller.document.length - 1) {
      changed();
      return;
    }
    final leaf = controller.document.querySegmentLeafNode(index).leaf;
    if (leaf is! q.Embed ||
        leaf.value.type != 'folioNode' ||
        leaf.value.data != jsonEncode(original)) {
      changed();
      return;
    }
    if (result['type'] == 'doc') {
      DocumentEditCapture.apply(
        controller,
        null,
        () => _replaceTableWithContent(controller, index, result),
      );
      return;
    }
    final offset = DocumentBookmarkIndex(
      deltaToDocument(controller.document.toDelta()),
    ).logicalOffset(index);
    DocumentEditCapture.apply(
      controller,
      tableEdits == null || offset == null
          ? null
          : [
              for (final edit in tableEdits!)
                {
                  ...edit,
                  'start': edit['start'] + offset,
                  'end': edit['end'] + offset,
                },
            ],
      () => controller.replaceText(
        index,
        1,
        q.BlockEmbed('folioNode', jsonEncode(result)),
        TextSelection.collapsed(offset: index + 1),
      ),
    );
  }

  /// A dragged border replaces the table in one Undo step.
  void _resizeTable(q.EmbedContext embed, Map original, Map next) {
    final controller = embed.controller;
    if (controller.readOnly || embed.readOnly || embed.node.parent == null) {
      return;
    }
    final index = embed.node.documentOffset;
    final leaf = controller.document.querySegmentLeafNode(index).leaf;
    if (!identical(leaf, embed.node) ||
        leaf is! q.Embed ||
        leaf.value.type != 'folioNode' ||
        leaf.value.data != jsonEncode(original)) {
      return;
    }
    final selection = controller.selection;
    DocumentEditCapture.apply(
      controller,
      null,
      () => controller.replaceText(
        index,
        1,
        q.BlockEmbed('folioNode', jsonEncode(next)),
        selection,
      ),
    );
  }

  Future<void> _convertTable(
    BuildContext context,
    q.EmbedContext embed,
    Map original,
  ) async {
    final before = embed.controller.document.toDelta();
    final index = embed.node.documentOffset;
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => DocumentTableConversionDialog(table: original),
    );
    if (!context.mounted || result == null) return;
    if (jsonEncode(embed.controller.document.toDelta()) != jsonEncode(before)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'The document changed. Try converting the table again.',
          ),
        ),
      );
      return;
    }
    _replaceTableWithContent(embed.controller, index, result);
  }

  void _replaceTableWithContent(
    q.QuillController controller,
    int index,
    Map result,
  ) {
    final replacement = documentToDelta(result);
    // The embed's mandatory newline is replaced along with the table itself.
    final edit = TableConversionEdit(index, 2, replacement);
    controller.compose(
      edit.change,
      TextSelection.collapsed(offset: edit.caret),
      q.ChangeSource.local,
    );
    controller.updateSelection(
      TextSelection.collapsed(
        offset: edit.caret.clamp(0, controller.document.length - 1),
      ),
      q.ChangeSource.local,
    );
  }
}

class _NumberingDialog extends StatefulWidget {
  final int start;
  final String format;
  const _NumberingDialog({required this.start, required this.format});
  @override
  State<_NumberingDialog> createState() => _NumberingDialogState();
}

class _NumberingDialogState extends State<_NumberingDialog> {
  late final value = TextEditingController(text: '${widget.start}');
  late String format = formats.containsKey(widget.format)
      ? widget.format
      : 'decimal';
  String? error;
  static const formats = {
    'decimal': '1, 2, 3',
    'lowerLetter': 'a, b, c',
    'upperLetter': 'A, B, C',
    'lowerRoman': 'i, ii, iii',
    'upperRoman': 'I, II, III',
  };
  @override
  void dispose() {
    value.dispose();
    super.dispose();
  }

  void apply() {
    final start = int.tryParse(value.text.trim());
    if (start == null || start < 0 || start > 2147483647) {
      setState(() => error = 'Enter a number from 0 to 2,147,483,647.');
      return;
    }
    Navigator.pop(context, (start, format));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Set numbering'),
    content: SizedBox(
      width: 320,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DropdownButtonFormField<String>(
            key: const Key('numbering-format'),
            initialValue: format,
            decoration: const InputDecoration(labelText: 'Number style'),
            items: [
              for (final entry in formats.entries)
                DropdownMenuItem(value: entry.key, child: Text(entry.value)),
            ],
            onChanged: (v) => setState(() => format = v!),
          ),
          const SizedBox(height: 16),
          draftTextField(
            key: const Key('numbering-start'),
            controller: value,
            autofocus: true,
            decoration: InputDecoration(
              labelText: 'Start at',
              errorText: error,
            ),
            onSubmitted: (_) => apply(),
          ),
          const SizedBox(height: 12),
          const Text(
            'Applies from this paragraph through the following list items.',
            style: TextStyle(fontSize: 12),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const Key('numbering-apply'),
        onPressed: apply,
        child: const Text('Apply'),
      ),
    ],
  );
}
