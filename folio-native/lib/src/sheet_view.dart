import 'command_buttons.dart';
import 'close_frame.dart';
import 'dart:async';
import 'dart:collection';
import 'sheet_entry_key.dart';
import 'format_painter_controls.dart';
import 'workspace_focus.dart';
import 'sheet_text_overflow.dart';
import 'sheet_data_bar.dart';
import 'sheet_icon_set.dart';
import 'draft_text_field.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, mapEquals;
import 'package:flutter/gestures.dart'
    show
        DragStartBehavior,
        GestureDisposition,
        PanGestureRecognizer,
        kPrimaryMouseButton;
import 'package:flutter/services.dart';
import 'package:flutter/semantics.dart';
import 'sparse_sheet_grid.dart';
import 'sheet_number_format.dart';
export 'sheet_number_format.dart' show displayCell, formatCellValue;
import 'sheet_number_format_dialog.dart';
import 'workbook_block.dart' show parseCell;
import 'table_controls.dart';
import 'sheet_font.dart';
import 'sheet_font_dialog.dart';
import 'sheet_alignment_dialog.dart';
import 'sheet_autofit.dart';
import 'sheet_column_metrics.dart';
import 'sheet_editing_keys.dart';
import 'sheet_navigation.dart';
import 'sheet_borders.dart';
import 'sheet_fills.dart';
import 'sheet_fill_dialog.dart';
import 'sheet_border_drawing.dart';
import 'sheet_fill_handle.dart';
import 'sheet_formula_point.dart';
import 'sheet_go_to.dart';
import 'sheet_zoom.dart';
import 'sheet_clipboard.dart';
import 'sheet_reviews.dart';
import 'sheet_validation_dialog.dart';
import 'sheet_conditional_dialog.dart';

String columnLabel(int col) {
  var n = col + 1;
  var text = '';
  while (n > 0) {
    n--;
    text = String.fromCharCode(65 + n % 26) + text;
    n = n ~/ 26;
  }
  return text;
}

String cellAddress(int row, int col) => '${columnLabel(col)}${row + 1}';

class SheetView extends StatefulWidget {
  final Map sheet;
  final Map calculated;

  /// A read-only reference grid has its own scrolling and frozen panes. The
  /// original sheet keeps the formula editor, selection and write callbacks.
  final SheetViewState? referenceOwner;
  final Widget Function(
    String sheetId,
    SheetViewState owner,
    GlobalKey<SheetViewState> key,
  )?
  referenceBuilder;
  final ValueChanged<String?>? onReferenceSheet;

  /// Dynamic-array formulas that spill: anchor → spilled range (X09.02).
  final Map spills;
  final Map formattedCells;
  final List conditionalWarnings;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic>)?
  onConditionalRange;
  final Future<void> Function(Map<String, dynamic>)? onConditionalFormat;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic>)?
  onConditionalCheck;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic>)?
  onNumberPreview;
  final int? revision;
  final int calculationGeneration;
  final String? workspaceId;
  final Future<void> Function(List<Map<String, dynamic>>) onChanges;
  final Future<Map<String, dynamic>> Function(
    Map<String, dynamic>,
  )? onEntryCheck,
      onValidationChoices;
  final Future<int> Function(Map<String, dynamic>)? onEntry;
  final Future<void> Function(Map<String, dynamic>)? onValidation;
  final void Function(String) onSelection;
  final Future<void> Function(String address, String? kind)? onReview;
  final Future<void> Function(String address)? onAudit;
  final Future<void> Function(String range)? onWatch;
  final Future<void> Function(
    List<String>,
    Map<String, dynamic>, {
    int? baseRevision,
  })?
  onFormat;
  final Future<void> Function(Map<String, dynamic>)? onFormatText;
  final Future<void> Function(Map<String, dynamic>)? onStructure;
  final Future<void> Function(Map<String, dynamic>)? onGeometry;
  final Future<void> Function(Map<String, dynamic>)? onView;
  final Future<void> Function(Map<String, dynamic>)? onFill;

  /// Home > Clear: `range` and `what` (all, formats, contents, notes or
  /// hyperlinks).
  final Future<void> Function(Map<String, dynamic>)? onClear;

  /// Changes the sheet's zoom, in percent (X05.03).
  final Future<void> Function(int percent)? onZoom;

  /// Borders: `range`, `preset`, `line` (style) and `color`.
  final Future<void> Function(Map<String, dynamic>)? onBorders;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic>)? onCopy;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic>)?
  onPainterCommand;
  final Future<void> Function(Map<String, dynamic>)? onPaste;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic>)?
  onCutCommand;
  final Future<void> Function(Map<String, dynamic>)? onTable;
  final Future<void> Function(Map<String, dynamic>)? onSortRange;
  final Future<void> Function(Map<String, dynamic>)? onAutoFilter;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic>)?
  onFilterChoices;

  /// The workbook's defined names, for the name box and Go To.
  final Future<List<Map>> Function()? onDefinedNames;

  /// Go to a reference on another sheet; returns false if there is none.
  final Future<bool> Function(SheetTarget target)? onGoToSheet;
  const SheetView({
    super.key,
    required this.sheet,
    required this.calculated,
    this.referenceOwner,
    this.referenceBuilder,
    this.onReferenceSheet,
    this.spills = const {},
    this.formattedCells = const {},
    this.conditionalWarnings = const [],
    this.onConditionalRange,
    this.onConditionalFormat,
    this.onConditionalCheck,
    this.onNumberPreview,
    this.revision,
    this.calculationGeneration = 0,
    this.workspaceId,
    required this.onChanges,
    required this.onSelection,
    this.onReview,
    this.onAudit,
    this.onWatch,
    this.onEntryCheck,
    this.onEntry,
    this.onValidation,
    this.onValidationChoices,
    this.onFormat,
    this.onFormatText,
    this.onStructure,
    this.onGeometry,
    this.onView,
    this.onFill,
    this.onClear,
    this.onBorders,
    this.onZoom,
    this.onCopy,
    this.onPainterCommand,
    this.onPaste,
    this.onCutCommand,
    this.onTable,
    this.onSortRange,
    this.onAutoFilter,
    this.onFilterChoices,
    this.onDefinedNames,
    this.onGoToSheet,
  });
  @override
  State<SheetView> createState() => SheetViewState();
}

class SheetViewState extends State<SheetView> {
  int _conditionalEpoch = 0;
  final _conditionalQueried = <String>{};
  final _conditionalPending = <String>{};
  final _conditionalDisplay = <String, Map>{};
  bool _conditionalScheduled = false;
  String? _conditionalViewError;

  Map? displayAt(String address) {
    final existing = widget.formattedCells[address] as Map?;
    if (existing != null) return existing;
    if (widget.onConditionalRange != null &&
        (widget.sheet['conditionalFormats'] as List? ?? []).isNotEmpty &&
        !_conditionalQueried.contains(address)) {
      _conditionalPending.add(address);
      if (!_conditionalScheduled) {
        _conditionalScheduled = true;
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _loadConditionalView(),
        );
      }
    }
    return _conditionalDisplay[address];
  }

  Future<void> _loadConditionalView() async {
    _conditionalScheduled = false;
    if (!mounted || _conditionalPending.isEmpty) return;
    final epoch = _conditionalEpoch;
    final cells = _conditionalPending.toList();
    _conditionalPending.clear();
    _conditionalQueried.addAll(cells);
    try {
      final result = await widget.onConditionalRange!({
        'sheetId': widget.sheet['id'],
        'baseRevision': widget.revision,
        'cells': cells,
      });
      if (!mounted || epoch != _conditionalEpoch) return;
      setState(() {
        if (_conditionalQueried.length > 4096) {
          _conditionalQueried.clear();
          _conditionalDisplay.clear();
          _conditionalQueried.addAll(cells);
        }
        for (final entry in (result['formatted'] as Map? ?? {}).entries) {
          _conditionalDisplay[entry.key as String] = entry.value as Map;
        }
        _conditionalViewError = (result['warnings'] as List?)?.firstOrNull
            ?.toString();
      });
    } catch (e) {
      if (mounted && epoch == _conditionalEpoch) {
        setState(() => _conditionalViewError = e.toString());
      }
    }
  }

  Future<void> editConditionalFormats() async {
    try {
      await flush();
      if (!mounted) return;
      final id = widget.sheet['id'], revision = widget.revision;
      final result = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (_) => SheetConditionalDialog(
          range: selectedRange,
          rules: widget.sheet['conditionalFormats'] as List? ?? [],
          extended: widget.sheet['extendedConditionalFormats'] == true,
          warnings: [
            ...widget.conditionalWarnings,
            if (_conditionalViewError != null) _conditionalViewError,
          ],
          onValidate: (request) async {
            await widget.onConditionalCheck?.call({
              'sheetId': id,
              'baseRevision': revision,
              ...request,
            });
          },
        ),
      );
      if (result == null) return;
      await widget.onConditionalFormat?.call({
        'sheetId': id,
        'baseRevision': revision,
        ...result,
      });
      if (mounted) gridFocus.requestFocus();
    } catch (e) {
      fail(e);
    }
  }

  static const _keyboardChannel = MethodChannel('folio/keyboard');
  Future<void> _syncDesktopGridFocus([bool? focused]) async {
    if (defaultTargetPlatform != TargetPlatform.macOS) return;
    try {
      await _keyboardChannel.invokeMethod<void>(
        'setGridFocused',
        focused ?? gridFocus.hasPrimaryFocus,
      );
    } on MissingPluginException {
      // Widget tests and hosts without the macOS window bridge.
    }
  }

  Timer? _announceSelection;
  void _scheduleSelectionAnnouncement() {
    _announceSelection?.cancel();
    if (defaultTargetPlatform != TargetPlatform.macOS ||
        !SemanticsBinding.instance.semanticsEnabled ||
        widget.referenceOwner != null) {
      return;
    }
    // AX exposes the new label on the group, but the macOS embedder
    // doesn't reliably emit a live-region event on arrow navigation.
    // Coalesce repeats and never speak a tab or sheet that lost focus.
    final target = (widget.workspaceId, widget.sheet['id']);
    _announceSelection = Timer(const Duration(milliseconds: 100), () {
      if (!mounted ||
          !gridFocus.hasPrimaryFocus ||
          editing ||
          target != (widget.workspaceId, widget.sheet['id']) ||
          !SemanticsBinding.instance.semanticsEnabled ||
          !MediaQuery.supportsAnnounceOf(context) ||
          !(ModalRoute.of(context)?.isCurrent ?? true)) {
        return;
      }
      unawaited(
        SemanticsService.sendAnnouncement(
          View.of(context),
          _selectionLabel(),
          Directionality.of(context),
        ),
      );
    });
  }

  void _gridFocusChanged() {
    _syncDesktopGridFocus();
    if (gridFocus.hasPrimaryFocus) {
      _scheduleSelectionAnnouncement();
    } else {
      _announceSelection?.cancel();
    }
    if (_paintDrag != null && !gridFocus.hasFocus && mounted) {
      setState(_dropPaintDrag);
    }
    if (_stroke != null && !gridFocus.hasFocus && mounted) {
      setState(_dropStroke);
    }
  }

  int get frozenRows =>
      (widget.sheet['frozenPane']?['rows'] as num?)?.toInt() ?? 0;
  int get frozenColumns =>
      (widget.sheet['frozenPane']?['columns'] as num?)?.toInt() ?? 0;
  int displayedFrozenRows = 0, displayedFrozenColumns = 0;
  int get pinnedRows => 1 + visibleRows.toVisible(displayedFrozenRows);
  int get pinnedColumns => 1 + visibleColumns.toVisible(displayedFrozenColumns);

  void restorePaneOrigin() {
    if (!mounted) return;
    final origin =
        widget.sheet['frozenPane']?['topLeftCell'] as String? ?? 'A1';
    final (r, c) = parseCell(origin);
    if (vertical.hasClients) {
      vertical.jumpTo(
        (rowLayout.offset(r) - rowLayout.offset(displayedFrozenRows)).clamp(
          0,
          vertical.position.maxScrollExtent,
        ),
      );
    }
    if (horizontal.hasClients) {
      horizontal.jumpTo(
        (columnLayout.offset(c) - columnLayout.offset(displayedFrozenColumns))
            .clamp(0, horizontal.position.maxScrollExtent),
      );
    }
  }

  Future<void> freezePanes(String action) async {
    try {
      await flush();
      await widget.onView?.call(
        action == 'unfreeze'
            ? {'action': 'unfreeze'}
            : {
                'action': 'freeze',
                'rows': action == 'topRow'
                    ? 1
                    : action == 'firstColumn'
                    ? 0
                    : row,
                'columns': action == 'firstColumn'
                    ? 1
                    : action == 'topRow'
                    ? 0
                    : col,
              },
      );
      if (mounted) gridFocus.requestFocus();
    } catch (e) {
      fail(e);
    }
  }

  Widget frozenGrid(Widget Function() buildGrid) => ZoomedViewport(
    zoom: zoomPercent / 100,
    builder: (constraints) {
      _gridScreenSize = Size(
        constraints.maxWidth * zoomPercent / 100,
        constraints.maxHeight * zoomPercent / 100,
      );
      // Retain the exact saved boundary even if this window cannot contain it.
      // Temporarily unpin an oversized axis rather than build millions of
      // pinned cells or conceal the entire editable viewport.
      final rowsFit =
          rowLayout.offset(frozenRows) + 32 + 64 < constraints.maxHeight;
      final columnsFit =
          columnLayout.offset(frozenColumns) + 43 + 64 < constraints.maxWidth;
      final overflow = !rowsFit || !columnsFit;
      displayedFrozenRows = rowsFit ? frozenRows : 0;
      displayedFrozenColumns = columnsFit ? frozenColumns : 0;
      return Column(
        children: [
          if (overflow)
            Container(
              key: const Key('frozen-pane-size-notice'),
              width: double.infinity,
              color: const Color(0xfffff3cd),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              child: const Text(
                'Frozen headings exceed this window. Oversized panes scroll temporarily; enlarge the window or unfreeze panes.',
                style: TextStyle(fontSize: 11),
              ),
            ),
          Expanded(
            child: MouseRegion(
              key: _sheetViewport,
              cursor: _borderTool == null
                  ? MouseCursor.defer
                  : SystemMouseCursors.precise,
              child: buildGrid(),
            ),
          ),
        ],
      );
    },
  );
  int row = 3, col = 1;
  late VisibleRows visibleRows;
  late VisibleColumns visibleColumns;
  late SheetAxisLayout rowLayout, columnLayout;
  double? dragExtent;
  int? dragIndex;
  bool dragRows = false;
  late SheetColumnMetrics columnMetrics;
  Map<String, dynamic>? _columnFont;
  void updateGeometry() {
    final font = normalSheetFont(widget.sheet);
    if (!mapEquals(font, _columnFont)) {
      _columnFont = font;
      columnMetrics = SheetColumnMetrics.fromFont(font);
    }
    visibleRows = VisibleRows(widget.sheet);
    visibleColumns = VisibleColumns(widget.sheet);
    rowLayout = SheetAxisLayout(
      visibleRows,
      widget.sheet['defaultRowHeight'] is num
          ? (widget.sheet['defaultRowHeight'] as num).toDouble() * 4 / 3
          : 32,
      {
        for (final e in (widget.sheet['rowHeights'] as Map? ?? {}).entries)
          int.parse(e.key) - 1: (e.value as num).toDouble() * 4 / 3,
      },
    );
    columnLayout = SheetAxisLayout(
      visibleColumns,
      widget.sheet['defaultColumnWidth'] is num
          ? columnMetrics.pixels(widget.sheet['defaultColumnWidth'] as num)
          : 122,
      {
        for (final e in (widget.sheet['columnWidths'] as Map? ?? {}).entries)
          int.parse(e.key) - 1: columnMetrics.pixels(e.value as num),
      },
    );
  }

  double rowExtent(int r) =>
      dragRows && dragIndex == r ? dragExtent! : rowLayout.extent(r);
  double columnExtent(int c) =>
      !dragRows && dragIndex == c ? dragExtent! : columnLayout.extent(c);
  List<Map> get tables => (widget.sheet['tables'] as List? ?? []).cast<Map>();
  Map? tableAt(int r, int c) {
    for (final table in tables) {
      if (TableArea.parse(table['range']).contains(r, c)) return table;
    }
    return null;
  }

  Map? get selectedTable => tableAt(row, col);
  int? rangeRow, rangeCol;

  /// Whole rows (Shift+Space, a row heading) or whole columns (Ctrl+Space,
  /// a column heading) spanned by the selection; both means the whole sheet.
  bool wholeRows = false, wholeColumns = false;

  /// A selected region that keeps the active cell inside it rather than at a
  /// corner (Ctrl+A over data). Cleared by the next selection.
  TableArea? regionSelection;
  bool get hasRangeSelection =>
      rangeRow != null || wholeRows || wholeColumns || regionSelection != null;

  /// The selected rectangle: the active cell and the anchor, widened to
  /// whole rows or columns when those are selected.
  TableArea get selectionArea {
    if (regionSelection != null) return regionSelection!;
    final anchorRow = rangeRow ?? row, anchorCol = rangeCol ?? col;
    return TableArea(
      wholeColumns ? 0 : (row < anchorRow ? row : anchorRow),
      wholeRows ? 0 : (col < anchorCol ? col : anchorCol),
      wholeColumns ? 1048575 : (row > anchorRow ? row : anchorRow),
      wholeRows ? 16383 : (col > anchorCol ? col : anchorCol),
    );
  }

  String get selectedRange {
    if (!hasRangeSelection) return selected;
    final area = selectionArea;
    return '${cellAddress(area.top, area.left)}:${cellAddress(area.bottom, area.right)}';
  }

  bool editing = false, chart = false, formulaExpanded = false;
  bool extendSelectionMode = false;
  bool formulaDirty = false;
  final cellController = TextEditingController(),
      formulaController = TextEditingController();
  final cellFocus = FocusNode(),
      gridFocus = EditorSurfaceFocus(),
      formulaFocus = FocusNode();
  final vertical = ScrollController(), horizontal = ScrollController();
  String get selected => cellAddress(row, col);

  /// The spilled range the active cell is in, and the formula's anchor.
  (TableArea, String)? get activeSpill {
    for (final MapEntry(:key, :value) in widget.spills.entries) {
      final area = TableArea.parse(value as String);
      if (area.contains(row, col)) return (area, key as String);
    }
    return null;
  }

  /// A blue outline around the active cell's spilled range, as in Excel.
  BoxDecoration? spillOutline(int r, int c) {
    final area = activeSpill?.$1;
    if (area == null || !area.contains(r, c)) return null;
    const side = BorderSide(color: Color(0xff2f6fd6), width: 1.2);
    return BoxDecoration(
      border: Border(
        top: r == area.top ? side : BorderSide.none,
        bottom: r == area.bottom ? side : BorderSide.none,
        left: c == area.left ? side : BorderSide.none,
        right: c == area.right ? side : BorderSide.none,
      ),
    );
  }

  String raw(String a) => widget.sheet['cells'][a]?.toString() ?? '';
  @override
  void initState() {
    super.initState();
    cellController.addListener(_draftChanged);
    formulaController.addListener(_draftChanged);
    updateGeometry();
    if (visibleRows.isHidden(row) && visibleRows.hidden.length < 1048576) {
      row = visibleRows.toPhysical(
        visibleRows
            .toVisible(row)
            .clamp(0, 1048575 - visibleRows.hidden.length),
      );
    }
    if (visibleColumns.isHidden(col) && visibleColumns.hidden.length < 16384) {
      col = visibleColumns.toPhysical(
        visibleColumns
            .toVisible(col)
            .clamp(0, 16383 - visibleColumns.hidden.length),
      );
    }
    formulaController.text = raw(selected);
    cellFocus.addListener(_blurCell);
    formulaFocus.addListener(_blurFormula);
    if (widget.referenceOwner == null) gridFocus.addListener(_gridFocusChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onSelection(selectedRange);
      restorePaneOrigin();
    });
  }

  int? _focusedEditSession;
  void _blurCell() {
    if (cellFocus.hasFocus) {
      _focusedEditSession = _editSession;
    } else if (editing && _focusedEditSession == _editSession) {
      // The previous cell's EditableText can detach after the queued next draft
      // has started. Its blur must not commit that new, unfinished draft.
      commit();
    }
  }

  void _blurFormula() {
    if (!formulaFocus.hasFocus) {
      if (!formulaDirty && _referenceId != null && _formulaCommit == null) {
        _endPointing();
      }
      commitFormula();
    } else if (!formulaDirty && !editing) {
      if (_borderTool != null) setState(_leaveBorders);
      editMode = EditMode.enter;
      _point = null;
    }
    _syncEditMode();
  }

  @override
  void didUpdateWidget(covariant SheetView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.workspaceId != widget.workspaceId ||
        oldWidget.sheet['id'] != widget.sheet['id'] ||
        (_acceptedEntry != null &&
            (widget.revision ?? 0) >= _acceptedEntry!.revision)) {
      _acceptedEntry = null;
    }
    if (oldWidget.revision != widget.revision ||
        oldWidget.workspaceId != widget.workspaceId) {
      _cut = null;
      _dropStroke();
      _dropPaintDrag();
    }
    if (oldWidget.workspaceId != widget.workspaceId) {
      _forgetPainter(oldWidget);
    }
    if (oldWidget.sheet['id'] != widget.sheet['id'] ||
        oldWidget.workspaceId != widget.workspaceId) {
      extendSelectionMode = false;
      _dropPaintDrag();
      _leaveBorders();
    }
    _overflowIndex = null;
    if (oldWidget.revision != widget.revision ||
        oldWidget.calculationGeneration != widget.calculationGeneration ||
        oldWidget.sheet['id'] != widget.sheet['id'] ||
        oldWidget.workspaceId != widget.workspaceId) {
      _conditionalEpoch++;
      _conditionalQueried.clear();
      _conditionalPending.clear();
      _conditionalDisplay.clear();
      _conditionalViewError = null;
    }
    final wasRows = visibleRows, wasColumns = visibleColumns;
    updateGeometry();
    if (oldWidget.sheet['id'] != widget.sheet['id'] ||
        !mapEquals(
          oldWidget.sheet['frozenPane'] as Map?,
          widget.sheet['frozenPane'] as Map?,
        )) {
      WidgetsBinding.instance.addPostFrameCallback((_) => restorePaneOrigin());
    }
    if (visibleRows.isHidden(row) &&
        !wasRows.isHidden(row) &&
        !editing &&
        visibleRows.hidden.length < 1048576) {
      row = visibleRows.toPhysical(
        visibleRows
            .toVisible(row)
            .clamp(0, 1048575 - visibleRows.hidden.length),
      );
      rangeRow = null;
      rangeCol = null;
      wholeRows = wholeColumns = false;
      regionSelection = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onSelection(selectedRange);
      });
    }
    if (visibleColumns.isHidden(col) &&
        !wasColumns.isHidden(col) &&
        !editing &&
        visibleColumns.hidden.length < 16384) {
      col = visibleColumns.toPhysical(
        visibleColumns
            .toVisible(col)
            .clamp(0, 16383 - visibleColumns.hidden.length),
      );
      rangeRow = null;
      rangeCol = null;
      wholeRows = wholeColumns = false;
      regionSelection = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onSelection(selectedRange);
      });
    }
    if (!formulaDirty &&
        (!formulaFocus.hasFocus ||
            oldWidget.sheet['id'] != widget.sheet['id'] ||
            oldWidget.workspaceId != widget.workspaceId)) {
      formulaController.text = raw(selected);
    }
  }

  void fail(Object e) {
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  bool validationHintDismissed = false;
  Map? validationAt(String cell) {
    final (r, c) = parseCell(cell);
    for (final rule
        in (widget.sheet['dataValidations'] as List? ?? const [])
            .whereType<Map>()) {
      for (final ref in '${rule['sqref'] ?? ''}'.split(RegExp(r'\s+'))) {
        try {
          final area = TableArea.parse(ref.replaceAll(r'$', ''));
          if (r >= area.top &&
              r <= area.bottom &&
              c >= area.left &&
              c <= area.right) {
            return rule;
          }
        } catch (_) {
          /* Unsupported imported ranges stay guarded in the core. */
        }
      }
    }
    return null;
  }

  bool get hasValidationDropdown {
    final rule = validationAt(selected);
    return widget.onValidationChoices != null &&
        widget.onEntry != null &&
        rule?['type'] == 'list' &&
        rule?['showDropDown'] != true;
  }

  Future<void> editValidation() async {
    try {
      await flush();
      final id = widget.sheet['id'], range = selectedRange;
      final area = TableArea.parse(range);
      final cell = cellAddress(area.top, area.left);
      final settings = await widget.onValidationChoices?.call({
        'sheetId': id,
        'address': cell,
        'settingsOnly': true,
      });
      if (!mounted || widget.sheet['id'] != id) return;
      final result = await showDialog<Map>(
        context: context,
        builder: (_) => SheetValidationDialog(
          range: range,
          rule: settings?['rule'] as Map?,
        ),
      );
      if (result == null) return;
      await widget.onValidation?.call({
        'sheetId': id,
        'range': range,
        'baseRevision': settings?['revision'] ?? widget.revision,
        ...Map<String, dynamic>.from(result),
      });
      if (mounted) {
        setState(() => validationHintDismissed = false);
        gridFocus.requestFocus();
      }
    } catch (e) {
      fail(e);
    }
  }

  // A model commit can finish before the next frame, especially when the
  // window is hidden. Only carry forward this editor's own acknowledged
  // value and revision. An unrelated edit must still fail the revision check.
  ({String address, String value, int revision})? _acceptedEntry;

  String _committedText(String address) {
    final entry = _acceptedEntry;
    return entry != null && entry.address == address
        ? entry.value
        : raw(address);
  }

  Future<String> enterValue(String a, String value, {int? revision}) async {
    if (widget.onEntry == null || widget.onEntryCheck == null) {
      await widget.onChanges([
        {'sheetId': widget.sheet['id'], 'address': a, 'value': value},
      ]);
      _overflowIndex = null;
      return 'accept';
    }
    final workspace = widget.workspaceId;
    final sheet = widget.sheet['id'];
    final previous = _acceptedEntry;
    final request = {
      'sheetId': sheet,
      'address': a,
      'value': value,
      'baseRevision':
          revision ??
          (previous?.address == a ? previous!.revision : widget.revision),
    };
    final checked = await widget.onEntryCheck!(request);
    if (!mounted) return 'retry';
    var allowInvalid = false;
    if (checked['valid'] != true && checked['shouldAlert'] == true) {
      final rule = checked['rule'] as Map? ?? const {};
      final override = checked['canOverride'] == true;
      final info = rule['errorStyle'] == 'information';
      final title = '${rule['errorTitle'] ?? ''}';
      final message = '${checked['reason'] ?? rule['error'] ?? ''}';
      final answer = await showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (context) => AlertDialog(
          key: const Key('validation-alert'),
          icon: Icon(
            override
                ? info
                      ? Icons.info_outline
                      : Icons.warning_amber
                : Icons.error_outline,
          ),
          title: Text(title.isEmpty ? 'Check this entry' : title),
          content: Text(
            message.isEmpty
                ? 'This value does not match the validation rule for $a.'
                : message,
          ),
          actions: [
            TextButton(
              key: const Key('validation-discard'),
              onPressed: () => Navigator.pop(context, 'discard'),
              child: const Text('Cancel entry'),
            ),
            if (!info || !override)
              TextButton(
                key: const Key('validation-retry'),
                onPressed: () => Navigator.pop(context, 'retry'),
                child: const Text('Edit value'),
              ),
            if (override)
              FilledButton(
                key: const Key('validation-override'),
                onPressed: () => Navigator.pop(context, 'accept'),
                child: const Text('Use anyway'),
              ),
          ],
        ),
      );
      if (answer != 'accept') return answer ?? 'retry';
      allowInvalid = true;
    }
    final accepted = await widget.onEntry!({
      ...request,
      'allowInvalid': allowInvalid,
    });
    if (mounted &&
        widget.workspaceId == workspace &&
        widget.sheet['id'] == sheet &&
        (widget.revision ?? 0) < accepted) {
      _acceptedEntry = (address: a, value: value, revision: accepted);
    }
    _overflowIndex = null;
    return 'accept';
  }

  bool _validationChoicesBusy = false;
  Future<void> chooseValidationValue() async {
    if (_validationChoicesBusy || !hasValidationDropdown) return;
    _validationChoicesBusy = true;
    try {
      await flush();
      final id = widget.sheet['id'], a = selected;
      final response = await widget.onValidationChoices!({
        'sheetId': id,
        'address': a,
      });
      if (!mounted || widget.sheet['id'] != id || selected != a) return;
      final choice = await showDialog<Map>(
        context: context,
        builder: (_) => ValidationChoicesDialog(
          choices: (response['values'] as List).cast<Map>(),
        ),
      );
      if (choice == null || !mounted || widget.sheet['id'] != id) return;
      final v = choice['value'];
      final input = v is String ? "'$v" : choice['label'] as String;
      await enterValue(a, input, revision: response['revision'] as int?);
      if (mounted) {
        formulaController.text = raw(selected);
        gridFocus.requestFocus();
      }
    } catch (e) {
      fail(e);
    } finally {
      _validationChoicesBusy = false;
    }
  }

  Future<bool>? _cellCommit, _formulaCommit;
  Future<bool> commit({bool keepEditing = false}) =>
      _cellCommit ??= _commitCell(
        keepEditing: keepEditing,
      ).whenComplete(() => _cellCommit = null);

  Future<bool> _commitCell({bool keepEditing = false}) async {
    if (!editing) return true;
    final value = cellController.text, a = selected;
    final session = _editSession;
    var discarded = false;
    final sheetId = widget.sheet['id'], workspaceId = widget.workspaceId;
    bool sameCell() =>
        mounted &&
        selected == a &&
        widget.sheet['id'] == sheetId &&
        widget.workspaceId == workspaceId;
    if (!formulaDirty) formulaController.text = value;
    if (value != _committedText(a)) {
      try {
        final outcome = await enterValue(a, value);
        if (outcome == 'retry') {
          if (sameCell()) {
            setState(() => editing = true);
            cellFocus.requestFocus();
          }
          return false;
        }
        if (outcome == 'discard') {
          discarded = true;
          cellController.text = _committedText(a);
          formulaController.text = _committedText(a);
        }
      } catch (e) {
        if (sameCell() && cellController.text == value) {
          setState(() => editing = true);
        }
        fail(e);
        return false;
      }
    }
    if (!keepEditing &&
        sameCell() &&
        session == _editSession &&
        (discarded || cellController.text == value)) {
      setState(() => editing = false);
    }
    return true;
  }

  Future<bool> commitFormula() => _formulaCommit ??= _commitFormula()
      .whenComplete(() => _formulaCommit = null);

  Future<bool> _commitFormula() async {
    if (!formulaDirty) return true;
    formulaDirty = false;
    final a = selected, value = formulaController.text;
    if (value == _committedText(a)) {
      _endPointing();
      return true;
    }
    try {
      final outcome = await enterValue(a, value);
      if (outcome == 'retry') {
        formulaDirty = true;
        formulaFocus.requestFocus();
        return false;
      }
      if (outcome == 'discard') formulaController.text = _committedText(a);
      if (mounted) _endPointing();
    } catch (e) {
      if (mounted && selected == a && formulaController.text == value) {
        formulaDirty = true;
      }
      fail(e);
      return false;
    }
    return true;
  }

  Future<bool> select(
    int r,
    int c, {
    bool requestFocus = true,
    bool extend = true,
    bool? shiftPressed,
  }) async {
    // A pending save may finish after Shift is released. Keep the intent of
    // this selection event instead of reading modifiers after the await.
    final selectionShift =
        shiftPressed ??
        (extendSelectionMode || HardwareKeyboard.instance.isShiftPressed);
    final scope = (widget.workspaceId, widget.sheet['id']);
    if (_flushTask != null) {
      try {
        await _flushTask;
      } catch (_) {
        return false;
      }
    }
    if (!await _waitForEntrySequence()) return false;
    if (!mounted || scope != (widget.workspaceId, widget.sheet['id'])) {
      return false;
    }
    return _select(
      r,
      c,
      requestFocus: requestFocus,
      extend: extend,
      shiftPressed: selectionShift,
    );
  }

  Future<bool> _select(
    int r,
    int c, {
    bool requestFocus = true,
    bool extend = true,
    bool? shiftPressed,
  }) async {
    final scope = (widget.workspaceId, widget.sheet['id']);
    if (!await commit()) return false;
    if (!mounted || scope != (widget.workspaceId, widget.sheet['id'])) {
      return false;
    }
    if (!await commitFormula()) return false;
    if (!mounted || scope != (widget.workspaceId, widget.sheet['id'])) {
      return false;
    }
    setState(() {
      if (!extend) extendSelectionMode = false;
      if (extend &&
          (shiftPressed ?? HardwareKeyboard.instance.isShiftPressed)) {
        rangeRow ??= row;
        rangeCol ??= col;
      } else {
        rangeRow = null;
        rangeCol = null;
        wholeRows = wholeColumns = false;
      }
      regionSelection = null;
      validationHintDismissed = false;
      row = r.clamp(0, 1048575);
      col = c.clamp(0, 16383);
      formulaController.text = raw(selected);
    });
    widget.onSelection(selectedRange);
    _scheduleSelectionAnnouncement();
    if (requestFocus) gridFocus.requestFocus();
    _revealPoint(r: row, c: col);
    return true;
  }

  void _revealPoint({required int r, required int c}) {
    void reveal(
      ScrollController scroll,
      SheetAxisLayout layout,
      int physical,
      int frozen,
      double heading,
    ) {
      if (!scroll.hasClients || physical < frozen) return;
      final pinnedExtent = layout.offset(frozen);
      final start = layout.offset(physical) - pinnedExtent;
      final extent = layout.extent(physical);
      final end = start + extent;
      final view = (scroll.position.viewportDimension - heading - pinnedExtent)
          .clamp(1.0, double.infinity);
      final target = start < scroll.offset || extent > view
          ? start
          : end > scroll.offset + view
          ? end - view
          : scroll.offset;
      scroll.jumpTo(target.clamp(0, scroll.position.maxScrollExtent));
    }

    reveal(vertical, rowLayout, r, displayedFrozenRows, 32);
    reveal(horizontal, columnLayout, c, displayedFrozenColumns, 43);
  }

  int _editSession = 0;
  void edit([String? initial]) {
    final session = ++_editSession;
    setState(() {
      if (painterToken != null || _capturingPainter) _forgetPainter();
      extendSelectionMode = false;
      _leaveBorders();
      editing = true;
      // Typing starts Enter mode, where arrows point in formulas; F2 and a
      // double-click start Edit mode, where they move the caret.
      editMode = initial == null ? EditMode.edit : EditMode.enter;
      _point = null;
      final text = initial ?? raw(selected);
      cellController.value = TextEditingValue(
        text: text,
        selection: initial == null
            ? TextSelection(baseOffset: 0, extentOffset: text.length)
            : TextSelection.collapsed(offset: text.length),
      );
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Enter, Escape, another selection, or disposal can precede this frame.
      // An old callback must not steal focus from a newer editor or a dialog.
      if (mounted &&
          editing &&
          session == _editSession &&
          gridFocus.hasPrimaryFocus) {
        cellFocus.requestFocus();
      }
    });
  }

  KeyEventResult _keyBeforeEditorAttachment(
    KeyEvent event, {
    SheetEntryKey? input,
  }) {
    if (input == null && _pointKey(event) == KeyEventResult.handled) {
      return KeyEventResult.handled;
    }
    final result = SheetEditingKeys.handle(
      event,
      controller: cellController,
      focus: cellFocus,
      onCommit: (r, c) => finishEditing(r, c),
      onCancel: cancelEditing,
      beforeAttachment: true,
      input: input,
    );
    if (result != KeyEventResult.ignored) return result;
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final keyboard = input ?? SheetEntryKey(event);
    if (keyboard.isMetaPressed || keyboard.isControlPressed) {
      return KeyEventResult.ignored;
    }
    final value = cellController.value;
    if (!value.selection.isValid || !value.composing.isCollapsed) {
      return KeyEventResult.ignored;
    }
    var start = value.selection.start, end = value.selection.end;
    final key = event.logicalKey;
    var text = event.character;
    if (key == LogicalKeyboardKey.backspace ||
        key == LogicalKeyboardKey.delete) {
      if (start == end) {
        if (key == LogicalKeyboardKey.backspace && start > 0) {
          start -= value.text.substring(0, start).characters.last.length;
        } else if (key == LogicalKeyboardKey.delete &&
            end < value.text.length) {
          end += value.text.substring(end).characters.first.length;
        }
      }
      text = '';
    } else if (text == null ||
        text.isEmpty ||
        text.runes.any((r) => r < 32 || r == 127)) {
      return KeyEventResult.ignored;
    }
    final updated = value.copyWith(
      text: value.text.replaceRange(start, end, text),
      selection: TextSelection.collapsed(offset: start + text.length),
      composing: TextRange.empty,
    );
    cellController.value = LengthLimitingTextInputFormatter(
      10000,
    ).formatEditUpdate(value, updated);
    return KeyEventResult.handled;
  }

  bool _finishingEdit = false;
  Completer<void>? _entryFinished;
  final _entryKeys = Queue<SheetEntryKey>();
  Future<void>? _entryDrain;
  Future<bool>? _entryNavigation;
  ({String? workspace, Object? sheet})? _entryContext;
  ({int rows, int columns})? _retryDirection;
  bool _entryPaused = false;
  bool _entryDetached = false;

  bool get _sameEntryContext =>
      !_entryDetached &&
      (_entryContext == null ||
          _entryContext ==
              (workspace: widget.workspaceId, sheet: widget.sheet['id']));

  Future<bool> _waitForEntrySequence() async {
    while (_finishingEdit || _entryDrain != null) {
      if (_finishingEdit) await _entryFinished!.future;
      if (_entryDrain != null) await _entryDrain;
    }
    return _entryKeys.isEmpty;
  }

  Future<void> _drainEntryKeys() =>
      _entryDrain ??= _drainEntries().whenComplete(() {
        _entryDrain = null;
      });

  Future<void> _drainEntries() async {
    while (mounted &&
        !_entryPaused &&
        _sameEntryContext &&
        _entryKeys.isNotEmpty) {
      final input = _entryKeys.removeFirst();
      _entryNavigation = null;
      if (editing && input.caretArrow) {
        // Wrapped lines and grapheme boundaries belong to EditableText. Wait
        // for its layout instead of approximating caret motion in the buffer.
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted || !_sameEntryContext) {
          _entryKeys.addFirst(input);
          _entryPaused = true;
          _entryDetached = true;
          break;
        }
        final focusContext = cellFocus.context;
        if (focusContext != null && focusContext.mounted) {
          final k = input.event.logicalKey;
          if (k == LogicalKeyboardKey.arrowLeft ||
              k == LogicalKeyboardKey.arrowRight) {
            Actions.maybeInvoke(
              focusContext,
              ExtendSelectionByCharacterIntent(
                forward: k == LogicalKeyboardKey.arrowRight,
                collapseSelection: !input.isShiftPressed,
              ),
            );
          } else {
            Actions.maybeInvoke(
              focusContext,
              ExtendSelectionVerticallyToAdjacentLineIntent(
                forward: k == LogicalKeyboardKey.arrowDown,
                collapseSelection: !input.isShiftPressed,
              ),
            );
          }
          continue;
        }
      }
      key(input.event, replay: input);
      if (_finishingEdit) await _entryFinished!.future;
      if (_entryNavigation != null) await _entryNavigation;
    }
    if (!mounted) return;
    if (_entryKeys.isEmpty) _entryContext = null;
    setState(() {});
  }

  void _discardQueuedTyping() {
    setState(() {
      _entryKeys.clear();
      _entryContext = null;
      _retryDirection = null;
      _entryPaused = false;
      _entryDetached = false;
    });
  }

  Future<void> _copyWaitingKeys() => Clipboard.setData(
    ClipboardData(
      text: _entryKeys
          .map(
            (input) => input.text
                ? input.event.character!
                : '\n[${input.isShiftPressed ? 'Shift+' : ''}${input.isAltPressed ? 'Alt+' : ''}${input.event.logicalKey.keyLabel}]\n',
          )
          .join(),
    ),
  );

  Future<void> finishEditing(
    int rows,
    int columns, {
    bool formula = false,
  }) async {
    if (_finishingEdit) return;
    if (!_sameEntryContext) {
      setState(() => _entryPaused = true);
      return;
    }
    _finishingEdit = true;
    _entryFinished = Completer<void>();
    final address = selected,
        sheetId = widget.sheet['id'],
        workspaceId = widget.workspaceId;
    final direction = _retryDirection ?? (rows: rows, columns: columns);
    var advanced = false;
    try {
      final success = formula ? await commitFormula() : await commit();
      if (!mounted ||
          selected != address ||
          widget.sheet['id'] != sheetId ||
          widget.workspaceId != workspaceId ||
          !_sameEntryContext) {
        _entryPaused = true;
        _entryDetached = _entryKeys.isNotEmpty;
        return;
      }
      if (!success) {
        if (_entryKeys.isNotEmpty) {
          _entryPaused = true;
          _retryDirection = direction;
        }
        (formula ? formulaFocus : cellFocus).requestFocus();
        return;
      }
      // The accepted edit may have changed revision, filters and geometry.
      // Install the model's new widget snapshot before validating the next cell.
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted ||
          selected != address ||
          widget.sheet['id'] != sheetId ||
          widget.workspaceId != workspaceId ||
          !_sameEntryContext) {
        _entryPaused = true;
        _entryDetached = _entryKeys.isNotEmpty;
        return;
      }
      advanced = await _select(
        direction.rows == 0 ? row : visibleRows.next(row, direction.rows),
        direction.columns == 0
            ? col
            : visibleColumns.next(col, direction.columns),
        extend: false,
      );
      if (advanced) {
        _entryPaused = false;
        _retryDirection = null;
      }
    } finally {
      _finishingEdit = false;
      _entryFinished!.complete();
      if (mounted) {
        setState(() {});
        if (advanced && _entryKeys.isNotEmpty) unawaited(_drainEntryKeys());
      }
    }
  }

  void cancelEditing({bool formula = false}) {
    if (_finishingEdit) return;
    _endPointing();
    if (formula) {
      formulaDirty = false;
      formulaController.text = raw(selected);
    } else {
      setState(() => editing = false);
    }
    gridFocus.requestFocus();
    if (_entryPaused && _sameEntryContext && _retryDirection != null) {
      final direction = _retryDirection!;
      unawaited(
        finishEditing(direction.rows, direction.columns, formula: formula),
      );
    }
  }

  bool _clipboardBusy = false;
  ({String token, String sheet, String label, TableArea area})? _cut;

  Future<void> cut() async {
    if (_clipboardBusy || widget.onCutCommand == null) return;
    _clipboardBusy = true;
    final sheet = widget.sheet['id'] as String;
    final area = selectionArea, range = selectedRange;
    final scope = widget.workspaceId;
    final label = "${widget.sheet['name']}!$range";
    final command = widget.onCutCommand!;
    String? captured;
    try {
      await flush();
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted ||
          widget.sheet['id'] != sheet ||
          widget.workspaceId != scope) {
        return;
      }
      final revision = widget.revision;
      final result = await command({
        'op': 'cutCells',
        'sheetId': sheet,
        'range': range,
        'workspaceId': scope,
        'baseRevision': revision,
      });
      captured = result['token'] as String;
      if (!mounted) return;
      setState(() {
        _cut = null;
        _forgetPainter();
      });
      if (widget.workspaceId != scope || widget.revision != revision) return;
      await SheetClipboard.write(result, requireToken: true);
      if (!mounted ||
          widget.workspaceId != scope ||
          widget.revision != revision) {
        return;
      }
      setState(() {
        _leaveBorders();
        _cut = (
          token: result['token'] as String,
          sheet: sheet,
          label: label,
          area: area,
        );
        extendSelectionMode = false;
      });
      captured = null;
      gridFocus.requestFocus();
    } catch (e) {
      fail(e);
    } finally {
      _clipboardBusy = false;
      if (captured != null) await _releaseCut(command, captured);
    }
  }

  Future<void> _releaseCut(
    Future<Map<String, dynamic>> Function(Map<String, dynamic>) command,
    String token,
  ) async {
    try {
      await command({'op': 'cancelCut', 'token': token});
    } catch (e) {
      if (mounted) fail(e);
    }
  }

  void cancelCut() {
    final token = _cut?.token;
    if (token == null) return;
    setState(() => _cut = null);
    unawaited(_releaseCut(widget.onCutCommand!, token));
    gridFocus.requestFocus();
  }

  BoxDecoration? _cutOutline(int r, int c) {
    final cut = _cut;
    if (cut == null ||
        cut.sheet != widget.sheet['id'] ||
        !cut.area.contains(r, c)) {
      return null;
    }
    return _rangeOutline(cut.area, r, c, const Color(0xff126944));
  }

  BoxDecoration? _rangeOutline(TableArea? a, int r, int c, Color color) {
    if (a == null || !a.contains(r, c)) return null;
    final edge = BorderSide(color: color, width: 2);
    return BoxDecoration(
      border: Border(
        top: r == a.top ? edge : BorderSide.none,
        bottom: r == a.bottom ? edge : BorderSide.none,
        left: c == a.left ? edge : BorderSide.none,
        right: c == a.right ? edge : BorderSide.none,
      ),
    );
  }

  Future<void> _move(Map<String, dynamic> action) async {
    final token = action['token'];
    if (_cut == null || _cut?.token != token) {
      fail('This cut selection is no longer active. Cut the cells again.');
      return;
    }
    bool current() =>
        mounted &&
        _cut?.token == token &&
        widget.workspaceId == action['workspaceId'] &&
        widget.sheet['id'] == action['sheetId'] &&
        widget.revision == action['baseRevision'] &&
        selectedRange == action['range'];
    if (!current()) return;
    final plan = await widget.onCutCommand!({'op': 'previewMove', ...action});
    if (!current()) return;
    final count = plan['replaceCount'] as int;
    final destination = plan['range'] as String;
    final linked = plan['linkedCount'] as int? ?? 0;
    final confirm = count > 0 || linked > 0;
    if (confirm && mounted) {
      final location = "${plan['sheetName']}!$destination";
      final message = [
        if (count > 0)
          "$location contains ${count == 1 ? 'one cell' : '$count cells'} with data, formatting or comments. Moving here will replace ${count == 1 ? 'it' : 'them'}.",
        if (linked > 0)
          "Moving to $location will update ${linked == 1 ? 'a linked table or value' : '$linked linked tables or values'} in your document.",
      ].join('\n\n');
      final replace = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            count > 0 ? 'Replace existing cells?' : 'Update linked content?',
          ),
          content: Text(message),
          actions: [
            TextButton(
              autofocus: true,
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const Key('replace-moved-cells'),
              onPressed: () => Navigator.pop(context, true),
              child: Text(count > 0 ? 'Replace' : 'Move'),
            ),
          ],
        ),
      );
      if (!current()) return;
      if (replace != true) {
        gridFocus.requestFocus();
        return;
      }
    }
    // A clipboard owner can change while the overwrite dialog is open.
    final last = await SheetClipboard.read();
    if (!current()) return;
    if (last?['token'] != token) {
      cancelCut();
      fail('The clipboard changed. No cells moved.');
      return;
    }
    final cut = _cut!;
    final a = cut.area;
    await widget.onPaste!({
      ...action,
      'move': true,
      'replace': confirm,
      'fromSheetId': cut.sheet,
      'fromRange':
          '${cellAddress(a.top, a.left)}:${cellAddress(a.bottom, a.right)}',
    });
    if (!mounted ||
        widget.sheet['id'] != action['sheetId'] ||
        widget.workspaceId != action['workspaceId']) {
      return;
    }
    setState(() => _cut = null);
    if (selectedRange == action['range']) {
      final target = parseTarget(destination);
      if (target != null) await selectTarget(target);
    }
    if (mounted) gridFocus.requestFocus();
  }

  Future<void> copy() async {
    if (_clipboardBusy || widget.onCopy == null) return;
    _clipboardBusy = true;
    final id = widget.sheet['id'], range = selectedRange;
    try {
      await flush();
      if (!mounted || widget.sheet['id'] != id) return;
      final copied = await widget.onCopy!({
        'sheetId': id,
        'range': range,
        'sourceDefaultColumnWidth':
            widget.sheet['defaultColumnWidth'] ??
            columnMetrics.fitPixels(columnLayout.defaultExtent),
      });
      if (mounted) {
        setState(() {
          _cut = null;
          _forgetPainter();
        });
      }
      await SheetClipboard.write(copied);
      if (mounted) gridFocus.requestFocus();
    } catch (e) {
      fail(e);
    } finally {
      _clipboardBusy = false;
    }
  }

  /// The engine keeps a private, format-only pattern. An ordinary Copy
  /// remains usable after a paint, including its formulas and cell styles.
  String? painterToken;
  bool painterSticky = false;
  bool _explicitPainter = false, _capturingPainter = false;
  Completer<void>? _paintDone;
  int _painterGeneration = 0;
  String _paintSource = '';
  int _sourceRows = 1, _sourceColumns = 1;
  ({int pointer, int row, int column, RenderSparseSheetViewport viewport})?
  _paintDrag;
  TableArea? _paintPreview;

  bool get _directPainter =>
      painterToken != null &&
      !_explicitPainter &&
      !_canPoint &&
      !editing &&
      !formulaDirty &&
      widget.referenceOwner == null;

  void _dropPaintDrag() {
    _paintPreview = null;
    _paintDrag = null;
  }

  Future<void> _releasePainter(
    Future<Map<String, dynamic>> Function(Map<String, dynamic>) command,
    String token,
  ) async {
    try {
      await command({'op': 'releaseFormats', 'token': token});
    } catch (e) {
      if (mounted) fail(e);
    }
  }

  void _forgetPainter([SheetView? owner]) {
    _painterGeneration++;
    final token = painterToken;
    final command = (owner ?? widget).onPainterCommand;
    _dropPaintDrag();
    painterToken = null;
    painterSticky = false;
    _explicitPainter = false;
    if (token != null && command != null) {
      unawaited(_releasePainter(command, token));
    }
  }

  Future<void> startFormatPainter({
    bool sticky = false,
    bool explicit = false,
  }) async {
    final command = widget.onPainterCommand;
    if (_clipboardBusy || command == null || widget.onPaste == null) return;
    if (_cut != null) {
      fail('Finish or cancel the cut before using Format Painter.');
      return;
    }
    final scope = (widget.workspaceId, widget.sheet['id']);
    final range = selectedRange, area = selectionArea;
    final name = widget.sheet['name'];
    final prior = painterToken;
    _clipboardBusy = true;
    _capturingPainter = true;
    final generation = ++_painterGeneration;
    bool current() =>
        mounted &&
        generation == _painterGeneration &&
        scope == (widget.workspaceId, widget.sheet['id']);
    try {
      await flush();
      if (!current()) return;
      final revision = widget.revision;
      final captured = await command({
        'op': 'captureFormats',
        'sheetId': scope.$2,
        'workspaceId': ?scope.$1,
        'baseRevision': ?revision,
        'range': range,
      });
      final token = captured['token'] as String;
      if (!current() || revision != widget.revision) {
        await _releasePainter(command, token);
        if (mounted && painterToken == prior && prior != null) {
          setState(() => _forgetPainter());
        }
        if (mounted &&
            scope == (widget.workspaceId, widget.sheet['id']) &&
            revision != widget.revision) {
          fail('The workbook changed. Pick up the formatting again.');
        }
        return;
      }
      setState(() {
        _dropPaintDrag();
        _leaveBorders();
        _paintSource = '$name!$range';
        _sourceRows = area.bottom - area.top + 1;
        _sourceColumns = area.right - area.left + 1;
        painterToken = token;
        painterSticky = sticky;
        _explicitPainter = explicit;
      });
      gridFocus.requestFocus();
    } catch (e) {
      if (current()) fail(e);
    } finally {
      _capturingPainter = false;
      _clipboardBusy = false;
    }
  }

  void stopFormatPainter() {
    if (painterToken == null && !_capturingPainter) return;
    setState(() => _forgetPainter());
    gridFocus.requestFocus();
  }

  TableArea _paintArea(TableArea area) {
    if (area.top != area.bottom || area.left != area.right) return area;
    return TableArea(
      area.top,
      area.left,
      area.top + _sourceRows - 1,
      area.left + _sourceColumns - 1,
    );
  }

  void _startPaintDrag(
    PointerDownEvent event,
    BuildContext context,
    int r,
    int c,
  ) {
    if (event.buttons != kPrimaryMouseButton ||
        _clipboardBusy ||
        _paintDrag != null) {
      return;
    }
    final viewport = _viewport(context);
    if (viewport == null) return;
    gridFocus.requestFocus();
    setState(() {
      _paintDrag = (
        pointer: event.pointer,
        row: r,
        column: c,
        viewport: viewport,
      );
      _paintPreview = _paintArea(TableArea(r, c, r, c));
    });
  }

  TableArea? _paintAt(PointerEvent event) {
    final drag = _paintDrag;
    if (drag == null || event.pointer != drag.pointer) return null;
    final at = drag.viewport.cellAt(event.position);
    if (at == null) return null;
    final (r, c) = at;
    return _paintArea(
      TableArea(
        r < drag.row ? r : drag.row,
        c < drag.column ? c : drag.column,
        r > drag.row ? r : drag.row,
        c > drag.column ? c : drag.column,
      ),
    );
  }

  void _movePaintDrag(PointerMoveEvent event) {
    if (_paintDrag?.pointer != event.pointer) return;
    final next = _paintAt(event);
    final old = _paintPreview;
    if (next?.top == old?.top &&
        next?.left == old?.left &&
        next?.bottom == old?.bottom &&
        next?.right == old?.right) {
      return;
    }
    setState(() => _paintPreview = next);
  }

  void _endPaintDrag(PointerEvent event) {
    if (event.pointer != _paintDrag?.pointer) return;
    final destination = event is PointerUpEvent ? _paintAt(event) : null;
    setState(_dropPaintDrag);
    if (destination != null && _directPainter) {
      unawaited(_paintFormats(destination));
    }
  }

  Future<void> _paintFormats([TableArea? destination]) async {
    final token = painterToken, paste = widget.onPaste;
    if (token == null) {
      fail('Copy formatting first with $painterModifier+C.');
      return;
    }
    if (_clipboardBusy || paste == null || _paintDrag != null) return;
    final scope = (widget.workspaceId, widget.sheet['id']);
    final previous = selectedRange;
    final revision = widget.revision;
    final target = destination ?? _paintArea(selectionArea);
    if (target.bottom >= 1048576 || target.right >= 16384) {
      fail(
        'The format would extend beyond the worksheet. Choose another cell.',
      );
      return;
    }
    final generation = _painterGeneration;
    bool current() =>
        mounted &&
        generation == _painterGeneration &&
        scope == (widget.workspaceId, widget.sheet['id']);
    _clipboardBusy = true;
    final done = Completer<void>();
    setState(() => _paintDone = done);
    try {
      await _flushGrid();
      if (!current()) return;
      if (revision != widget.revision) {
        fail('The worksheet changed. Choose the target again.');
        return;
      }
      await paste({
        'op': 'paintFormats',
        'sheetId': scope.$2,
        'workspaceId': ?scope.$1,
        'baseRevision': ?widget.revision,
        'range': _rangeText(target),
        'token': token,
      });
      if (!current()) return;
      if (!painterSticky) setState(() => _forgetPainter());
      // A delayed edit must not pull focus out of another range or field.
      if (selectedRange == previous &&
          !editing &&
          !formulaDirty &&
          gridFocus.hasPrimaryFocus) {
        await selectTarget(
          SheetTarget(target.top, target.left, target.bottom, target.right),
        );
      }
    } catch (e) {
      if (current()) fail(e);
    } finally {
      _clipboardBusy = false;
      if (mounted) setState(() => _paintDone = null);
      done.complete();
    }
  }

  Future<void> paste({
    String mode = 'all',
    bool transpose = false,
    bool skipBlanks = false,
    bool textOnly = false,
  }) async {
    if (_clipboardBusy || widget.onPaste == null) return;
    _clipboardBusy = true;
    final id = widget.sheet['id'], range = selectedRange;
    final workspaceId = widget.workspaceId;
    try {
      await flush();
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || widget.workspaceId != workspaceId) return;
      final revision = widget.revision;
      final pending = _cut?.token;
      final data = await SheetClipboard.read(
        textOnly: textOnly && pending == null,
      );
      if (!mounted ||
          widget.sheet['id'] != id ||
          widget.workspaceId != workspaceId) {
        return;
      }
      if (pending != null && _cut?.token != pending) return;
      if (pending != null && data?['token'] != pending) {
        cancelCut();
        fail(
          'The clipboard changed. No cells moved. Paste again to use the new clipboard.',
        );
        return;
      }
      if (data == null) return;
      if (pending != null ||
          data['token']?.toString().startsWith('folio-cut-') == true) {
        if (mode != 'all' || transpose || skipBlanks || textOnly) {
          fail('Paste moves all cut cells. Use Copy for Paste Special.');
          return;
        }
        await _move({
          'sheetId': id,
          'workspaceId': workspaceId,
          'baseRevision': revision,
          'range': range,
          'token': data['token'],
        });
        return;
      }
      await widget.onPaste!({
        'sheetId': id,
        'workspaceId': ?workspaceId,
        'baseRevision': ?revision,
        'range': range,
        'mode': mode,
        'transpose': transpose,
        'skipBlanks': skipBlanks,
        if (!textOnly && data['token'] != null)
          'token': data['token']
        else
          'text': data['text'],
      });
      if (mounted) gridFocus.requestFocus();
    } catch (e) {
      fail(e);
    } finally {
      _clipboardBusy = false;
    }
  }

  void setExtendSelection(bool enabled) {
    setState(() => extendSelectionMode = enabled);
    gridFocus.requestFocus();
  }

  bool _cellActionsOpen = false;
  Future<void> cellActions(Offset position) async {
    if (_cellActionsOpen) return;
    _cellActionsOpen = true;
    final target = (widget.workspaceId, widget.sheet['id'], row, col);
    final previousRange = (rangeRow, rangeCol);
    try {
      final action = await showMenu<String>(
        context: context,
        popUpAnimationStyle: AnimationStyle.noAnimation,
        position: RelativeRect.fromSize(
          Rect.fromLTWH(position.dx, position.dy, 0, 0),
          MediaQuery.sizeOf(context),
        ),
        items: [
          const PopupMenuItem(value: 'edit', child: Text('Edit cell')),
          if (widget.onWatch != null)
            const PopupMenuItem(value: 'watch', child: Text('Add watch…')),
          if (widget.onAudit != null)
            const PopupMenuItem(
              value: 'audit',
              child: Text('Formula inspector…'),
            ),
          const PopupMenuDivider(),
          CheckedPopupMenuItem(
            value: 'extend',
            checked: extendSelectionMode,
            child: const Text('Extend selection'),
          ),
          const PopupMenuItem(
            value: 'single',
            child: Text('Select active cell'),
          ),
        ],
      );
      if (!mounted ||
          action == null ||
          target != (widget.workspaceId, widget.sheet['id'], row, col) ||
          previousRange != (rangeRow, rangeCol)) {
        return;
      }
      if (action == 'watch') {
        await widget.onWatch?.call(selectedRange);
      } else if (action == 'extend') {
        // Keep the existing anchor; toggling the mode does not select another
        // cell. Any draft still follows the normal editor commit rules.
        setExtendSelection(!extendSelectionMode);
      } else if (await select(row, col, extend: false)) {
        if (action == 'edit') edit();
        if (action == 'audit') await widget.onAudit?.call(selected);
      }
    } finally {
      _cellActionsOpen = false;
    }
  }

  final _sheetViewport = GlobalKey();

  void _keyboardMenu() {
    final box = _sheetViewport.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize || box.size.isEmpty) return;
    // Same grid units as SparseSheetGrid, including hidden rows, frozen
    // headings and zoom. A scrolled-away selection uses the nearest edge.
    final x =
        43 +
        columnLayout.offset(col) -
        (col < displayedFrozenColumns || !horizontal.hasClients
            ? 0
            : horizontal.offset);
    final y =
        32 +
        rowLayout.offset(row) +
        rowExtent(row) -
        (row < displayedFrozenRows || !vertical.hasClients
            ? 0
            : vertical.offset);
    final position = box.localToGlobal(
      Offset(
        (wholeRows ? 43.0 : x).clamp(0.0, box.size.width),
        (wholeColumns ? 32.0 : y).clamp(0.0, box.size.height),
      ),
    );
    if (wholeColumns != wholeRows) {
      unawaited(
        headerMenu(wholeRows ? row : -1, wholeColumns ? col : -1, position),
      );
    } else {
      unawaited(cellMenu(row, col, position));
    }
  }

  Future<void> cellMenu(int r, int c, Offset position) async {
    try {
      // Right-clicking inside a selection acts on the whole selection.
      if (!selectionArea.contains(r, c) && !await select(r, c, extend: false)) {
        return;
      }
      if (!mounted) return;
      final address = cellAddress(r, c), id = widget.sheet['id'];
      final review = cellReview(widget.sheet, address);
      final result = await showMenu<String>(
        context: context,
        popUpAnimationStyle: AnimationStyle.noAnimation,
        position: RelativeRect.fromSize(
          Rect.fromLTWH(position.dx, position.dy, 0, 0),
          MediaQuery.sizeOf(context),
        ),
        items: [
          if (widget.onCutCommand != null)
            const PopupMenuItem(value: 'cut', child: Text('Cut')),
          if (widget.onCopy != null)
            const PopupMenuItem(value: 'copy', child: Text('Copy')),
          if (widget.onPaste != null) ...[
            const PopupMenuItem(value: 'paste', child: Text('Paste')),
            if (_cut == null)
              const PopupMenuItem(
                value: 'special',
                child: Text('Paste special…'),
              ),
          ],
          if (widget.onCopy != null || widget.onPaste != null)
            const PopupMenuDivider(),
          if (review == null) ...[
            const PopupMenuItem(value: 'comment', child: Text('New comment')),
            const PopupMenuItem(value: 'note', child: Text('New note')),
          ] else
            PopupMenuItem(
              value: review['kind'],
              child: Text(
                review['kind'] == 'note' ? 'Edit note' : 'Show comment',
              ),
            ),
          const PopupMenuItem(
            value: 'reviews',
            child: Text('Comments & notes…'),
          ),
          if (widget.onAudit != null) ...[
            const PopupMenuDivider(),
            const PopupMenuItem(
              value: 'audit',
              child: Text('Formula inspector…'),
            ),
          ],
          if (widget.onWatch != null)
            const PopupMenuItem(value: 'watch', child: Text('Add watch…')),
        ],
      );
      if (!mounted || widget.sheet['id'] != id || result == null) return;
      if (result == 'cut') {
        await cut();
      } else if (result == 'copy') {
        await copy();
      } else if (result == 'paste') {
        await paste();
      } else if (result == 'special') {
        await pasteSpecial();
      } else if (result == 'audit') {
        await widget.onAudit?.call(address);
      } else if (result == 'watch') {
        await widget.onWatch?.call(address);
      } else {
        await widget.onReview?.call(
          address,
          result == 'reviews' ? null : result,
        );
      }
    } catch (e) {
      fail(e);
    }
  }

  Future<void> pasteSpecial() async {
    if (_cut != null) {
      fail('Paste moves all cut cells. Use Copy for Paste Special.');
      return;
    }
    var mode = 'all', transpose = false, skipBlanks = false;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('Paste special'),
          content: SizedBox(
            width: 340,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    key: const Key('paste-special-mode'),
                    initialValue: mode,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Paste'),
                    items: const [
                      DropdownMenuItem(
                        value: 'all',
                        child: Text('Cells and formatting'),
                      ),
                      DropdownMenuItem(
                        value: 'allMergeConditional',
                        child: Text('Cells and merged conditional formats'),
                      ),
                      DropdownMenuItem(
                        value: 'values',
                        child: Text('Values only'),
                      ),
                      DropdownMenuItem(
                        value: 'formulas',
                        child: Text('Formulas and values'),
                      ),
                      DropdownMenuItem(
                        value: 'formats',
                        child: Text('Formatting only'),
                      ),
                      DropdownMenuItem(
                        value: 'valuesNumberFormats',
                        child: Text('Values and number formats'),
                      ),
                      DropdownMenuItem(
                        value: 'formulasNumberFormats',
                        child: Text('Formulas and number formats'),
                      ),
                      DropdownMenuItem(
                        value: 'comments',
                        child: Text('Comments and notes only'),
                      ),
                      DropdownMenuItem(
                        value: 'validation',
                        child: Text('Validation rules only'),
                      ),
                      DropdownMenuItem(
                        value: 'columnWidths',
                        child: Text('Column widths only'),
                      ),
                      DropdownMenuItem(
                        value: 'allColumnWidths',
                        child: Text('Cells with source column widths'),
                      ),
                    ],
                    onChanged: (value) => update(() {
                      mode = value!;
                      if (mode == 'columnWidths' || mode == 'allColumnWidths') {
                        transpose = false;
                      }
                      if (mode == 'columnWidths') skipBlanks = false;
                    }),
                  ),
                  CheckboxListTile(
                    title: const Text('Skip blank cells'),
                    value: skipBlanks,
                    onChanged: mode == 'columnWidths'
                        ? null
                        : (value) => update(() => skipBlanks = value!),
                    contentPadding: EdgeInsets.zero,
                  ),
                  CheckboxListTile(
                    title: const Text('Transpose rows and columns'),
                    value: transpose,
                    onChanged:
                        mode == 'columnWidths' || mode == 'allColumnWidths'
                        ? null
                        : (value) => update(() => transpose = value!),
                    contentPadding: EdgeInsets.zero,
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('Paste'),
            ),
          ],
        ),
      ),
    );
    if (accepted == true && mounted) {
      await paste(mode: mode, transpose: transpose, skipBlanks: skipBlanks);
    } else if (mounted) {
      gridFocus.requestFocus();
    }
  }

  bool _filling = false;
  Future<void> fillSelection(String direction) async {
    if (_filling || widget.onFill == null) return;
    _filling = true;
    final range = selectedRange;
    final id = widget.sheet['id'];
    try {
      if (!await commit() || !await commitFormula()) return;
      if (!mounted || widget.sheet['id'] != id) return;
      await widget.onFill!({
        'sheetId': id,
        'range': range,
        'direction': direction,
      });
      if (mounted) gridFocus.requestFocus();
    } catch (e) {
      fail(e);
    } finally {
      _filling = false;
    }
  }

  /// A zoom shown while the slider moves, before it is committed.
  int? _zoomPreview;
  int get zoomPercent =>
      _zoomPreview ?? clampZoom((widget.sheet['zoom'] as num?) ?? 100);

  /// Shows [percent] at once and, when [commit] is true, saves it as the
  /// sheet's zoom.
  Future<void> setZoom(int percent, {bool commit = true}) async {
    percent = clampZoom(percent);
    setState(() => _zoomPreview = percent);
    if (!commit) return;
    try {
      if (percent != clampZoom((widget.sheet['zoom'] as num?) ?? 100)) {
        await widget.onZoom?.call(percent);
      }
    } catch (e) {
      fail(e);
    } finally {
      if (mounted) setState(() => _zoomPreview = null);
    }
  }

  /// The grid's size on screen, measured each layout.
  Size? _gridScreenSize;

  /// Zoom to Selection: the largest zoom at which the selected cells and
  /// the headings fit the grid.
  Future<void> zoomToSelection() async {
    final screen = _gridScreenSize;
    if (screen == null) return;
    final area = selectionArea;
    await setZoom(
      zoomToFit(
        selectionWidth:
            columnLayout.offset(area.right + 1) -
            columnLayout.offset(area.left) +
            43,
        selectionHeight:
            rowLayout.offset(area.bottom + 1) - rowLayout.offset(area.top) + 32,
        viewportWidth: screen.width,
        viewportHeight: screen.height,
      ),
    );
  }

  // Four buttons fit the 120 px font group.
  static const _compact = BoxConstraints.tightFor(width: 30, height: 32);
  static final _compactStyle = IconButton.styleFrom(
    minimumSize: const Size(30, 32),
    fixedSize: const Size(30, 32),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  );

  /// Line and colour persist across strokes. A tool belongs to one sheet.
  String borderLine = 'thin', borderColor = '#000000';
  BorderTool? _borderTool;
  BorderStroke? _stroke;
  int? _strokePointer;
  RenderSparseSheetViewport? _strokeViewport;
  Size? _startCellSize;
  bool _savingStroke = false;

  void _dropStroke() {
    _stroke = null;
    _strokePointer = null;
    _strokeViewport = null;
    _startCellSize = null;
  }

  void _leaveBorders() {
    _dropStroke();
    _borderTool = null;
  }

  void _finishDrawing() {
    if (_borderTool == null) return;
    setState(_leaveBorders);
    gridFocus.requestFocus();
  }

  String _strokeRange(BorderStroke stroke) {
    final area = stroke.area;
    return area.top == area.bottom && area.left == area.right
        ? cellAddress(area.top, area.left)
        : _rangeText(area);
  }

  void _beginStroke(
    PointerDownEvent event,
    BuildContext context,
    int r,
    int c,
  ) {
    if (event.buttons != kPrimaryMouseButton) {
      _finishDrawing();
      return;
    }
    if (_savingStroke || _strokePointer != null) return;
    gridFocus.requestFocus();
    final viewport = _viewport(context);
    if (viewport == null) return;
    final size = Size(columnExtent(c), rowExtent(r));
    setState(() {
      _stroke = BorderStroke.start(
        _borderTool!,
        r,
        c,
        event.localPosition,
        size,
      );
      _strokePointer = event.pointer;
      _strokeViewport = viewport;
      _startCellSize = size;
    });
  }

  BorderStroke? _strokeAt(PointerEvent event) {
    final stroke = _stroke;
    final at = _strokeViewport?.cellAt(event.position);
    if (stroke == null || at == null) return null;
    // A little pointer wobble across a shared line stays on the snap edge.
    final p = event.localPosition;
    final size = _startCellSize!;
    final snap = 4 / (zoomPercent / 100);
    final horizontal = switch (stroke.edge) {
      'top' => p.dy.abs() <= snap,
      'bottom' => (size.height - p.dy).abs() <= snap,
      _ => false,
    };
    final vertical = switch (stroke.edge) {
      'left' => p.dx.abs() <= snap,
      'right' => (size.width - p.dx).abs() <= snap,
      _ => false,
    };
    if (stroke.tool == BorderTool.grid) return stroke.to(at.$1, at.$2);
    return stroke.to(
      horizontal ? stroke.row : at.$1,
      vertical ? stroke.col : at.$2,
    );
  }

  void _moveStroke(PointerMoveEvent event) {
    if (_strokePointer != event.pointer) return;
    final next = _strokeAt(event);
    if (next == null ||
        next.endRow == _stroke?.endRow && next.endCol == _stroke?.endCol) {
      return;
    }
    setState(() => _stroke = next);
  }

  void _endStroke(PointerEvent event) {
    if (_strokePointer != event.pointer) return;
    final result = event is PointerUpEvent ? _strokeAt(event) : null;
    setState(_dropStroke);
    if (result != null) _applyStroke(result.preset, _strokeRange(result));
  }

  Future<void> _applyStroke(String preset, String range) async {
    if (_savingStroke || _borderTool == null || widget.onBorders == null) {
      return;
    }
    _savingStroke = true;
    try {
      await widget.onBorders!({
        'sheetId': widget.sheet['id'],
        'range': range,
        'preset': preset,
        'line': borderLine,
        'color': borderColor,
        if (_borderTool == BorderTool.erase) 'erase': true,
        if (widget.revision != null) 'baseRevision': widget.revision,
      });
    } catch (e) {
      fail(e);
    } finally {
      _savingStroke = false;
    }
  }

  Future<void> applyBorders(String choice) async {
    if (choice == 'custom') {
      final chosen = await chooseBorderColor(context, borderColor);
      if (mounted && chosen != null) setState(() => borderColor = chosen);
      if (mounted && _borderTool != null) gridFocus.requestFocus();
      return;
    }
    if (choice.startsWith('line:')) {
      setState(() => borderLine = choice.substring(5));
      if (_borderTool != null) gridFocus.requestFocus();
      return;
    }
    if (choice.startsWith('color:')) {
      setState(() => borderColor = choice.substring(6));
      if (_borderTool != null) gridFocus.requestFocus();
      return;
    }
    if (widget.onBorders == null) return;
    final range = selectedRange;
    final scope = (widget.workspaceId, widget.sheet['id']);
    try {
      if (!await commit() || !await commitFormula()) return;
      if (!mounted || scope != (widget.workspaceId, widget.sheet['id'])) return;
      if (choice.startsWith('tool:')) {
        final tool = BorderTool.values.byName(choice.substring(5));
        cancelCut();
        setState(() {
          _dropStroke();
          _borderTool = tool == _borderTool ? null : tool;
          _forgetPainter();
          extendSelectionMode = false;
        });
        gridFocus.requestFocus();
        return;
      }
      _finishDrawing();
      await widget.onBorders!({
        'sheetId': scope.$2,
        'range': range,
        'preset': choice,
        'line': choice == 'thickBox' ? 'thick' : borderLine,
        'color': borderColor,
      });
      if (mounted) gridFocus.requestFocus();
    } catch (e) {
      fail(e);
    }
  }

  /// Home > Clear on the selection. Only populated cells are touched, so
  /// whole rows and columns are cheap.
  Future<void> clearSelection(String what) async {
    if (widget.onClear == null) return;
    final range = selectedRange;
    final id = widget.sheet['id'];
    try {
      if (!await commit() || !await commitFormula()) return;
      if (!mounted || widget.sheet['id'] != id) return;
      await widget.onClear!({'sheetId': id, 'range': range, 'what': what});
      if (mounted) gridFocus.requestFocus();
    } catch (e) {
      fail(e);
    }
  }

  /// Where the fill handle is being dragged, and what releasing it does.
  FillHandlePlan? _fillPlan;
  bool _handleMoved = false;
  DateTime? _lastHandlePress;

  /// The selection's bottom-right cell carries the fill handle (X01.13).
  Widget _fillHandleFrame(int r, int c, Widget cell) {
    if (widget.referenceOwner != null || _canPoint) return cell;
    if (_borderTool != null || _directPainter) return cell;
    final area = selectionArea;
    final preview = _fillPlan?.range;
    final inPreview =
        preview != null &&
        r >= preview.top &&
        r <= preview.bottom &&
        c >= preview.left &&
        c <= preview.right;
    final shaded = inPreview
        ? Stack(
            fit: StackFit.expand,
            children: [
              cell,
              IgnorePointer(
                child: ColoredBox(
                  color: _fillPlan!.clears
                      ? const Color(0x33808080)
                      : const Color(0x22107c41),
                ),
              ),
            ],
          )
        : cell;
    if (widget.onFill == null ||
        editing ||
        wholeRows ||
        wholeColumns ||
        r != area.bottom ||
        c != area.right) {
      return shaded;
    }
    return Stack(
      fit: StackFit.expand,
      clipBehavior: Clip.none,
      children: [
        shaded,
        Positioned(
          right: 0,
          bottom: 0,
          width: 8,
          height: 8,
          child: MouseRegion(
            cursor: SystemMouseCursors.precise,
            child: RawGestureDetector(
              key: const Key('fill-handle'),
              behavior: HitTestBehavior.opaque,
              gestures: {
                // Claim the pointer at once, ahead of the grid's scrolling.
                _HandlePan: GestureRecognizerFactoryWithHandlers<_HandlePan>(
                  _HandlePan.new,
                  (pan) => pan
                    ..onStart = ((_) {
                      _handleMoved = false;
                      setState(() => _fillPlan = null);
                    })
                    ..onUpdate = (d) {
                      _handleMoved = true;
                      // The handle sits at the cell's bottom-right corner.
                      final x =
                          columnLayout.offset(c) +
                          columnExtent(c) -
                          8 +
                          d.localPosition.dx;
                      final y =
                          rowLayout.offset(r) +
                          rowExtent(r) -
                          8 +
                          d.localPosition.dy;
                      final plan = planFillHandle(
                        area,
                        indexAt(rowLayout, y, 1048576),
                        indexAt(columnLayout, x, 16384),
                      );
                      if (plan?.toString() != _fillPlan?.toString()) {
                        setState(() => _fillPlan = plan);
                      }
                    }
                    ..onCancel = (() => setState(() => _fillPlan = null))
                    ..onEnd = (_) {
                      final plan = _fillPlan;
                      setState(() => _fillPlan = null);
                      if (plan != null) {
                        releaseFillHandle(plan);
                      } else if (!_handleMoved) {
                        // Two quick presses are a double-click.
                        final now = DateTime.now();
                        final last = _lastHandlePress;
                        _lastHandlePress = now;
                        if (last != null &&
                            now.difference(last) <
                                const Duration(milliseconds: 500)) {
                          _lastHandlePress = null;
                          fillHandleDoubleTap();
                        }
                      }
                    },
                ),
              },
              child: Container(
                decoration: BoxDecoration(
                  color: const Color(0xff107c41),
                  border: Border.all(color: Colors.white),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  String _rangeText(TableArea a) =>
      '${cellAddress(a.top, a.left)}:${cellAddress(a.bottom, a.right)}';

  /// Fills from the selection, or clears the cells released inside it, then
  /// selects the result, as Excel does.
  Future<void> releaseFillHandle(FillHandlePlan plan) async {
    final id = widget.sheet['id'];
    final source = selectionArea;
    try {
      if (!await commit() || !await commitFormula()) return;
      if (!mounted || widget.sheet['id'] != id) return;
      if (plan.clears) {
        await widget.onClear?.call({
          'sheetId': id,
          'range': _rangeText(plan.range),
          'what': 'contents',
        });
        return;
      }
      await widget.onFill!({
        'sheetId': id,
        'range': _rangeText(plan.range),
        'source': _rangeText(source),
        'direction': plan.direction,
      });
      if (!mounted) return;
      final r = plan.range;
      await selectTarget(SheetTarget(r.top, r.left, r.bottom, r.right));
    } catch (e) {
      fail(e);
    }
  }

  /// Double-clicking the handle fills down as far as the adjacent data goes.
  Future<void> fillHandleDoubleTap() async {
    final s = selectionArea;
    final end = fillDownEnd(widget.sheet['cells'] as Map? ?? {}, s);
    if (end == null) return;
    await releaseFillHandle(
      FillHandlePlan.fill(TableArea(s.top, s.left, end, s.right), 'down'),
    );
  }

  /// Enter or Edit mode for the cell being edited (X01.06).
  EditMode editMode = EditMode.enter;

  /// The reference being chosen in Point mode.
  FormulaPoint? _point;

  /// The status bar's mode: Enter, Edit or Point while editing, else null.
  final editModeNotifier = ValueNotifier<EditMode?>(null);

  EditMode? get shownEditMode => !editing && !formulaDirty
      ? null
      : (_livePoint != null || _referenceId != null
            ? EditMode.point
            : editMode);

  final _referenceKey = GlobalKey<SheetViewState>();
  String? _referenceId;
  (double, double)? _originScroll;

  TextEditingController get _draft =>
      editing ? cellController : formulaController;

  bool get _canPoint {
    if (_finishingEdit ||
        _cellCommit != null ||
        _formulaCommit != null ||
        !(editing || formulaDirty || formulaFocus.hasFocus)) {
      return false;
    }
    final value = _draft.value;
    if (value.composing.isValid && !value.composing.isCollapsed) return false;
    return _livePoint != null ||
        (value.selection.isCollapsed &&
            canPoint(value.text, value.selection.baseOffset));
  }

  /// A worksheet tab chooses the reference source without selecting a new
  /// edit destination. Transfer in-cell typing into the persistent formula
  /// bar before showing another grid, retaining the caret and draft.
  bool browseReference(String id) {
    if (widget.referenceBuilder == null) return false;
    // Let the input method finish its composition on the current worksheet.
    if ((editing || formulaFocus.hasFocus) &&
        _draft.value.composing.isValid &&
        !_draft.value.composing.isCollapsed) {
      return true;
    }
    if (!_canPoint && _referenceId == null) return false;
    if (_finishingEdit || _formulaCommit != null) return true;
    final target = id == widget.sheet['id'] ? null : id;
    if (target == null && _referenceId == null) {
      (editing ? cellFocus : formulaFocus).requestFocus();
      return true;
    }
    if (_referenceId == null && horizontal.hasClients && vertical.hasClients) {
      _originScroll = (horizontal.offset, vertical.offset);
    }
    if (editing) {
      final value = cellController.value;
      editing = false;
      formulaDirty = true;
      formulaController.value = value;
    }
    // A formula already present in the bar can be selected with a caret
    // in the middle. The no-change commit still returns to the original grid.
    formulaDirty = true;
    setState(() {
      _referenceId = target;
      editMode = EditMode.enter;
    });
    widget.onReferenceSheet?.call(target);
    if (target == null) _restoreOriginGrid();
    formulaFocus.requestFocus();
    return true;
  }

  void _restoreOriginGrid() {
    // Replacing the grid detaches both scroll positions. Wait for layout
    // before restoring the view, then follow Enter if the selection advanced.
    final saved = _originScroll;
    _originScroll = null;
    final sheet = widget.sheet['id'], workspace = widget.workspaceId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          _referenceId != null ||
          sheet != widget.sheet['id'] ||
          workspace != widget.workspaceId) {
        return;
      }
      if (saved != null && horizontal.hasClients && vertical.hasClients) {
        horizontal.jumpTo(
          saved.$1.clamp(0, horizontal.position.maxScrollExtent),
        );
        vertical.jumpTo(saved.$2.clamp(0, vertical.position.maxScrollExtent));
      }
      _revealPoint(r: row, c: col);
    });
  }

  void _endPointing() {
    _point = null;
    if (_referenceId != null && mounted) {
      setState(() => _referenceId = null);
      widget.onReferenceSheet?.call(null);
      _restoreOriginGrid();
    }
    _syncEditMode();
  }

  FormulaPoint? get _visiblePoint {
    final owner = widget.referenceOwner ?? this;
    final live = owner._livePoint;
    if (live == null || (!owner.editing && !owner.formulaDirty)) return null;
    return live.sheetName ==
            (widget.referenceOwner == null ? null : widget.sheet['name'])
        ? live
        : null;
  }

  BoxDecoration? _pointOutline(int r, int c) {
    final p = _visiblePoint;
    if (p == null) return null;
    final top = p.anchorRow < p.row ? p.anchorRow : p.row;
    final left = p.anchorColumn < p.column ? p.anchorColumn : p.column;
    final bottom = p.anchorRow > p.row ? p.anchorRow : p.row;
    final right = p.anchorColumn > p.column ? p.anchorColumn : p.column;
    if (r < top || r > bottom || c < left || c > right) return null;
    const side = BorderSide(color: Color(0xff2264c2), width: 1.8);
    return BoxDecoration(
      color: const Color(0x172264c2),
      border: Border(
        top: r == top ? side : BorderSide.none,
        bottom: r == bottom ? side : BorderSide.none,
        left: c == left ? side : BorderSide.none,
        right: c == right ? side : BorderSide.none,
      ),
    );
  }

  /// The reference being chosen, while the caret still sits right after it
  /// and the text still holds it; typing or moving the caret ends it.
  FormulaPoint? get _livePoint {
    final point = _point;
    final value = _draft.value;
    if (point == null ||
        !value.selection.isCollapsed ||
        value.selection.baseOffset != point.end ||
        value.text.length < point.end ||
        value.text.substring(point.start, point.end) != point.reference) {
      return null;
    }
    return point;
  }

  void _draftChanged() {
    if (_point != null && _livePoint == null) {
      _point = null;
      // A caret move or another operator ends the highlight. Controller
      // notifications can also arrive during build, so redraw after it.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    }
    _syncEditMode();
  }

  void _syncEditMode() {
    if (editModeNotifier.value == shownEditMode) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) editModeNotifier.value = shownEditMode;
    });
  }

  /// Point mode: puts the reference to ([r], [c]) into the formula being
  /// typed, or extends the current one to a range when [extend] is set.
  /// Returns false, changing nothing, where no reference can go.
  bool pointAt(int r, int c, {bool extend = false}) {
    if (!_canPoint) return false;
    final value = _draft.value;
    final point = _livePoint;
    final target = _referenceId == null ? this : _referenceKey.currentState;
    if (target == null ||
        target.widget.sheet['id'] != (_referenceId ?? widget.sheet['id'])) {
      return false;
    }
    final name = _referenceId == null
        ? null
        : target.widget.sheet['name'] as String;
    extend = extend && point?.sheetName == name;
    FormulaPoint next;
    if (point != null) {
      next = FormulaPoint(
        sheetName: name,
        start: point.start,
        lock: point.lock,
        end: point.end,
        anchorRow: extend ? point.anchorRow : r,
        anchorColumn: extend ? point.anchorColumn : c,
        row: r,
        column: c,
      );
    } else {
      final caret = value.selection.isCollapsed
          ? value.selection.baseOffset
          : -1;
      if (!canPoint(value.text, caret)) return false;
      next = FormulaPoint(
        sheetName: name,
        start: caret,
        end: caret,
        anchorRow: r,
        anchorColumn: c,
        row: r,
        column: c,
      );
    }
    if (!_writePoint(next)) return false;
    target._revealPoint(r: r, c: c);
    return true;
  }

  bool _writePoint(FormulaPoint next) {
    final (updated, placed) = applyPoint(_draft.value, next);
    if (updated.text.length > 10000) return false;
    setState(() {
      if (!editing) formulaDirty = true;
      _draft.value = updated;
      _point = placed;
    });
    (editing ? cellFocus : formulaFocus).requestFocus();
    return true;
  }

  bool _traverseFormula(KeyEvent event) {
    if (event.logicalKey != LogicalKeyboardKey.tab ||
        formulaDirty ||
        event is! KeyDownEvent ||
        formulaController.value.composing.isValid) {
      return false;
    }
    final keys = HardwareKeyboard.instance;
    if (keys.isAltPressed || keys.isControlPressed || keys.isMetaPressed) {
      return false;
    }
    return keys.isShiftPressed
        ? formulaFocus.previousFocus()
        : formulaFocus.nextFocus();
  }

  KeyEventResult _pointKey(KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final keyboard = HardwareKeyboard.instance;
    final unmodified =
        !keyboard.isShiftPressed &&
        !keyboard.isControlPressed &&
        !keyboard.isMetaPressed &&
        !keyboard.isAltPressed;
    if (key == LogicalKeyboardKey.f4 && unmodified && _canPoint) {
      final point = _livePoint;
      if (point != null && _writePoint(point.cycleLock())) {
        return KeyEventResult.handled;
      }
    }
    if (key == LogicalKeyboardKey.f2 && unmodified) {
      setState(() {
        editMode = editMode == EditMode.edit ? EditMode.enter : EditMode.edit;
        _point = null;
      });
      return KeyEventResult.handled;
    }
    final step = arrowStep(key);
    if (step == null) {
      return KeyEventResult.ignored;
    }
    if (editMode == EditMode.edit ||
        keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        keyboard.isAltPressed) {
      return KeyEventResult.ignored;
    }
    final (dr, dc) = step;
    final value = _draft.value;
    if (value.composing.isValid && !value.composing.isCollapsed) {
      return KeyEventResult.ignored;
    }
    if (editing &&
        !value.text.startsWith('=') &&
        !value.text.contains('\n') &&
        value.selection.isCollapsed &&
        !keyboard.isShiftPressed &&
        !_finishingEdit) {
      unawaited(finishEditing(dr, dc));
      return KeyEventResult.handled;
    }
    final grid = _referenceKey.currentState ?? this;
    final point = grid._visiblePoint;
    final fromRow = point?.row ?? row, fromColumn = point?.column ?? col;
    final r = dr == 0 ? fromRow : grid.visibleRows.next(fromRow, dr);
    final c = dc == 0 ? fromColumn : grid.visibleColumns.next(fromColumn, dc);
    return pointAt(r, c, extend: keyboard.isShiftPressed)
        ? KeyEventResult.handled
        : KeyEventResult.ignored;
  }

  KeyEventResult _capturePendingEntry(KeyEvent event) {
    if (!_finishingEdit && (_entryDrain == null || _entryPaused)) {
      return KeyEventResult.ignored;
    }
    final input = SheetEntryKey(event);
    if (input.completion &&
        (!input.down ||
            event is KeyRepeatEvent ||
            (_entryKeys.isEmpty && !input.isAltPressed))) {
      return KeyEventResult.handled;
    }
    if (!input.canQueue) return KeyEventResult.ignored;
    _entryContext ??= (
      workspace: widget.workspaceId,
      sheet: widget.sheet['id'],
    );
    setState(() => _entryKeys.add(input));
    return KeyEventResult.handled;
  }

  KeyEventResult key(KeyEvent e, {SheetEntryKey? replay}) {
    final keyboard = replay ?? SheetEntryKey(e);
    if (replay == null &&
        (_finishingEdit || (_entryDrain != null && !_entryPaused))) {
      return _capturePendingEntry(e);
    }
    // EditableText handles its own shortcuts and platform text input. A key
    // bubbling from the cell editor must never start another grid edit.
    if (editing) {
      // Before the first frame there is no EditableText client to receive these
      // keys. Consume them while the grid still owns focus; once the field is
      // focused, leave all ordinary text and IME input to the platform.
      return gridFocus.hasPrimaryFocus || replay != null
          ? _keyBeforeEditorAttachment(e, input: keyboard)
          : KeyEventResult.ignored;
    }
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (replay == null && widget.onPainterCommand != null) {
      switch (painterCommand(e)) {
        case PainterCommand.capture:
          unawaited(startFormatPainter(explicit: true, sticky: true));
          return KeyEventResult.handled;
        case PainterCommand.apply:
          unawaited(_paintFormats());
          return KeyEventResult.handled;
        case null:
          break;
      }
    }
    if (_paintDrag != null && k != LogicalKeyboardKey.escape) {
      setState(_dropPaintDrag);
    }
    if (_borderTool == null &&
        !keyboard.isMetaPressed &&
        !keyboard.isControlPressed &&
        !keyboard.isAltPressed &&
        ((keyboard.isShiftPressed && k == LogicalKeyboardKey.f10) ||
            (!keyboard.isShiftPressed &&
                k == LogicalKeyboardKey.contextMenu))) {
      _keyboardMenu();
      return KeyEventResult.handled;
    }
    if (_borderTool != null) {
      if (k == LogicalKeyboardKey.escape) {
        _finishDrawing();
        return KeyEventResult.handled;
      }
      if ((k == LogicalKeyboardKey.enter ||
              k == LogicalKeyboardKey.numpadEnter) &&
          !keyboard.isControlPressed &&
          !keyboard.isAltPressed &&
          !keyboard.isMetaPressed &&
          !keyboard.isShiftPressed) {
        if (_stroke == null) {
          _applyStroke(_borderTool!.selectionPreset, selectedRange);
        }
        return KeyEventResult.handled;
      }
    }
    if (k == LogicalKeyboardKey.f8 &&
        !keyboard.isShiftPressed &&
        !keyboard.isControlPressed &&
        !keyboard.isMetaPressed &&
        !keyboard.isAltPressed) {
      setExtendSelection(!extendSelectionMode);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.escape && _cut != null) {
      cancelCut();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.escape &&
        (painterToken != null || _capturingPainter)) {
      stopFormatPainter();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.escape && extendSelectionMode) {
      setExtendSelection(false);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.f2 &&
        keyboard.isShiftPressed &&
        widget.onReview != null) {
      widget.onReview!(selected, 'note');
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.escape && !validationHintDismissed) {
      setState(() => validationHintDismissed = true);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowDown &&
        keyboard.isAltPressed &&
        hasValidationDropdown) {
      chooseValidationValue();
      return KeyEventResult.handled;
    }
    final fillModifier =
        (keyboard.isControlPressed && !keyboard.isMetaPressed) ||
        (defaultTargetPlatform == TargetPlatform.macOS &&
            keyboard.isMetaPressed &&
            !keyboard.isControlPressed);
    if (fillModifier &&
        !keyboard.isShiftPressed &&
        !keyboard.isAltPressed &&
        widget.onFormat != null) {
      final font = fontAt(selected);
      if (k == LogicalKeyboardKey.digit1) {
        editFont();
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.keyB ||
          k == LogicalKeyboardKey.keyI ||
          k == LogicalKeyboardKey.keyU) {
        format(
          k == LogicalKeyboardKey.keyU
              ? {
                  'underline':
                      font['underline'] == null || font['underline'] == 'none'
                      ? 'single'
                      : 'none',
                }
              : {
                  k == LogicalKeyboardKey.keyB ? 'bold' : 'italic':
                      font[k == LogicalKeyboardKey.keyB ? 'bold' : 'italic'] !=
                      true,
                },
        );
        return KeyEventResult.handled;
      }
    }
    if (fillModifier &&
        !keyboard.isShiftPressed &&
        !keyboard.isAltPressed &&
        widget.onFill != null &&
        (k == LogicalKeyboardKey.keyD || k == LogicalKeyboardKey.keyR)) {
      fillSelection(k == LogicalKeyboardKey.keyD ? 'down' : 'right');
      return KeyEventResult.handled;
    }
    final navigation = _navigationKey(k, keyboard, replay);
    if (navigation != null) return navigation;
    if (keyboard.isMetaPressed || keyboard.isControlPressed) {
      if (keyboard.isAltPressed) return KeyEventResult.ignored;
      if (k == LogicalKeyboardKey.keyV) {
        if (keyboard.isShiftPressed) {
          pasteSpecial();
        } else {
          paste();
        }
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.keyX && widget.onCutCommand != null) {
        cut();
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.keyC) {
        copy();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    void navigate(int r, int c, {bool extend = true}) {
      _entryNavigation = replay != null
          ? _select(
              r,
              c,
              extend: extend,
              shiftPressed: extendSelectionMode || keyboard.isShiftPressed,
            )
          : select(r, c, extend: extend);
    }

    if (k == LogicalKeyboardKey.arrowDown) {
      navigate(visibleRows.next(row, 1), col);
    } else if (k == LogicalKeyboardKey.arrowUp) {
      navigate(visibleRows.next(row, -1), col);
    } else if (k == LogicalKeyboardKey.arrowRight) {
      navigate(row, visibleColumns.next(col, 1));
    } else if (k == LogicalKeyboardKey.arrowLeft) {
      navigate(row, visibleColumns.next(col, -1));
    } else if (k == LogicalKeyboardKey.enter ||
        k == LogicalKeyboardKey.numpadEnter ||
        k == LogicalKeyboardKey.f2) {
      edit();
    } else if (k == LogicalKeyboardKey.tab) {
      navigate(
        row,
        visibleColumns.next(col, keyboard.isShiftPressed ? -1 : 1),
        extend: false,
      );
    } else if (k == LogicalKeyboardKey.delete ||
        k == LogicalKeyboardKey.backspace) {
      if (replay != null) {
        edit('');
        finishEditing(0, 0);
        return KeyEventResult.handled;
      }
      final List<String> addresses;
      try {
        addresses = clearableAddresses();
      } catch (e) {
        fail(e);
        return KeyEventResult.handled;
      }
      widget
          .onChanges([
            for (final a in addresses)
              {'sheetId': widget.sheet['id'], 'address': a, 'value': ''},
          ])
          .catchError(fail);
    } else if (e.character != null && e.character!.isNotEmpty) {
      edit(e.character);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  /// Cells Delete clears: the whole selection when small, otherwise only
  /// its populated cells, so clearing whole rows or columns stays cheap.
  List<String> clearableAddresses() {
    final area = selectionArea;
    if ((area.bottom - area.top + 1) * (area.right - area.left + 1) <= 2000) {
      return selectedAddresses();
    }
    return [
      for (final entry in (widget.sheet['cells'] as Map).entries)
        if ((entry.value?.toString() ?? '').isNotEmpty &&
            (() {
              final (r, c) = parseCell(entry.key as String);
              return area.contains(r, c);
            })())
          entry.key as String,
    ];
  }

  int get _firstUnfrozenRow => frozenRows > 0
      ? visibleRows.next(frozenRows - 1, 1)
      : visibleRows.toPhysical(0);
  int get _firstUnfrozenColumn => frozenColumns > 0
      ? visibleColumns.next(frozenColumns - 1, 1)
      : visibleColumns.toPhysical(0);

  /// Selects whole rows (a row heading, Shift+Space) or columns (a column
  /// heading, Ctrl+Space), keeping any existing anchor when extending.
  Future<void> selectWhole({
    required bool rows,
    required bool columns,
    int? atRow,
    int? atColumn,
    bool extend = false,
  }) async {
    if (atRow != null || atColumn != null) {
      final ok = await select(
        atRow ?? row,
        atColumn ?? col,
        shiftPressed: extend,
      );
      if (!ok || !mounted) return;
    }
    setState(() {
      wholeRows = rows || (extend && wholeRows);
      wholeColumns = columns || (extend && wholeColumns);
      regionSelection = null;
    });
    widget.onSelection(selectedRange);
    _scheduleSelectionAnnouncement();
  }

  final _recentTargets = <String>[];

  /// Selects a target on this sheet: its range, keeping whole-row or
  /// whole-column selections as such.
  Future<void> selectTarget(SheetTarget target) async {
    final ok = await select(target.top, target.left, shiftPressed: false);
    if (!ok || !mounted) return;
    setState(() {
      final range = target.top != target.bottom || target.left != target.right;
      rangeRow = range ? target.bottom : null;
      rangeCol = range ? target.right : null;
      wholeRows = target.wholeRows;
      wholeColumns = target.wholeColumns;
      regionSelection = null;
    });
    widget.onSelection(selectedRange);
    _scheduleSelectionAnnouncement();
  }

  /// Name box and Go To: a cell, range, whole rows or columns, a reference
  /// on another sheet, or a defined name.
  Future<void> goTo(String text) async {
    try {
      // A plain reference needs no names, so it is selected at once.
      final target =
          parseTarget(text) ??
          parseTarget(
            text,
            names: await widget.onDefinedNames?.call() ?? const [],
            currentSheetId: widget.sheet['id'] as String?,
          );
      if (target == null) {
        throw FormatException('"$text" is not a cell, range or name.');
      }
      final elsewhere =
          target.sheetName != null &&
          target.sheetName!.toLowerCase() !=
              (widget.sheet['name'] as String).toLowerCase();
      if (!elsewhere) {
        await selectTarget(target);
      } else if (await widget.onGoToSheet?.call(target) != true) {
        throw FormatException('There is no sheet named ${target.sheetName}.');
      }
      _recentTargets
        ..remove(text.trim())
        ..insert(0, text.trim());
      if (_recentTargets.length > 4) _recentTargets.removeLast();
    } catch (e) {
      fail(e);
    }
  }

  /// Go To (F5, Ctrl+G): defined names, recent targets and a reference.
  Future<void> openGoTo() async {
    try {
      final names = await widget.onDefinedNames?.call() ?? const [];
      if (!mounted) return;
      final text = await showDialog<String>(
        context: context,
        builder: (_) => SheetGoToDialog(
          names: names,
          recent: List.of(_recentTargets),
          currentSheetId: widget.sheet['id'] as String?,
        ),
      );
      if (text != null) await goTo(text);
      if (mounted) gridFocus.requestFocus();
    } catch (e) {
      fail(e);
    }
  }

  /// Excel's data-aware navigation and selection keys (X01.03):
  /// Ctrl/Command+arrow to data edges (Shift extends), Ctrl/Command+Home
  /// and +End, Home, Shift+Space, Ctrl+Space and Ctrl/Command+A.
  KeyEventResult? _navigationKey(
    LogicalKeyboardKey k,
    SheetEntryKey keyboard,
    SheetEntryKey? replay,
  ) {
    if (keyboard.isAltPressed) return null;
    final command = keyboard.isControlPressed || keyboard.isMetaPressed;
    final shift = keyboard.isShiftPressed || extendSelectionMode;
    if ((k == LogicalKeyboardKey.f5 && !command && !keyboard.isShiftPressed) ||
        (command && !keyboard.isShiftPressed && k == LogicalKeyboardKey.keyG)) {
      openGoTo();
      return KeyEventResult.handled;
    }
    // Command/Ctrl with + and − step the zoom.
    final zoomIn =
        k == LogicalKeyboardKey.equal ||
        k == LogicalKeyboardKey.add ||
        k == LogicalKeyboardKey.numpadAdd;
    final zoomOut =
        k == LogicalKeyboardKey.minus || k == LogicalKeyboardKey.numpadSubtract;
    if (command && widget.onZoom != null && (zoomIn || zoomOut)) {
      setZoom(stepZoom(zoomPercent, up: zoomIn));
      return KeyEventResult.handled;
    }
    void go(int r, int c) {
      _entryNavigation = replay != null
          ? _select(r, c, shiftPressed: shift)
          : select(r, c, shiftPressed: shift);
    }

    final cells = widget.sheet['cells'] as Map? ?? {};
    final vertical =
        k == LogicalKeyboardKey.arrowDown || k == LogicalKeyboardKey.arrowUp;
    final horizontal =
        k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.arrowRight;
    if (command && (vertical || horizontal)) {
      final forward =
          k == LogicalKeyboardKey.arrowDown ||
          k == LogicalKeyboardKey.arrowRight;
      final direction = forward ? 1 : -1;
      final axis = vertical ? visibleRows : visibleColumns;
      final limit = vertical ? 1048575 : 16383;
      final target = dataEdge(
        from: vertical ? row : col,
        direction: direction,
        populated: vertical
            ? populatedAlong(cells, column: col, hidden: axis.isHidden)
            : populatedAlong(cells, row: row, hidden: axis.isHidden),
        step: (p) => axis.next(p, direction),
        edge: forward
            ? axis.toPhysical(limit - axis.hidden.length)
            : axis.toPhysical(0),
      );
      go(vertical ? target : row, vertical ? col : target);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.home) {
      go(command ? _firstUnfrozenRow : row, _firstUnfrozenColumn);
      return KeyEventResult.handled;
    }
    if (command && k == LogicalKeyboardKey.end) {
      final (r, c) = lastUsedCell(cells);
      go(r, c);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.space &&
        (keyboard.isShiftPressed || keyboard.isControlPressed)) {
      if (keyboard.isMetaPressed) return null;
      selectWhole(
        rows: keyboard.isShiftPressed && !keyboard.isControlPressed
            ? true
            : wholeRows,
        columns: keyboard.isControlPressed ? true : wholeColumns,
        extend: true,
      );
      return KeyEventResult.handled;
    }
    if (command && !keyboard.isShiftPressed && k == LogicalKeyboardKey.keyA) {
      final region = currentRegion(cells, row, col);
      final area = region == null
          ? null
          : TableArea(region.$1, region.$2, region.$3, region.$4);
      final already =
          area != null &&
          !wholeRows &&
          !wholeColumns &&
          selectionArea.top == area.top &&
          selectionArea.left == area.left &&
          selectionArea.bottom == area.bottom &&
          selectionArea.right == area.right;
      if (area == null || already) {
        selectWhole(rows: true, columns: true);
      } else {
        setState(() {
          rangeRow = null;
          rangeCol = null;
          wholeRows = wholeColumns = false;
          regionSelection = area;
        });
        widget.onSelection(selectedRange);
        _scheduleSelectionAnnouncement();
      }
      return KeyEventResult.handled;
    }
    return null;
  }

  List<String> selectedAddresses() {
    final ends = selectedRange.split(':');
    final (r1, c1) = parseCell(ends.first);
    final (r2, c2) = parseCell(ends.last);
    if ((r2 - r1 + 1) * (c2 - c1 + 1) > 2000) {
      throw StateError('Select up to 2,000 cells.');
    }
    return [
      for (var r = r1; r <= r2; r++)
        for (var c = c1; c <= c2; c++) cellAddress(r, c),
    ];
  }

  Future<void> format(Map<String, dynamic> style) async {
    try {
      final addresses = selectedAddresses(), id = widget.sheet['id'];
      if (!await commit() || !await commitFormula()) return;
      if (!mounted || widget.sheet['id'] != id) return;
      await widget.onFormat?.call(addresses, style);
      if (mounted) gridFocus.requestFocus();
    } catch (e) {
      fail(e);
    }
  }

  Future<void> _chooseFill(String choice) async {
    _finishDrawing();
    if (choice != 'custom') return format({'fill': choice});
    if (widget.onFormat == null) return;
    final scope = (widget.workspaceId, widget.sheet['id'], selectedRange);
    bool current() =>
        mounted &&
        scope == (widget.workspaceId, widget.sheet['id'], selectedRange);
    try {
      final addresses = selectedAddresses();
      if (!await commit() || !await commitFormula()) return;
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !current()) return;
      final revision = widget.revision;
      Object? base(String a) => cellStyle(widget.sheet, a)['fill'] ?? 'none';
      final initial = base(addresses.first);
      final mixed = addresses
          .skip(1)
          .any((a) => !sameCellFill(base(a), initial));
      final fill = await showDialog<Object>(
        context: context,
        builder: (_) =>
            SheetFillDialog(initial: initial, range: scope.$3, mixed: mixed),
      );
      if (!mounted || fill == null) return;
      if (!current() || widget.revision != revision) {
        throw StateError(
          'The selection or workbook changed. Open Fill again to review the cells.',
        );
      }
      if (!mixed && sameCellFill(fill, initial)) return;
      await widget.onFormat!(addresses, {'fill': fill}, baseRevision: revision);
    } catch (e) {
      fail(e);
    } finally {
      if (mounted && current()) gridFocus.requestFocus();
    }
  }

  Future<void>? _fontDialogTask;
  Future<void> editFont() => _fontDialogTask ??= _editFont().whenComplete(
    () => _fontDialogTask = null,
  );
  Future<void> _editFont() async {
    if (widget.onFormat == null) return;
    final id = widget.sheet['id'], range = selectedRange;
    try {
      final addresses = selectedAddresses();
      if (!await commit() || !await commitFormula()) return;
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || widget.sheet['id'] != id || selectedRange != range) {
        return;
      }
      final revision = widget.revision;
      final sample = formatted(addresses.first);
      final changes = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (_) => SheetFontDialog(
          fonts: [for (final a in addresses) fontAt(a)],
          sample: sample,
          previewFont: cellStyle(widget.sheet, addresses.first),
          allowCharacterSelection:
              addresses.length == 1 &&
              widget.onFormatText != null &&
              sample.isNotEmpty &&
              literalText(raw(addresses.first)) == sample,
        ),
      );
      if (!mounted || changes == null || changes.isEmpty) return;
      if (widget.sheet['id'] != id || widget.revision != revision) {
        throw StateError(
          'The workbook changed. Open Font again to review the current cells.',
        );
      }
      final textRange = changes.remove('_textRange') as Map?;
      if (textRange != null) {
        await widget.onFormatText!({
          'address': addresses.single,
          'expectedText': sample,
          'baseRevision': revision,
          'start': textRange['start'],
          'end': textRange['end'],
          'style': changes,
        });
      } else {
        await widget.onFormat!(addresses, changes, baseRevision: revision);
      }
      if (mounted) gridFocus.requestFocus();
    } catch (e) {
      fail(e);
    }
  }

  String formatted(String address) => formatCellValue(
    widget.calculated[address] ?? raw(address),
    cellStyle(widget.sheet, address),
    display: displayAt(address),
  );

  Future<void>? _numberDialogTask;
  Future<void> editNumberFormat() => _numberDialogTask ??= _editNumberFormat()
      .whenComplete(() => _numberDialogTask = null);
  Future<void> _editNumberFormat() async {
    if (widget.onFormat == null || widget.onNumberPreview == null) return;
    final id = widget.sheet['id'],
        range = selectedRange,
        workspaceId = widget.workspaceId;
    try {
      final addresses = selectedAddresses();
      if (!await commit() || !await commitFormula()) return;
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted ||
          widget.sheet['id'] != id ||
          selectedRange != range ||
          widget.workspaceId != workspaceId) {
        return;
      }
      final revision = widget.revision;
      final codes = {
        for (final a in addresses)
          cellStyle(widget.sheet, a)['numFmt'] ?? 'General',
      };
      final code = await showDialog<String>(
        context: context,
        builder: (_) => SheetNumberFormatDialog(
          format: codes.length == 1 ? codes.single as String : null,
          value: widget.calculated[addresses.first] ?? raw(addresses.first),
          font: cellStyle(widget.sheet, addresses.first),
          preview: widget.onNumberPreview!,
        ),
      );
      if (!mounted || code == null) return;
      if (widget.sheet['id'] != id ||
          widget.revision != revision ||
          widget.workspaceId != workspaceId) {
        throw StateError(
          'The workbook changed. Open Number format again to review the current cells.',
        );
      }
      await widget.onFormat!(addresses, {
        'numFmt': code,
      }, baseRevision: revision);
      if (mounted) gridFocus.requestFocus();
    } catch (e) {
      fail(e);
    }
  }

  Future<void>? _alignmentDialogTask;
  Future<void> editAlignment() => _alignmentDialogTask ??= _editAlignment()
      .whenComplete(() => _alignmentDialogTask = null);
  Future<void> _editAlignment() async {
    if (widget.onFormat == null) return;
    final id = widget.sheet['id'], range = selectedRange;
    try {
      final addresses = selectedAddresses();
      if (!await commit() || !await commitFormula()) return;
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || widget.sheet['id'] != id || selectedRange != range) {
        return;
      }
      final revision = widget.revision,
          value = widget.calculated[addresses.first] ?? raw(addresses.first);
      final style = cellStyle(widget.sheet, addresses.first);
      final changes = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (_) => SheetAlignmentDialog(
          styles: [for (final a in addresses) cellStyle(widget.sheet, a)],
          previewStyle: style,
          sample: formatted(addresses.first),
          value: value,
          normalFont: normalSheetFont(widget.sheet),
        ),
      );
      if (!mounted || changes == null || changes.isEmpty) return;
      if (widget.sheet['id'] != id || widget.revision != revision) {
        throw StateError(
          'The workbook changed. Open Alignment again to review the current cells.',
        );
      }
      await widget.onFormat!(addresses, changes, baseRevision: revision);
      if (mounted) gridFocus.requestFocus();
    } catch (e) {
      fail(e);
    }
  }

  String? literalText(String value) {
    if (value.startsWith("'")) return value.substring(1);
    if (value.startsWith('=') ||
        double.tryParse(value) != null ||
        const ['TRUE', 'FALSE'].contains(value.toUpperCase())) {
      return null;
    }
    return value;
  }

  Map<String, dynamic> fontAt(String address) {
    final style = cellStyle(widget.sheet, address);
    final text = formatted(address);
    return commonSheetFont(sheetFontRuns(text, style).map((r) => r.font));
  }

  Future<void> structure(String action, {int? at, int? count}) async {
    final isRows = action.endsWith('Rows');
    final ends = selectedRange.split(':');
    final (r1, c1) = parseCell(ends.first);
    final (r2, c2) = parseCell(ends.last);
    try {
      await flush();
      await widget.onStructure?.call({
        'action': action,
        'at': at ?? (isRows ? r1 : c1) + 1,
        'count': count ?? (isRows ? r2 - r1 : c2 - c1) + 1,
      });
      if (!mounted) return;
      await select(row, col, extend: false);
    } catch (e) {
      fail(e);
    }
  }

  Future<void> geometry(
    String action, {
    int? at,
    int? count,
    double? size,
  }) async {
    final rows = action.endsWith('Rows') || action == 'rowHeight';
    final area = TableArea.parse(selectedRange);
    try {
      await flush();
      if (!mounted) return;
      if (action == 'rowHeight' || action == 'columnWidth') {
        final index = (at ?? (rows ? area.top : area.left) + 1) - 1;
        final fromDialog = size == null;
        size ??= await showDialog<double>(
          context: context,
          builder: (_) => SheetSizeDialog(
            rows: rows,
            maxSize: rows ? 409 : columnMetrics.maxCharacters,
            size: rows
                ? rowLayout.extent(index) * 3 / 4
                : columnMetrics.characters(
                    widget.sheet['columnWidths']?['${index + 1}'] as num? ??
                        columnMetrics.fitPixels(columnLayout.extent(index)),
                  ),
          ),
        );
        if (size == null || !mounted) return;
        if (!rows && fromDialog) size = columnMetrics.fromCharacters(size);
      }
      await widget.onGeometry?.call({
        'axis': rows ? 'rows' : 'columns',
        'action': action.startsWith('unhideAll')
            ? 'unhideAll'
            : action.startsWith('unhide')
            ? 'unhide'
            : action.startsWith('hide')
            ? 'hide'
            : 'resize',
        'at': at ?? (rows ? area.top : area.left) + 1,
        'count':
            count ??
            (rows ? area.bottom - area.top : area.right - area.left) + 1,
        'size': ?size,
      });
      if (mounted) gridFocus.requestFocus();
    } catch (e) {
      fail(e);
    }
  }

  Future<void>? _autoFitTask;
  Future<void> autoFitRows({int? at, int? count}) =>
      autoFitDimensions(true, at: at, count: count);
  Future<void> autoFitColumns({int? at, int? count}) =>
      autoFitDimensions(false, at: at, count: count);
  Future<void> autoFitDimensions(bool rows, {int? at, int? count}) =>
      _autoFitTask ??= _autoFitDimensions(
        rows,
        at: at,
        count: count,
      ).whenComplete(() => _autoFitTask = null);
  Future<void> _autoFitDimensions(bool rows, {int? at, int? count}) async {
    if (widget.onGeometry == null) return;
    final id = widget.sheet['id'], range = selectedRange;
    final area = TableArea.parse(range);
    final first = at == null ? (rows ? area.top : area.left) : at - 1;
    final length =
        count ?? (rows ? area.bottom - area.top : area.right - area.left) + 1;
    ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? progress;
    var cancelled = false;
    try {
      if (!await commit() || !await commitFormula()) return;
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || widget.sheet['id'] != id || selectedRange != range) {
        return;
      }
      final revision = widget.revision;
      if (length > 200 || (widget.sheet['cells'] as Map).length > 2000) {
        progress = ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              rows ? 'Fitting row heights…' : 'Fitting column widths…',
            ),
            duration: const Duration(days: 1),
            action: SnackBarAction(
              label: 'Cancel',
              onPressed: () => cancelled = true,
            ),
          ),
        );
      }
      final scaler = MediaQuery.textScalerOf(context),
          direction = Directionality.of(context);
      Future<void> checkpoint() async {
        await Future<void>.delayed(Duration.zero);
        if (cancelled) {
          throw StateError('AutoFit cancelled. No dimensions changed.');
        }
        if (!mounted ||
            widget.sheet['id'] != id ||
            widget.revision != revision) {
          throw StateError('The workbook changed. Run AutoFit again.');
        }
      }

      final sizes = rows
          ? await measureSheetRows(
              sheet: widget.sheet,
              calculated: widget.calculated,
              formatted: widget.formattedCells,
              first: first,
              count: length,
              columns: columnLayout,
              scaler: scaler,
              direction: direction,
              checkpoint: checkpoint,
            )
          : await measureSheetColumns(
              sheet: widget.sheet,
              calculated: widget.calculated,
              formatted: widget.formattedCells,
              first: first,
              count: length,
              columns: columnLayout,
              scaler: scaler,
              direction: direction,
              checkpoint: checkpoint,
              metrics: columnMetrics,
            );
      progress?.close();
      progress = null;
      if (sizes.isEmpty) return;
      await widget.onGeometry!({
        'axis': rows ? 'rows' : 'columns',
        'action': 'autoFit',
        'at': first + 1,
        'count': length,
        'sizes': sizes,
        'baseRevision': revision,
        'sheetId': id,
      });
      if (mounted) gridFocus.requestFocus();
    } catch (e) {
      progress?.close();
      if (mounted) fail(e);
    }
  }

  Future<void> rowColumnAction(String action, {int? at, int? count}) =>
      action == 'autoFitRows'
      ? autoFitRows(at: at, count: count)
      : action == 'autoFitColumns'
      ? autoFitColumns(at: at, count: count)
      : action.startsWith('insert') || action.startsWith('delete')
      ? structure(action, at: at, count: count)
      : geometry(action, at: at, count: count);

  void beginResize(bool rows, int index) {
    setState(() {
      dragRows = rows;
      dragIndex = index;
      dragExtent = rows ? rowLayout.extent(index) : columnLayout.extent(index);
    });
  }

  void updateResize(double delta) {
    setState(
      () => dragExtent = (dragExtent! + delta).clamp(
        1.0,
        dragRows ? 409 * 4 / 3 : columnMetrics.pixels(255),
      ),
    );
  }

  Future<void> endResize() async {
    final rows = dragRows, index = dragIndex!, extent = dragExtent!;
    setState(() {
      dragIndex = null;
      dragExtent = null;
    });
    await geometry(
      rows ? 'rowHeight' : 'columnWidth',
      at: index + 1,
      count: 1,
      size: extent <= 5
          ? 0
          : rows
          ? double.parse((extent * 3 / 4).toStringAsFixed(2))
          : columnMetrics.fitPixels(extent),
    );
  }

  Future<void> headerMenu(int r, int c, Offset position) async {
    final selectedArea = TableArea.parse(selectedRange);
    final keepRows = c < 0
        ? r >= selectedArea.top && r <= selectedArea.bottom
        : r < 0 && c >= selectedArea.left && c <= selectedArea.right;
    if (!keepRows) {
      await select(r < 0 ? row : r, c < 0 ? col : c, extend: false);
    }
    if (!mounted) return;
    final rows = r >= 0;
    final action = await showMenu<String>(
      context: context,
      popUpAnimationStyle: AnimationStyle.noAnimation,
      position: RelativeRect.fromSize(
        position & Size.zero,
        MediaQuery.sizeOf(context),
      ),
      items: [
        PopupMenuItem(
          value: rows ? 'insertRows' : 'insertColumns',
          child: Text(rows ? 'Insert row above' : 'Insert column left'),
        ),
        PopupMenuItem(
          value: rows ? 'deleteRows' : 'deleteColumns',
          child: Text(rows ? 'Delete row' : 'Delete column'),
        ),
        if (widget.onGeometry != null) ...[
          const PopupMenuDivider(),
          PopupMenuItem(
            value: rows ? 'rowHeight' : 'columnWidth',
            child: Text(rows ? 'Row height…' : 'Column width…'),
          ),
          PopupMenuItem(
            value: rows ? 'autoFitRows' : 'autoFitColumns',
            child: Text(rows ? 'AutoFit Row Height' : 'AutoFit Column Width'),
          ),
          PopupMenuItem(
            value: rows ? 'hideRows' : 'hideColumns',
            child: Text(rows ? 'Hide row' : 'Hide column'),
          ),
          PopupMenuItem(
            value: rows ? 'unhideRows' : 'unhideColumns',
            child: Text(
              rows ? 'Unhide adjacent rows' : 'Unhide adjacent columns',
            ),
          ),
        ],
      ],
    );
    if (action != null && mounted) {
      if (action.startsWith('autoFit') && keepRows) {
        await autoFitDimensions(rows);
        return;
      }
      final visible = rows ? visibleRows : visibleColumns;
      var first = rows ? r : c, last = first;
      if (action.startsWith('unhide')) {
        while (first > 0 && visible.isHidden(first - 1)) {
          first--;
        }
        while (last + 1 < visible.limit && visible.isHidden(last + 1)) {
          last++;
        }
      }
      await rowColumnAction(action, at: first + 1, count: last - first + 1);
    }
  }

  Future<void> tableAction(Map<String, dynamic> action, {Map? table}) async {
    try {
      await flush();
      await widget.onTable?.call({
        if (table != null) 'tableId': table['id'],
        ...action,
      });
    } catch (e) {
      fail(e);
    }
  }

  String suggestedTableRange() {
    if (hasRangeSelection) return selectedRange;
    var top = row, bottom = row, left = col, right = col;
    while (top > 0 && raw(cellAddress(top - 1, col)).isNotEmpty) {
      top--;
    }
    while (left > 0 && raw(cellAddress(top, left - 1)).isNotEmpty) {
      left--;
    }
    while (right < 16383 && raw(cellAddress(top, right + 1)).isNotEmpty) {
      right++;
    }
    while (bottom < 1048575 && bottom - top < 100000) {
      var filled = false;
      for (var c = left; c <= right; c++) {
        if (raw(cellAddress(bottom + 1, c)).isNotEmpty) {
          filled = true;
          break;
        }
      }
      if (!filled) break;
      bottom++;
    }
    return '${cellAddress(top, left)}:${cellAddress(bottom.clamp(top < 1048575 ? top + 1 : top, 1048575), right)}';
  }

  Future<void> createTable() async {
    await flush();
    if (!mounted) return;
    final result = await tableCreateDialog(context, suggestedTableRange());
    if (result != null && mounted) await tableAction(result);
  }

  Future<void> sortTable(Map table) async {
    await flush();
    if (!mounted) return;
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => TableSortDialog(table: table),
    );
    if (result != null && mounted) await tableAction(result, table: table);
  }

  Future<void> sortSelection() async {
    await flush();
    if (!mounted) return;
    final table = selectedTable;
    if (table != null && !hasRangeSelection) {
      await sortTable(table);
      return;
    }
    final last = widget.sheet['rangeSort'] as Map?;
    final reuse =
        !hasRangeSelection &&
        last != null &&
        TableArea.parse(last['range']).contains(row, col);
    final initial = reuse ? last['range'] as String : suggestedTableRange();
    final a = TableArea.parse(initial);
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => TableSortDialog(
        table: {
          'range': initial,
          if (reuse) ...{
            'headers': last['headers'],
            'sort': last['keys'],
            'sortCaseSensitive': last['caseSensitive'],
          },
          'columns': [
            for (var c = a.left; c <= a.right; c++)
              {'name': 'Column ${columnLabel(c)}'},
          ],
        },
        cells: {
          for (final e in widget.calculated.entries)
            e.key: formatted(e.key as String),
        },
      ),
    );
    if (result != null && mounted) {
      try {
        await flush();
        await widget.onSortRange?.call(result);
      } catch (e) {
        fail(e);
      }
    }
  }

  Future<void> resizeTable(Map table) async {
    await flush();
    if (!mounted) return;
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => TableResizeDialog(table: table),
    );
    if (result != null && mounted) await tableAction(result, table: table);
  }

  Future<void> filterTable(Map table, int column) async {
    await flush();
    if (!mounted) return;
    final area = TableArea.parse(table['range']);
    final values = <String, String>{};
    final numericValues = <String>{};
    var truncated = false;
    if (widget.onFilterChoices != null) {
      try {
        final choices = await widget.onFilterChoices!({
          if (table['id'] != null) 'tableId': table['id'],
          'column': column,
        });
        for (final item in choices['values'] as List) {
          if (item['value'] is num) numericValues.add(item['key'] as String);
          values[item['key'] as String] = item['key'] == ''
              ? '(Blanks)'
              : item['display'] as String? ?? displayCell(item['value']);
        }
        truncated = choices['truncated'] == true;
      } catch (e) {
        fail(e);
        return;
      }
    } else {
      for (
        var r = area.top + (table['headerRows'] as int? ?? 1);
        r <= area.bottom - (table['totalsRows'] as int? ?? 0);
        r++
      ) {
        final value = widget.calculated[cellAddress(r, area.left + column)];
        final key = value?.toString() ?? '';
        if (value is num) numericValues.add(key);
        values[key] = key.isEmpty
            ? '(Blanks)'
            : formatted(cellAddress(r, area.left + column));
      }
    }
    if (!mounted) return;
    final sorted = values.entries.toList()
      ..sort((a, b) => a.value.toLowerCase().compareTo(b.value.toLowerCase()));
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => TableFilterDialog(
        table: table,
        column: column,
        values: [for (final v in sorted) (v.key, v.value)],
        truncated: truncated,
        numericValues: numericValues,
      ),
    );
    if (result != null && mounted) {
      if (table['id'] == null) {
        await rangeFilterAction(result);
      } else {
        await tableAction(result, table: table);
      }
    }
  }

  Map? get rangeFilter {
    final filter = widget.sheet['autoFilter'] as Map?;
    if (filter == null) return null;
    final a = TableArea.parse(filter['range']);
    return {
      ...filter,
      'columns': [
        for (var c = a.left; c <= a.right; c++)
          {
            'name': formatted(cellAddress(a.top, c)).trim().isEmpty
                ? 'Column ${columnLabel(c)}'
                : formatted(cellAddress(a.top, c)),
          },
      ],
    };
  }

  Future<void> rangeFilterAction(Map<String, dynamic> action) async {
    try {
      await flush();
      await widget.onAutoFilter?.call(action);
    } catch (e) {
      fail(e);
    }
  }

  Future<void> rangeFilterMenu(String action) async {
    await flush();
    if (!mounted) return;
    if (action == 'enable') {
      final range = await worksheetFilterDialog(context, suggestedTableRange());
      if (range != null && mounted) {
        await rangeFilterAction({'action': 'enable', 'range': range});
      }
    } else if (action == 'filter') {
      final f = rangeFilter;
      if (f != null) {
        final a = TableArea.parse(f['range']);
        await filterTable(f, (col - a.left).clamp(0, a.right - a.left));
      }
    } else {
      await rangeFilterAction({'action': action});
    }
  }

  Future<void> editTableText(
    Map table,
    bool formula, {
    bool total = false,
  }) async {
    await flush();
    if (!mounted) return;
    final area = TableArea.parse(table['range']);
    final ci = (col - area.left).clamp(0, area.right - area.left);
    final controller = TextEditingController(
      text: total
          ? table['columns'][ci]['totalsFormula'] ?? '='
          : formula
          ? table['columns'][ci]['formula'] ?? '='
          : table['name'],
    );
    final text = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          total
              ? 'Total for ${table['columns'][ci]['name']}'
              : formula
              ? 'Formula for ${table['columns'][ci]['name']}'
              : 'Rename table',
        ),
        content: SizedBox(
          width: 380,
          child: draftTextField(
            key: const Key('table-edit-text'),
            controller: controller,
            autofocus: true,
            decoration: InputDecoration(
              labelText: total
                  ? 'Custom total formula'
                  : formula
                  ? 'Calculated column formula'
                  : 'Table name',
              helperText: total
                  ? 'Example: =SUM(Sales[Amount])*0.08'
                  : formula
                  ? 'Fills every data row. Example: =[@Qty]*[@Price]'
                  : null,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('table-text-apply'),
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('Apply'),
          ),
        ],
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 250));
    controller.dispose();
    if (text != null && mounted) {
      await tableAction(
        total
            ? {
                'action': 'totalFunction',
                'column': ci,
                'function': 'custom',
                'formula': text,
              }
            : formula
            ? {'action': 'columnFormula', 'column': ci, 'formula': text}
            : {'action': 'rename', 'name': text},
        table: table,
      );
    }
  }

  Future<void> tableMenuAction(String action) async {
    final table = selectedTable;
    if (table == null) return;
    switch (action) {
      case 'sort':
        await sortTable(table);
      case 'filter':
        await filterTable(table, col - TableArea.parse(table['range']).left);
      case 'clearFilters':
        await tableAction({'action': 'clearFilters'}, table: table);
      case 'reapply':
        final filters = table['filters'] as Map? ?? {};
        if (filters.isNotEmpty) {
          final col = filters.keys.first;
          await tableAction({
            'action': 'filter',
            'column': int.parse(col),
            'rule': filters[col],
          }, table: table);
        }
      case 'totals':
        await tableAction({
          'action': 'totals',
          'enabled': table['totalsRows'] != 1,
        }, table: table);
      case 'totalSum':
      case 'totalAverage':
      case 'totalCount':
        await tableAction({
          'action': 'totalFunction',
          'column': col - TableArea.parse(table['range']).left,
          'function': action == 'totalSum'
              ? 'sum'
              : action == 'totalAverage'
              ? 'average'
              : 'count',
        }, table: table);
      case 'rename':
        await editTableText(table, false);
      case 'resize':
        await resizeTable(table);
      case 'columnFormula':
        await editTableText(table, true);
      case 'customTotal':
        await editTableText(table, true, total: true);
      default:
        if (action.startsWith('TableStyle')) {
          await tableAction({'action': 'style', 'style': action}, table: table);
        }
    }
  }

  String visibleTableRows(Map table) {
    final a = TableArea.parse(table['range']);
    final first = a.top + (table['headerRows'] as int? ?? 1);
    final end = a.bottom + 1 - (table['totalsRows'] as int? ?? 0);
    final count =
        end - first - (visibleRows.before(end) - visibleRows.before(first));
    return '$count ${count == 1 ? 'row' : 'rows'} shown';
  }

  Color tableColor(Map table) => switch (table['style']) {
    'TableStyleMedium4' => const Color(0xff26734b),
    'TableStyleMedium9' => const Color(0xffa34f19),
    'TableStyleLight1' => const Color(0xff565e69),
    _ => const Color(0xff285e91),
  };

  Color? color(dynamic value) {
    if (value is! String) return null;
    final n = int.tryParse(value.replaceFirst('#', ''), radix: 16);
    return n == null ? null : Color(0xff000000 | n);
  }

  SheetOverflowIndex? _overflowIndex;
  final _overflowPainters = <String, SheetFontRenderBox?>{};
  TextScaler _overflowScaler = TextScaler.noScaling;
  TextDirection _overflowDirection = TextDirection.ltr;

  void _clearOverflowPainters() {
    for (final painter in _overflowPainters.values) {
      painter?.dispose();
    }
    _overflowPainters.clear();
  }

  SheetFontRenderBox? _overflowPainter(int r, int c) {
    final address = cellAddress(r, c);
    if (_overflowPainters.containsKey(address)) {
      final cached = _overflowPainters.remove(address);
      _overflowPainters[address] = cached;
      return cached;
    }
    if (_overflowPainters.length >= 512) {
      _overflowPainters.remove(_overflowPainters.keys.first)?.dispose();
    }
    _overflowPainters[address] = null;
    if ((editing || hasValidationDropdown) && r == row && c == col) return null;
    if (displayAt(address)?['isError'] == true) return null;
    final value = widget.calculated[address] ?? raw(address);
    if (value is! String || value.isEmpty) return null;
    if (!widget.calculated.containsKey(address) &&
        (value.startsWith('=') ||
            num.tryParse(value) != null ||
            const ['TRUE', 'FALSE'].contains(value.toUpperCase()))) {
      return null;
    }
    final style = numberDisplayStyle(
      cellStyle(widget.sheet, address),
      displayAt(address),
    );
    final alignment = style['horizontalAlignment'] ?? 'general';
    if (!const ['general', 'left', 'right', 'center'].contains(alignment) ||
        style['wrapText'] == true ||
        style['shrinkToFit'] == true ||
        (style['textRotation'] as num? ?? 0) != 0 ||
        (style['_dataBar'] as Map?)?['showValue'] == false) {
      return null;
    }
    final width = columnExtent(c), active = r == row && c == col;
    final padding = width < 42 ? 0.0 : 9.0;
    final painter = SheetFontRenderBox(
      sheetFontRuns(formatted(address), style),
      color(style['color']) ?? const Color(0xff242424),
      _overflowDirection,
      _overflowScaler,
      CellTextLayout(
        style,
        value: value,
        normalFont: normalSheetFont(widget.sheet),
      ),
    )..overflowPaint = true;
    painter.layout(
      BoxConstraints.tight(
        Size(
          (width - padding * 2 - (active ? 3.2 : 1)).clamp(0, double.infinity),
          (rowExtent(r) - 4 - (active ? 3.2 : 1)).clamp(0, double.infinity),
        ),
      ),
    );
    if (painter.textBounds.left >= 0 &&
        painter.textBounds.right <= painter.size.width) {
      painter.dispose();
      return null;
    }
    _overflowPainters[address] = painter;
    return painter;
  }

  void _paintOverflow(
    PaintingContext context,
    Offset offset,
    List<SheetGridPaintCell> cells,
  ) {
    for (final target in cells) {
      final r = target.row, c = target.column;
      if (r < 0 || c < 0 || (editing && r == row && c == col)) continue;
      final candidates =
          _overflowIndex?.candidates(r, c, displayedFrozenColumns) ??
          const <int>[];
      final origins = <int, Offset>{};
      final fragments = <SheetOverflowFragment>[];
      for (final source in candidates) {
        final painter = _overflowPainter(r, source);
        if (painter == null) continue;
        final active = r == row && source == col;
        final padding = columnExtent(source) < 42 ? 0.0 : 9.0;
        final origin =
            offset +
            target.bounds.topLeft +
            Offset(
              columnLayout.offset(source) -
                  columnLayout.offset(c) +
                  padding +
                  (active ? 1.6 : 0),
              2 + (active ? 1.6 : 0),
            );
        origins[source] = origin;
        fragments.add(
          SheetOverflowFragment(source, painter.textBounds.shift(origin)),
        );
      }
      if (fragments.isEmpty) continue;
      final active = r == row && c == col;
      final selectedArea = hasRangeSelection ? selectionArea : null;
      final style = numberDisplayStyle(
        cellStyle(widget.sheet, cellAddress(r, c)),
        displayAt(cellAddress(r, c)),
      );
      final selected = active || selectedArea?.contains(r, c) == true;
      var targetRect = target.bounds.shift(offset);
      if (active) targetRect = targetRect.deflate(1.6);
      for (final fragment in clipOverflowFragments(fragments)) {
        final painter = _overflowPainters[cellAddress(r, fragment.source)]!;
        final origin = origins[fragment.source]!;
        final content = origin & painter.size;
        final regions = fragment.source == c
            ? [
                Rect.fromLTRB(
                  targetRect.left,
                  targetRect.top,
                  content.left,
                  targetRect.bottom,
                ),
                Rect.fromLTRB(
                  content.right,
                  targetRect.top,
                  targetRect.right,
                  targetRect.bottom,
                ),
              ]
            : [targetRect];
        for (final region in regions) {
          final clip = region.intersect(fragment.ink);
          if (clip.isEmpty) continue;
          context.canvas.save();
          context.canvas.clipRect(clip);
          paintCellFill(
            context.canvas,
            target.bounds.shift(offset),
            style['fill'],
            Colors.white,
            selected: selected,
          );
          context.canvas.restore();
          painter.paintWithClip(context, origin, clip);
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    _syncEditMode();
    _clearOverflowPainters();
    _overflowScaler = MediaQuery.textScalerOf(context);
    _overflowDirection = Directionality.of(context);
    final worksheetFilter = rangeFilter;
    final filterArea = worksheetFilter == null
        ? null
        : TableArea.parse(worksheetFilter['range']);
    _overflowIndex ??= SheetOverflowIndex(
      {...widget.calculated, ...widget.sheet['cells'] as Map},
      visibleColumns,
      [
        if (filterArea != null)
          TableArea(
            filterArea.top,
            filterArea.left,
            filterArea.top,
            filterArea.right,
          ),
        for (final range in widget.sheet['mergedRanges'] as List? ?? [])
          TableArea.parse(range as String),
        for (final table in widget.sheet['tables'] as List? ?? [])
          TableArea.parse(table['range'] as String),
      ],
    );
    if (widget.referenceOwner != null) {
      return _grid(worksheetFilter, filterArea);
    }
    final activeFont = fontAt(selected);
    return Column(
      children: [
        if (_entryPaused && _entryKeys.isNotEmpty)
          Material(
            key: const Key('pending-sheet-entries'),
            color: const Color(0xfffff4d6),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _sameEntryContext
                          ? 'More typing is waiting. Correct this cell and press Enter, or press Esc to skip it.'
                          : 'The worksheet changed. Waiting typing has not been applied.',
                    ),
                  ),
                  if (!_sameEntryContext)
                    TextButton(
                      key: const Key('copy-waiting-keys'),
                      onPressed: _copyWaitingKeys,
                      child: const Text('Copy typed keys'),
                    ),
                  TextButton(
                    key: const Key('discard-queued-typing'),
                    onPressed: _discardQueuedTyping,
                    child: const Text('Discard waiting entries'),
                  ),
                ],
              ),
            ),
          ),
        Container(
          height: 82,
          color: const Color(0xfffafafa),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: LayoutBuilder(
            builder: (context, viewport) {
              final wide = viewport.maxWidth >= 900;
              final divider = VerticalDivider(width: wide ? 24 : 12);
              // Keep the last commands in reach alongside the assistant.
              // At compact widths use two rows like the adjacent groups.
              Widget commands(List<Widget> buttons) {
                if (buttons.isEmpty) return const SizedBox.shrink();
                if (wide) return Row(children: buttons);
                return Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (final button in buttons)
                      SizedBox(width: 48, height: 34, child: button),
                  ],
                );
              }

              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    Column(
                      children: [
                        Row(
                          children: [
                            if (widget.onCutCommand != null)
                              commandButton(
                                key: const Key('cut-cells'),
                                tooltip: 'Cut cells',
                                constraints: const BoxConstraints(
                                  minWidth: 32,
                                  minHeight: 40,
                                ),
                                padding: const EdgeInsets.all(4),
                                visualDensity: VisualDensity.compact,
                                onPressed: cut,
                                icon: const Icon(Icons.content_cut, size: 20),
                              ),
                            commandButton(
                              tooltip: 'Copy cells',
                              constraints: const BoxConstraints(
                                minWidth: 32,
                                minHeight: 40,
                              ),
                              padding: const EdgeInsets.all(4),
                              visualDensity: VisualDensity.compact,
                              onPressed: copy,
                              icon: const Icon(Icons.content_copy, size: 20),
                            ),
                            commandButton(
                              tooltip: 'Paste cells',
                              constraints: const BoxConstraints(
                                minWidth: 32,
                                minHeight: 40,
                              ),
                              padding: const EdgeInsets.all(4),
                              visualDensity: VisualDensity.compact,
                              onPressed: () => paste(),
                              icon: const Icon(Icons.content_paste, size: 22),
                            ),
                            SizedBox(
                              width: 24,
                              child: commandMenu<String>(
                                key: const Key('paste-cells-menu'),
                                tooltip: 'Paste options',
                                enabled: _cut == null,
                                icon: const Icon(
                                  Icons.arrow_drop_down,
                                  size: 18,
                                ),
                                onSelected: (value) {
                                  if (value == 'special') {
                                    pasteSpecial();
                                  } else if (value == 'text') {
                                    paste(textOnly: true);
                                  } else {
                                    paste(mode: value);
                                  }
                                },
                                itemBuilder: (_) => const [
                                  PopupMenuItem(
                                    value: 'all',
                                    child: Text('Cells and formatting'),
                                  ),
                                  PopupMenuItem(
                                    value: 'values',
                                    child: Text('Values only'),
                                  ),
                                  PopupMenuItem(
                                    value: 'formulas',
                                    child: Text('Formulas and values'),
                                  ),
                                  PopupMenuItem(
                                    value: 'formats',
                                    child: Text('Formatting only'),
                                  ),
                                  PopupMenuDivider(),
                                  PopupMenuItem(
                                    value: 'text',
                                    child: Text('Paste text'),
                                  ),
                                  PopupMenuItem(
                                    value: 'special',
                                    child: Text('Paste special…'),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const Text(
                          'Clipboard',
                          style: TextStyle(fontSize: 9, color: Colors.grey),
                        ),
                      ],
                    ),
                    divider,
                    Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        SizedBox(
                          width: 120,
                          height: 24,
                          child: Row(
                            children: [
                              Expanded(
                                child: TextButton(
                                  key: const Key('cell-font-button'),
                                  onPressed: editFont,
                                  style: TextButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 2,
                                    ),
                                    minimumSize: Size.zero,
                                  ),
                                  child: Text(
                                    '${activeFont['fontName'] ?? 'Mixed fonts'} · ${activeFont['fontSize'] == null ? 'Mixed sizes' : fontPoints(activeFont['fontSize'] as num)}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                ),
                              ),
                              if (!wide)
                                SizedBox(
                                  width: 24,
                                  height: 24,
                                  child: commandButton(
                                    key: const Key('cell-alignment-button'),
                                    tooltip: 'Alignment…',
                                    onPressed: editAlignment,
                                    padding: EdgeInsets.zero,
                                    icon: const Icon(
                                      Icons.format_align_left,
                                      size: 17,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        SizedBox(
                          height: 40,
                          child: Row(
                            children: [
                              commandButton(
                                tooltip: 'Bold',
                                constraints: _compact,
                                padding: EdgeInsets.zero,
                                style: _compactStyle,
                                onPressed: () => format({
                                  'bold': activeFont['bold'] != true,
                                }),
                                icon: const Icon(Icons.format_bold, size: 19),
                              ),
                              commandButton(
                                tooltip: 'Italic',
                                constraints: _compact,
                                padding: EdgeInsets.zero,
                                style: _compactStyle,
                                onPressed: () => format({
                                  'italic': activeFont['italic'] != true,
                                }),
                                icon: const Icon(Icons.format_italic, size: 19),
                              ),
                              commandMenu<String>(
                                key: const Key('fill-color-menu'),
                                tooltip: 'Fill color',
                                padding: EdgeInsets.zero,
                                style: _compactStyle,
                                icon: const Icon(
                                  Icons.format_color_fill,
                                  size: 19,
                                ),
                                onSelected: _chooseFill,
                                itemBuilder: (_) => [
                                  const PopupMenuItem(
                                    key: Key('fill-none'),
                                    value: 'none',
                                    child: Text('No Fill'),
                                  ),
                                  const PopupMenuItem(
                                    key: Key('fill-custom'),
                                    value: 'custom',
                                    child: Text('More Colors and Effects…'),
                                  ),
                                  const SwatchGrid(
                                    valuePrefix: '',
                                    colors: [
                                      ('#FFF2CC', 'Light Yellow'),
                                      ...standardColors,
                                    ],
                                  ),
                                ],
                              ),
                              if (widget.onBorders != null)
                                commandMenu<String>(
                                  key: const Key('borders-menu'),
                                  tooltip: 'Borders',
                                  padding: EdgeInsets.zero,
                                  style: _compactStyle,
                                  icon: const Icon(
                                    Icons.border_all_outlined,
                                    size: 19,
                                  ),
                                  onSelected: applyBorders,
                                  constraints: const BoxConstraints(
                                    minWidth: 270,
                                    maxWidth: 280,
                                  ),
                                  itemBuilder: (_) => borderMenu(
                                    borderLine,
                                    borderColor,
                                    _borderTool,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (wide) ...[
                      divider,
                      Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          SizedBox(
                            height: 24,
                            child: TextButton(
                              key: const Key('cell-alignment-button'),
                              onPressed: editAlignment,
                              style: TextButton.styleFrom(
                                padding: EdgeInsets.zero,
                                minimumSize: Size.zero,
                              ),
                              child: const Text(
                                'Alignment…',
                                style: TextStyle(fontSize: 11),
                              ),
                            ),
                          ),
                          SizedBox(
                            width: 128,
                            height: 32,
                            child: Row(
                              children: [
                                for (final (value, icon, label) in const [
                                  (
                                    'left',
                                    Icons.format_align_left,
                                    'Align left',
                                  ),
                                  (
                                    'center',
                                    Icons.format_align_center,
                                    'Center text',
                                  ),
                                  (
                                    'right',
                                    Icons.format_align_right,
                                    'Align right',
                                  ),
                                ])
                                  SizedBox(
                                    width: 32,
                                    height: 32,
                                    child: commandButton(
                                      tooltip: label,
                                      padding: EdgeInsets.zero,
                                      onPressed: () => format({
                                        'horizontalAlignment': value,
                                      }),
                                      icon: Icon(icon, size: 18),
                                    ),
                                  ),
                                SizedBox(
                                  width: 32,
                                  height: 32,
                                  child: commandButton(
                                    tooltip: 'Wrap text',
                                    padding: EdgeInsets.zero,
                                    onPressed: () => format({
                                      'wrapText':
                                          cellStyle(
                                            widget.sheet,
                                            cellAddress(row, col),
                                          )['wrapText'] !=
                                          true,
                                      'shrinkToFit': false,
                                    }),
                                    icon: const Icon(Icons.wrap_text, size: 18),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                    divider,
                    Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        DropdownButtonHideUnderline(
                          child: DropdownButton<String>(
                            isDense: true,
                            hint: const Text(
                              'Number format',
                              style: TextStyle(fontSize: 12),
                            ),
                            items: const [
                              DropdownMenuItem(
                                value: 'General',
                                child: Text('General'),
                              ),
                              DropdownMenuItem(
                                value: '#,##0.00',
                                child: Text('Number'),
                              ),
                              DropdownMenuItem(
                                value: r'$#,##0.00',
                                child: Text('Currency'),
                              ),
                              DropdownMenuItem(
                                value: '0.00%',
                                child: Text('Percentage'),
                              ),
                            ],
                            onChanged: (v) {
                              if (v != null) format({'numFmt': v});
                            },
                          ),
                        ),
                        SizedBox(
                          height: 24,
                          child: TextButton(
                            onPressed: widget.onNumberPreview == null
                                ? null
                                : editNumberFormat,
                            child: const Text(
                              'More formats…',
                              style: TextStyle(fontSize: 10),
                            ),
                          ),
                        ),
                      ],
                    ),
                    divider,
                    Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        SizedBox(
                          width: 48,
                          height: 21,
                          child: Row(
                            children: [
                              SizedBox(
                                width: 24,
                                child: commandButton(
                                  tooltip: 'Chart',
                                  padding: const EdgeInsets.all(2),
                                  onPressed: () =>
                                      setState(() => chart = !chart),
                                  icon: const Icon(Icons.bar_chart, size: 17),
                                ),
                              ),
                              SizedBox(
                                width: 24,
                                child: Tooltip(
                                  message:
                                      'Format Painter (double-click to keep it on, $painterModifier+C / V)',
                                  child: Semantics(
                                    button: true,
                                    selected: painterToken != null,
                                    child: InkWell(
                                      key: const Key('sheet-format-painter'),
                                      onTap: widget.onPainterCommand == null
                                          ? null
                                          : () => painterToken == null
                                                ? startFormatPainter()
                                                : stopFormatPainter(),
                                      onDoubleTap:
                                          widget.onPainterCommand == null
                                          ? null
                                          : () => startFormatPainter(
                                              sticky: true,
                                            ),
                                      child: Icon(
                                        Icons.format_paint,
                                        semanticLabel: 'Format Painter',
                                        size: 16,
                                        color: painterToken == null
                                            ? null
                                            : const Color(0xff107c41),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (widget.onFill != null)
                          commandMenu<String>(
                            key: const Key('fill-cells-menu'),
                            tooltip: 'Fill cells',
                            onSelected: fillSelection,
                            itemBuilder: (_) => [
                              PopupMenuItem(
                                value: 'down',
                                child: Text(
                                  defaultTargetPlatform == TargetPlatform.macOS
                                      ? 'Fill down  ·  ⌘D'
                                      : 'Fill down  ·  Ctrl+D',
                                ),
                              ),
                              PopupMenuItem(
                                value: 'right',
                                child: Text(
                                  defaultTargetPlatform == TargetPlatform.macOS
                                      ? 'Fill right  ·  ⌘R'
                                      : 'Fill right  ·  Ctrl+R',
                                ),
                              ),
                              const PopupMenuItem(
                                value: 'up',
                                child: Text('Fill up'),
                              ),
                              const PopupMenuItem(
                                value: 'left',
                                child: Text('Fill left'),
                              ),
                            ],
                            child: const SizedBox(
                              width: 48,
                              height: 21,
                              child: Center(
                                child: Text(
                                  'Fill ▾',
                                  style: TextStyle(fontSize: 12),
                                ),
                              ),
                            ),
                          ),
                        if (widget.onClear != null)
                          commandMenu<String>(
                            key: const Key('clear-cells-menu'),
                            tooltip: 'Clear',
                            onSelected: clearSelection,
                            itemBuilder: (_) => const [
                              PopupMenuItem(
                                key: Key('clear-all'),
                                value: 'all',
                                child: Text('Clear All'),
                              ),
                              PopupMenuItem(
                                key: Key('clear-formats'),
                                value: 'formats',
                                child: Text('Clear Formats'),
                              ),
                              PopupMenuItem(
                                key: Key('clear-contents'),
                                value: 'contents',
                                child: Text('Clear Contents  ·  Delete'),
                              ),
                              PopupMenuItem(
                                key: Key('clear-notes'),
                                value: 'notes',
                                child: Text('Clear Comments and Notes'),
                              ),
                              PopupMenuItem(
                                key: Key('clear-hyperlinks'),
                                value: 'hyperlinks',
                                child: Text('Clear Hyperlinks'),
                              ),
                            ],
                            child: const SizedBox(
                              width: 48,
                              height: 21,
                              child: Center(
                                child: Text(
                                  'Clear ▾',
                                  style: TextStyle(fontSize: 12),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (widget.onValidation != null)
                          SizedBox(
                            width: 48,
                            height: 32,
                            child: commandButton(
                              key: const Key('data-validation-button'),
                              tooltip: 'Data validation',
                              icon: const Icon(Icons.rule, size: 20),
                              onPressed: editValidation,
                            ),
                          ),
                        if (widget.onView != null)
                          SizedBox(
                            width: 48,
                            height: 32,
                            child: commandMenu<String>(
                              key: const Key('freeze-panes-menu'),
                              tooltip: 'Freeze panes',
                              icon: const Icon(
                                Icons.view_quilt_outlined,
                                size: 20,
                              ),
                              onSelected: freezePanes,
                              itemBuilder: (_) => [
                                PopupMenuItem(
                                  value: 'selection',
                                  enabled: row > 0 || col > 0,
                                  child: const Text(
                                    'Freeze panes at selection',
                                  ),
                                ),
                                const PopupMenuItem(
                                  value: 'topRow',
                                  child: Text('Freeze top row'),
                                ),
                                const PopupMenuItem(
                                  value: 'firstColumn',
                                  child: Text('Freeze first column'),
                                ),
                                const PopupMenuDivider(),
                                PopupMenuItem(
                                  value: 'unfreeze',
                                  enabled: widget.sheet['frozenPane'] != null,
                                  child: const Text('Unfreeze panes'),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                    if (widget.onTable != null ||
                        widget.onConditionalFormat != null)
                      Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (widget.onConditionalFormat != null)
                            SizedBox(
                              width: 48,
                              height: 32,
                              child: commandButton(
                                key: const Key('conditional-format-button'),
                                tooltip:
                                    _conditionalViewError ??
                                    (widget.conditionalWarnings.isNotEmpty
                                        ? 'Conditional formatting · some rules are not displayed'
                                        : 'Conditional formatting'),
                                onPressed: editConditionalFormats,
                                icon: Icon(
                                  _conditionalViewError != null ||
                                          widget.conditionalWarnings.isNotEmpty
                                      ? Icons.warning_amber
                                      : Icons.format_color_fill,
                                  size: 20,
                                ),
                              ),
                            ),
                          if (widget.onTable != null)
                            SizedBox(
                              width: 48,
                              height: 32,
                              child: commandButton(
                                key: const Key('table-create'),
                                tooltip: 'Format as table',
                                onPressed: createTable,
                                icon: const Icon(
                                  Icons.table_chart_outlined,
                                  size: 21,
                                ),
                              ),
                            ),
                        ],
                      ),
                    commands([
                      if (widget.onSortRange != null)
                        commandButton(
                          key: const Key('sort-range-button'),
                          tooltip: 'Sort',
                          onPressed: sortSelection,
                          icon: const Icon(Icons.sort_by_alpha, size: 20),
                        ),
                      if (widget.onAutoFilter != null)
                        commandMenu<String>(
                          key: const Key('range-filter-menu'),
                          tooltip: 'Worksheet filters',
                          icon: Icon(
                            rangeFilter == null
                                ? Icons.filter_alt_outlined
                                : Icons.filter_alt,
                            size: 20,
                          ),
                          onSelected: rangeFilterMenu,
                          itemBuilder: (_) => [
                            if (rangeFilter == null)
                              const PopupMenuItem(
                                value: 'enable',
                                child: Text('Filter a range'),
                              )
                            else ...[
                              const PopupMenuItem(
                                value: 'filter',
                                child: Text('Filter selected column'),
                              ),
                              const PopupMenuItem(
                                value: 'reapply',
                                child: Text('Reapply worksheet filters'),
                              ),
                              const PopupMenuItem(
                                value: 'clearFilters',
                                child: Text('Clear worksheet filters'),
                              ),
                              const PopupMenuDivider(),
                              const PopupMenuItem(
                                value: 'remove',
                                child: Text('Remove worksheet filter'),
                              ),
                            ],
                          ],
                        ),
                    ]),
                    commands([
                      if (widget.onTable != null && selectedTable != null)
                        commandMenu<String>(
                          key: const Key('table-menu'),
                          tooltip: 'Table options',
                          icon: const Icon(Icons.filter_list, size: 21),
                          onSelected: tableMenuAction,
                          itemBuilder: (_) => const [
                            PopupMenuItem(
                              value: 'sort',
                              child: Text('Sort table'),
                            ),
                            PopupMenuItem(
                              value: 'filter',
                              child: Text('Filter selected column'),
                            ),
                            PopupMenuItem(
                              value: 'reapply',
                              child: Text('Reapply filters'),
                            ),
                            PopupMenuItem(
                              value: 'clearFilters',
                              child: Text('Clear all filters'),
                            ),
                            PopupMenuDivider(),
                            PopupMenuItem(
                              value: 'rename',
                              child: Text('Rename table'),
                            ),
                            PopupMenuItem(
                              value: 'resize',
                              child: Text('Resize table'),
                            ),
                            PopupMenuItem(
                              value: 'columnFormula',
                              child: Text('Calculated column'),
                            ),
                            PopupMenuDivider(),
                            PopupMenuItem(
                              value: 'totals',
                              child: Text('Show / hide totals row'),
                            ),
                            PopupMenuItem(
                              value: 'totalSum',
                              child: Text('Total selected column: Sum'),
                            ),
                            PopupMenuItem(
                              value: 'totalAverage',
                              child: Text('Total selected column: Average'),
                            ),
                            PopupMenuItem(
                              value: 'totalCount',
                              child: Text('Total selected column: Count'),
                            ),
                            PopupMenuItem(
                              value: 'customTotal',
                              child: Text('Custom total formula'),
                            ),
                            PopupMenuDivider(),
                            PopupMenuItem(
                              value: 'TableStyleMedium2',
                              child: Text('Blue table style'),
                            ),
                            PopupMenuItem(
                              value: 'TableStyleMedium4',
                              child: Text('Green table style'),
                            ),
                            PopupMenuItem(
                              value: 'TableStyleMedium9',
                              child: Text('Orange table style'),
                            ),
                            PopupMenuItem(
                              value: 'TableStyleLight1',
                              child: Text('Gray table style'),
                            ),
                          ],
                        ),
                      if (widget.onStructure != null)
                        commandMenu<String>(
                          key: const Key('structure-menu'),
                          tooltip: 'Rows and columns',
                          icon: const Icon(Icons.table_rows_outlined, size: 21),
                          onSelected: (action) => rowColumnAction(action),
                          itemBuilder: (_) => [
                            const PopupMenuItem(
                              value: 'insertRows',
                              child: Text('Insert selected rows above'),
                            ),
                            PopupMenuItem(
                              value: 'insertColumns',
                              child: Text('Insert selected columns left'),
                            ),
                            PopupMenuDivider(),
                            PopupMenuItem(
                              value: 'deleteRows',
                              child: Text('Delete selected rows'),
                            ),
                            PopupMenuItem(
                              value: 'deleteColumns',
                              child: Text('Delete selected columns'),
                            ),
                            if (widget.onGeometry != null) ...const [
                              PopupMenuDivider(),
                              PopupMenuItem(
                                value: 'rowHeight',
                                child: Text('Row height…'),
                              ),
                              PopupMenuItem(
                                value: 'autoFitRows',
                                child: Text('AutoFit Row Height'),
                              ),
                              PopupMenuItem(
                                value: 'columnWidth',
                                child: Text('Column width…'),
                              ),
                              PopupMenuItem(
                                value: 'autoFitColumns',
                                child: Text('AutoFit Column Width'),
                              ),
                              PopupMenuItem(
                                value: 'hideRows',
                                child: Text('Hide selected rows'),
                              ),
                              PopupMenuItem(
                                value: 'hideColumns',
                                child: Text('Hide selected columns'),
                              ),
                              PopupMenuItem(
                                value: 'unhideRows',
                                child: Text('Unhide selected rows'),
                              ),
                              PopupMenuItem(
                                value: 'unhideColumns',
                                child: Text('Unhide selected columns'),
                              ),
                              PopupMenuDivider(),
                              PopupMenuItem(
                                value: 'unhideAllRows',
                                child: Text('Unhide all rows'),
                              ),
                              PopupMenuItem(
                                value: 'unhideAllColumns',
                                child: Text('Unhide all columns'),
                              ),
                            ],
                          ],
                        ),
                    ]),
                  ],
                ),
              );
            },
          ),
        ).inWorkspacePane(WorkspacePane.commands),
        Container(
          height: formulaExpanded ? 132 : 39,
          color: const Color(0xffffffff),
          padding: const EdgeInsets.symmetric(horizontal: 15),
          child: Row(
            children: [
              SizedBox(
                width: 100,
                child: Semantics(
                  container: true,
                  explicitChildNodes: true,
                  label: 'Name box',
                  child: draftTextField(
                    formField: true,
                    key: ValueKey(selectedRange),
                    initialValue: selectedRange,
                    style: const TextStyle(fontSize: 12),
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      isDense: true,
                      contentPadding: EdgeInsets.all(7),
                    ),
                    onFieldSubmitted: goTo,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              const Text(
                'ƒx',
                style: TextStyle(
                  fontFamily: 'Georgia',
                  fontSize: 21,
                  color: Color(0xffa49b88),
                ),
              ),
              const SizedBox(width: 15),
              Expanded(
                // A draft history belongs to this cell and its committed value.
                // Reusing it after navigation can copy the previous cell's text
                // into the newly selected cell when the user presses Undo.
                child: KeyedSubtree(
                  key: ValueKey((widget.sheet['id'], selected, raw(selected))),
                  child: SheetEditingKeys(
                    intercept: (event) {
                      final pending = _capturePendingEntry(event);
                      if (pending != KeyEventResult.ignored) return pending;
                      if (!formulaFocus.hasFocus) return KeyEventResult.ignored;
                      // A clean formula is a toolbar stop. Once the user
                      // types, Tab commits and navigates in the worksheet.
                      if (_traverseFormula(event)) {
                        return KeyEventResult.handled;
                      }
                      if (!formulaController.text.startsWith('=')) {
                        return KeyEventResult.ignored;
                      }
                      return _pointKey(event);
                    },
                    controller: formulaController,
                    focus: formulaFocus,
                    onCommit: (r, c) => finishEditing(r, c, formula: true),
                    onCancel: () => cancelEditing(formula: true),
                    child: Semantics(
                      container: true,
                      explicitChildNodes: true,
                      label: 'Formula bar',
                      child: draftTextField(
                        key: const Key('formula'),
                        onChanged: (_) {
                          formulaDirty = true;
                          _syncEditMode();
                        },
                        controller: formulaController,
                        focusNode: formulaFocus,
                        maxLines: null,
                        keyboardType: TextInputType.multiline,
                        textInputAction: TextInputAction.done,
                        style: const TextStyle(
                          fontFamily: 'Menlo',
                          fontSize: 12,
                        ),
                        decoration: InputDecoration(
                          border: InputBorder.none,
                          // A spilled cell shows its formula, greyed, as in
                          // Excel; typing replaces the cell.
                          hintText: switch (activeSpill) {
                            (_, final anchor)
                                when anchor != selected &&
                                    raw(selected).isEmpty =>
                              raw(anchor),
                            _ => 'Value or formula',
                          },
                        ),
                        onSubmitted: (_) => finishEditing(1, 0, formula: true),
                      ),
                    ),
                  ),
                ),
              ),
              TextFieldTapRegion(
                child: commandButton(
                  key: const Key('expand-formula'),
                  tooltip: formulaExpanded
                      ? 'Collapse formula bar'
                      : 'Expand formula bar',
                  onPressed: () =>
                      setState(() => formulaExpanded = !formulaExpanded),
                  icon: Icon(
                    formulaExpanded ? Icons.expand_less : Icons.expand_more,
                    size: 18,
                  ),
                ),
              ),
              commandButton(
                tooltip: 'Chart from columns A and B',
                onPressed: () => setState(() => chart = !chart),
                icon: const Icon(Icons.bar_chart, size: 18),
              ),
              Builder(
                builder: (buttonContext) => TextButton(
                  key: const Key('cell-actions'),
                  onPressed: () {
                    final box = buttonContext.findRenderObject() as RenderBox;
                    cellActions(box.localToGlobal(Offset(0, box.size.height)));
                  },
                  child: const Text('Cell actions ▾'),
                ),
              ),
            ],
          ),
        ).inWorkspacePane(WorkspacePane.formula),
        if (_borderTool case final tool?)
          BorderToolBar(
            tool: tool,
            line: borderLine,
            color: borderColor,
            range: _stroke == null ? null : _strokeRange(_stroke!),
            onDone: _finishDrawing,
          ),
        if (painterToken != null)
          PainterBar(
            key: const Key('sheet-painter-status'),
            sticky: painterSticky,
            explicit: _explicitPainter,
            source: _paintSource,
            preview: _paintPreview == null ? null : _rangeText(_paintPreview!),
            accent: const Color(0xff11633e),
            onApply: _paintDone != null
                ? null
                : () {
                    gridFocus.requestFocus();
                    unawaited(_paintFormats());
                  },
            onCancel: stopFormatPainter,
          ).inWorkspacePane(WorkspacePane.commands),
        if (_cut case final cut?)
          Material(
            key: const Key('cut-cells-status'),
            color: const Color(0xffe9f5ed),
            child: Padding(
              padding: const EdgeInsets.only(left: 14, right: 8),
              child: Row(
                children: [
                  const Icon(
                    Icons.content_cut,
                    size: 16,
                    color: Color(0xff11633e),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        'Move ${cut.label} · Select a destination and paste',
                        style: const TextStyle(
                          fontSize: 13,
                          color: Color(0xff16462d),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => paste(),
                    child: const Text('Paste here'),
                  ),
                  TextButton(
                    onPressed: cancelCut,
                    child: const Text('Cancel (Esc)'),
                  ),
                ],
              ),
            ),
          ),
        if (extendSelectionMode)
          Container(
            key: const Key('extend-selection-status'),
            color: const Color(0xffedf4ef),
            padding: const EdgeInsets.only(left: 14, right: 8),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'Extend selection · click a cell or use arrow keys',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
                TextButton(
                  key: const Key('finish-selection'),
                  onPressed: () => setExtendSelection(false),
                  child: const Text('Finish selection'),
                ),
              ],
            ),
          ),
        if (!validationHintDismissed &&
            validationAt(selected)?['showInputMessage'] == true &&
            ('${validationAt(selected)?['promptTitle'] ?? ''}${validationAt(selected)?['prompt'] ?? ''}')
                .isNotEmpty)
          Container(
            key: const Key('validation-input-message'),
            color: const Color(0xfffff8df),
            padding: const EdgeInsets.only(left: 14),
            child: Row(
              children: [
                const Icon(Icons.info_outline, size: 16),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    [
                      validationAt(selected)?['promptTitle'],
                      validationAt(selected)?['prompt'],
                    ].where((s) => s != null && s != '').join(' — '),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
                commandButton(
                  tooltip: 'Dismiss input message',
                  icon: const Icon(Icons.close, size: 16),
                  onPressed: () =>
                      setState(() => validationHintDismissed = true),
                ),
              ],
            ),
          ),
        if (selectedTable case final Map table)
          Container(
            height: 30,
            color: const Color(0xffedf4ef),
            padding: const EdgeInsets.symmetric(horizontal: 15),
            child: Row(
              children: [
                Icon(Icons.table_chart, size: 15, color: tableColor(table)),
                const SizedBox(width: 8),
                Text(
                  '${table['name']}  ·  ${table['range']}',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                if ((table['filters'] as Map? ?? {}).isNotEmpty)
                  Text(
                    visibleTableRows(table),
                    style: const TextStyle(fontSize: 11),
                  ),
                if ((table['filters'] as Map? ?? {}).isNotEmpty)
                  TextButton(
                    onPressed: () =>
                        tableAction({'action': 'clearFilters'}, table: table),
                    child: const Text(
                      'Clear filters',
                      style: TextStyle(fontSize: 11),
                    ),
                  ),
              ],
            ),
          ),
        if (worksheetFilter != null)
          Container(
            height: 30,
            color: const Color(0xffedf4ef),
            padding: const EdgeInsets.symmetric(horizontal: 15),
            child: Row(
              children: [
                const Icon(
                  Icons.filter_alt_outlined,
                  size: 15,
                  color: Color(0xff217346),
                ),
                const SizedBox(width: 8),
                Text(
                  'Filter · ${worksheetFilter['range']}',
                  style: const TextStyle(fontSize: 11),
                ),
                const Spacer(),
                Text(
                  visibleTableRows(worksheetFilter),
                  style: const TextStyle(fontSize: 11),
                ),
                if ((worksheetFilter['filters'] as Map).isNotEmpty)
                  TextButton(
                    onPressed: () =>
                        rangeFilterAction({'action': 'clearFilters'}),
                    child: const Text(
                      'Clear filters',
                      style: TextStyle(fontSize: 11),
                    ),
                  ),
              ],
            ),
          ),
        if (chart) _chart(),
        if (_referenceId case final String id)
          Expanded(
            child: Column(
              children: [
                _referenceNotice(),
                Expanded(
                  child: widget.referenceBuilder!(id, this, _referenceKey),
                ),
              ],
            ),
          )
        else
          Expanded(child: _grid(worksheetFilter, filterArea)),
      ],
    );
  }

  Widget _referenceNotice() => TextFieldTapRegion(
    child: ColoredBox(
      color: const Color(0xffe9f1fd),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
        child: Row(
          children: [
            const Icon(
              Icons.arrow_back_outlined,
              size: 16,
              color: Color(0xff245397),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                "Editing ${pointSheetPrefix(widget.sheet['name'])}$selected · Click or drag to insert a reference · F4 to lock",
                key: const Key('reference-notice'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: Color(0xff1b4078)),
              ),
            ),
            TextButton(
              key: const Key('reference-return'),
              onPressed: () => browseReference(widget.sheet['id']),
              child: const Text('Return to cell'),
            ),
            commandButton(
              key: const Key('reference-cancel'),
              tooltip: 'Cancel formula (Esc)',
              onPressed: () => cancelEditing(formula: true),
              icon: const Icon(Icons.close, size: 17),
            ),
            commandButton(
              key: const Key('reference-accept'),
              tooltip: 'Enter formula',
              onPressed: () => finishEditing(1, 0, formula: true),
              icon: const Icon(Icons.check, size: 17),
            ),
          ],
        ),
      ),
    ),
  );

  int? _dragPointer;
  RenderSparseSheetViewport? _dragViewport;

  void _startPointDrag(PointerDownEvent event, BuildContext context) {
    _dragPointer = event.pointer;
    _dragViewport = _viewport(context);
  }

  RenderSparseSheetViewport? _viewport(BuildContext context) {
    final render = context.findRenderObject();
    return render is RenderSparseSheetViewport
        ? render
        : context.findAncestorRenderObjectOfType<RenderSparseSheetViewport>();
  }

  void _movePointDrag(PointerMoveEvent event) {
    if (_dragPointer != event.pointer) return;
    final at = _dragViewport?.cellAt(event.position);
    final p = _visiblePoint;
    if (at == null || p == null || at == (p.row, p.column)) return;
    (widget.referenceOwner ?? this).pointAt(at.$1, at.$2, extend: true);
  }

  void _stopPointDrag(PointerEvent event) {
    if (_dragPointer != event.pointer) return;
    _dragPointer = null;
    _dragViewport = null;
  }

  Border? _cellFrame(int r, int c, Map style, BorderSide gridline) {
    final lines = style['border'];
    if (lines is! Map) return null;
    Map? edges(int r, int c) {
      final other = cellStyle(widget.sheet, cellAddress(r, c))['border'];
      return other is Map ? other : null;
    }

    return cellBorder(
      style,
      gridline,
      above: lines['top'] != null && r > 0 && !visibleRows.isHidden(r - 1)
          ? edges(r - 1, c)
          : null,
      before: lines['left'] != null && c > 0 && !visibleColumns.isHidden(c - 1)
          ? edges(r, c - 1)
          : null,
    );
  }

  String _selectionLabel() {
    final name = widget.sheet['name'];
    if (widget.referenceOwner != null) {
      return '$name worksheet, choose a formula reference';
    }
    final active = selected;
    final shown = formatted(active).trim();
    final value = shown.isEmpty
        ? 'blank'
        : shown.characters.take(120).toString();
    if (!hasRangeSelection) return '$name worksheet, selection $active, $value';
    final area = selectionArea;
    final height = area.bottom - area.top + 1;
    final width = area.right - area.left + 1;
    return '$name worksheet, selection $selectedRange, $height ${height == 1 ? 'row' : 'rows'} by $width ${width == 1 ? 'column' : 'columns'}, active $active, $value';
  }

  Widget _grid(Map? worksheetFilter, TableArea? filterArea) {
    const line = Color(0xffdfe3e8);
    final owner = widget.referenceOwner;
    final source = owner ?? this;
    final browsing = owner != null;
    return TextFieldTapRegion(
      child: ListenableBuilder(
        listenable: gridFocus,
        builder: (context, grid) => Semantics(
          key: const Key('sheet-grid-focus'),
          container: true,
          liveRegion:
              !browsing &&
              gridFocus.hasPrimaryFocus &&
              (defaultTargetPlatform != TargetPlatform.macOS ||
                  !MediaQuery.supportsAnnounceOf(context)),
          label: _selectionLabel(),
          child: grid,
        ),
        child: Focus(
          focusNode: gridFocus,
          canRequestFocus: !browsing,
          onKeyEvent: browsing ? null : (_, e) => key(e),
          child: frozenGrid(
            () => SparseSheetGrid(
              foreground: _paintOverflow,
              key: const Key('sheet-grid'),
              verticalDetails: ScrollableDetails.vertical(controller: vertical),
              horizontalDetails: ScrollableDetails.horizontal(
                controller: horizontal,
              ),
              rows: SheetGridAxis(rowLayout, 32, pinnedRows),
              columns: SheetGridAxis(columnLayout, 43, pinnedColumns),
              cellBuilder: (context, vicinity) {
                final r = vicinity.yIndex == 0
                        ? -1
                        : visibleRows.toPhysical(vicinity.yIndex - 1),
                    c = vicinity.xIndex == 0
                        ? -1
                        : visibleColumns.toPhysical(vicinity.xIndex - 1);
                final header = r < 0 || c < 0;
                if (header) {
                  return IgnorePointer(
                    ignoring: browsing,
                    child: DecoratedBox(
                      position: DecorationPosition.foreground,
                      decoration: const BoxDecoration(
                        border: Border(
                          right: BorderSide(color: line),
                          bottom: BorderSide(color: line),
                        ),
                      ),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          GestureDetector(
                            key: Key(
                              r < 0 ? 'column-header-$c' : 'row-header-$r',
                            ),
                            onTap: () => selectWhole(
                              rows: c < 0,
                              columns: r < 0,
                              atRow: r < 0 ? _firstUnfrozenRow : r,
                              atColumn: c < 0 ? _firstUnfrozenColumn : c,
                              extend: HardwareKeyboard.instance.isShiftPressed,
                            ),
                            onSecondaryTapDown:
                                widget.onStructure == null || (r < 0 && c < 0)
                                ? null
                                : (details) =>
                                      headerMenu(r, c, details.globalPosition),
                            child: ColoredBox(
                              color: const Color(0xfff1f3f4),
                              child: Center(
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    r < 0
                                        ? (c < 0 ? '' : columnLabel(c))
                                        : '${r + 1}',
                                    maxLines: 1,
                                    softWrap: false,
                                    style: const TextStyle(
                                      fontSize: 10,
                                      color: Color(0xff9a9586),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          if (widget.onGeometry != null && !(r < 0 && c < 0))
                            Positioned(
                              right: 0,
                              bottom: 0,
                              top: r < 0 ? 0 : null,
                              left: c < 0 ? 0 : null,
                              width: r < 0 ? 6 : null,
                              height: c < 0 ? 6 : null,
                              child: MouseRegion(
                                cursor: r < 0
                                    ? SystemMouseCursors.resizeColumn
                                    : SystemMouseCursors.resizeRow,
                                child: GestureDetector(
                                  dragStartBehavior: DragStartBehavior.down,
                                  key: Key(
                                    r < 0
                                        ? 'column-resize-$c'
                                        : 'row-resize-$r',
                                  ),
                                  behavior: HitTestBehavior.opaque,
                                  onDoubleTap: () {
                                    final area = TableArea.parse(selectedRange);
                                    final rows = c < 0;
                                    final within = rows
                                        ? r >= area.top && r <= area.bottom
                                        : c >= area.left && c <= area.right;
                                    autoFitDimensions(
                                      rows,
                                      at: within ? null : (rows ? r : c) + 1,
                                      count: within ? null : 1,
                                    );
                                  },
                                  onHorizontalDragStart: r < 0
                                      ? (_) => beginResize(false, c)
                                      : null,
                                  onHorizontalDragUpdate: r < 0
                                      ? (d) => updateResize(d.delta.dx)
                                      : null,
                                  onHorizontalDragEnd: r < 0
                                      ? (_) => endResize()
                                      : null,
                                  onVerticalDragStart: c < 0
                                      ? (_) => beginResize(true, r)
                                      : null,
                                  onVerticalDragUpdate: c < 0
                                      ? (d) => updateResize(d.delta.dy)
                                      : null,
                                  onVerticalDragEnd: c < 0
                                      ? (_) => endResize()
                                      : null,
                                  onHorizontalDragCancel: r < 0
                                      ? () => setState(() {
                                          dragIndex = null;
                                          dragExtent = null;
                                        })
                                      : null,
                                  onVerticalDragCancel: c < 0
                                      ? () => setState(() {
                                          dragIndex = null;
                                          dragExtent = null;
                                        })
                                      : null,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  );
                }
                final a = cellAddress(r, c),
                    active = !browsing && r == row && c == col;
                final value = widget.calculated[a] ?? raw(a);
                final style = numberDisplayStyle(
                  cellStyle(widget.sheet, a),
                  displayAt(a),
                );
                final table = tableAt(r, c);
                final filterHeader =
                    filterArea != null &&
                    r == filterArea.top &&
                    c >= filterArea.left &&
                    c <= filterArea.right;
                final area = table == null
                    ? null
                    : TableArea.parse(table['range']);
                final tableHeader =
                    table != null && table['headerRows'] != 0 && r == area!.top;
                final tableTotal =
                    table != null &&
                    table['totalsRows'] == 1 &&
                    r == area!.bottom;
                final banded =
                    table != null &&
                    table['rowStripes'] != false &&
                    (r - area!.top) % 2 == 1;
                final fill = tableHeader
                    ? tableColor(table)
                    : tableTotal
                    ? const Color(0xffe7edf3)
                    : banded
                    ? tableColor(table).withValues(alpha: 0.07)
                    : const Color(0xffffffff);
                final painting = _directPainter;
                final inRange =
                    !browsing &&
                    ((hasRangeSelection && selectionArea.contains(r, c)) ||
                        (painting && (_paintPreview?.contains(r, c) ?? false)));
                final outline = _pointOutline(r, c);
                final drawing = _borderTool != null && !browsing;
                final frame = _cellFrame(
                  r,
                  c,
                  style,
                  const BorderSide(color: line),
                );
                final preview = drawing
                    ? _stroke?.preview(r, c, borderLine, borderColor)
                    : painting
                    ? _rangeOutline(
                        _paintPreview,
                        r,
                        c,
                        const Color(0xff107c41),
                      )
                    : null;
                return Semantics(
                  key: ValueKey('cell-semantics-$a'),
                  container: true,
                  label: '$a cell',
                  selected: active || inRange || outline != null,
                  // Accessibility activation is an explicit single-cell
                  // action, independent of stale native modifier keys.
                  onTap: browsing || source._canPoint
                      ? () => source.pointAt(r, c)
                      : active && editing
                      ? null
                      : painting
                      ? () => _paintFormats(_paintArea(TableArea(r, c, r, c)))
                      : () => select(r, c, shiftPressed: extendSelectionMode),
                  customSemanticsActions: drawing
                      ? {
                          CustomSemanticsAction(
                            label: _borderTool!.label,
                          ): () =>
                              _applyStroke(_borderTool!.selectionPreset, a),
                        }
                      : browsing || source._canPoint
                      ? {
                          const CustomSemanticsAction(
                            label: 'Extend reference to this cell',
                          ): () =>
                              source.pointAt(r, c, extend: true),
                        }
                      : active && editing
                      ? null
                      : {
                          const CustomSemanticsAction(
                            label: 'Extend selection to this cell',
                          ): () =>
                              select(r, c, shiftPressed: true),
                          const CustomSemanticsAction(
                            label: 'Edit cell',
                          ): () async {
                            if (await select(r, c, extend: false)) edit();
                          },
                        },
                  child: Listener(
                    key: Key('cell-$a'),
                    behavior: HitTestBehavior.opaque,
                    // Selection must precede the next keystroke, without
                    // waiting for the double-click recognizer's timeout.
                    onPointerMove: drawing
                        ? _moveStroke
                        : painting
                        ? _movePaintDrag
                        : _movePointDrag,
                    onPointerUp: drawing
                        ? _endStroke
                        : painting
                        ? _endPaintDrag
                        : _stopPointDrag,
                    onPointerCancel: drawing
                        ? _endStroke
                        : painting
                        ? _endPaintDrag
                        : _stopPointDrag,
                    onPointerDown: (event) {
                      if (drawing) {
                        _beginStroke(event, context, r, c);
                        return;
                      }
                      if (event.buttons == kPrimaryMouseButton &&
                          !(active && editing) &&
                          source._canPoint &&
                          source.pointAt(
                            r,
                            c,
                            extend: HardwareKeyboard.instance.isShiftPressed,
                          )) {
                        _startPointDrag(event, context);
                        return;
                      }
                      if (browsing) return;
                      if (painting) {
                        if (event.buttons == kPrimaryMouseButton) {
                          _startPaintDrag(event, context, r, c);
                        } else {
                          stopFormatPainter();
                        }
                        return;
                      }
                      final filterButton =
                          columnExtent(c) >= 42 &&
                          ((tableHeader && widget.onTable != null) ||
                              (filterHeader && widget.onAutoFilter != null));
                      if (filterButton &&
                          event.localPosition.dx >= columnExtent(c) - 33) {
                        // Selecting a table can insert its toolbar and move
                        // the filter button before the pointer is released.
                        return;
                      }
                      // The fill handle keeps the selection it extends.
                      if (widget.onFill != null &&
                          !editing &&
                          r == selectionArea.bottom &&
                          c == selectionArea.right &&
                          event.localPosition.dx >= columnExtent(c) - 8 &&
                          event.localPosition.dy >= rowExtent(r) - 8) {
                        return;
                      }
                      if (event.buttons == kPrimaryMouseButton &&
                          !(active && editing)) {
                        select(r, c);
                      }
                    },
                    child: GestureDetector(
                      excludeFromSemantics: true,
                      onSecondaryTapDown:
                          drawing ||
                              painting ||
                              widget.onReview == null ||
                              active && editing
                          ? null
                          : (details) => cellMenu(r, c, details.globalPosition),
                      onDoubleTap: drawing || painting
                          ? null
                          : () async {
                              if (browsing ||
                                  source._canPoint ||
                                  active && editing) {
                                return;
                              }
                              await select(r, c);
                              edit();
                            },
                      child: IgnorePointer(
                        ignoring: browsing || drawing || painting,
                        child: _fillHandleFrame(
                          r,
                          c,
                          Container(
                            key: Key('sheet-frame-$a'),
                            foregroundDecoration:
                                preview ??
                                outline ??
                                (browsing
                                    ? null
                                    : _cutOutline(r, c) ??
                                          spillOutline(r, c)) ??
                                (active && frame != null
                                    ? const ActiveBorderOutline()
                                    : null),
                            decoration: cellFill(
                              style['fill'],
                              fallback: fill,
                              selected: active || inRange,
                              border: active && frame == null
                                  ? Border.all(
                                      color: const Color(0xff107c41),
                                      width: 1.6,
                                    )
                                  : frame ??
                                        const Border(
                                          right: BorderSide(color: line),
                                          bottom: BorderSide(color: line),
                                        ),
                            ),
                            alignment: Alignment.centerLeft,
                            child: SheetReviewMarker(
                              key: Key('review-marker-$a'),
                              review: cellReview(widget.sheet, a),
                              child: SheetDataBar(
                                key: Key('data-bar-$a'),
                                bar: active && editing
                                    ? null
                                    : style['_dataBar'] as Map?,
                                child: Padding(
                                  padding: EdgeInsets.symmetric(
                                    horizontal: columnExtent(c) < 42 ? 0 : 9,
                                    vertical: 2,
                                  ),
                                  child: active && editing
                                      ? SheetEditingKeys(
                                          intercept: (event) {
                                            final pointed = _pointKey(event);
                                            return pointed !=
                                                    KeyEventResult.ignored
                                                ? pointed
                                                : _capturePendingEntry(event);
                                          },
                                          controller: cellController,
                                          focus: cellFocus,
                                          onCommit: (r, c) =>
                                              finishEditing(r, c),
                                          onCancel: cancelEditing,
                                          child: draftTextField(
                                            key: const Key('cell-editor'),
                                            controller: cellController,
                                            focusNode: cellFocus,
                                            maxLines: null,
                                            keyboardType:
                                                TextInputType.multiline,
                                            textInputAction:
                                                TextInputAction.done,
                                            maxLength: 10000,
                                            style: sheetTextStyle(style),
                                            decoration: const InputDecoration(
                                              isDense: true,
                                              border: InputBorder.none,
                                              counterText: '',
                                              contentPadding: EdgeInsets.zero,
                                            ),
                                            onSubmitted: (_) =>
                                                finishEditing(1, 0),
                                          ),
                                        )
                                      : Row(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: [
                                            Expanded(
                                              child: Tooltip(
                                                message:
                                                    [
                                                          if (cellReview(
                                                                widget.sheet,
                                                                a,
                                                              ) !=
                                                              null)
                                                            reviewTooltip(
                                                              cellReview(
                                                                widget.sheet,
                                                                a,
                                                              ),
                                                            ),
                                                          widget.formattedCells[a]?['warning']
                                                                  as String? ??
                                                              formatted(a),
                                                        ]
                                                        .where(
                                                          (text) =>
                                                              text.isNotEmpty,
                                                        )
                                                        .join('\n\n'),
                                                child: SheetIconValue(
                                                  address: a,
                                                  style: style,
                                                  child: SheetFontText(
                                                    formatted(a),
                                                    key: Key('sheet-font-$a'),
                                                    font: style,
                                                    layout: CellTextLayout(
                                                      style,
                                                      value: value,
                                                      normalFont:
                                                          normalSheetFont(
                                                            widget.sheet,
                                                          ),
                                                    ),
                                                    bold:
                                                        (style['bold']
                                                            as bool?) ??
                                                        (tableHeader ||
                                                            tableTotal),
                                                    color:
                                                        color(style['color']) ??
                                                        (tableHeader
                                                            ? Colors.white
                                                            : const Color(
                                                                0xff242424,
                                                              )),
                                                  ),
                                                ),
                                              ),
                                            ),
                                            if (active &&
                                                hasValidationDropdown &&
                                                columnExtent(c) >= 42)
                                              SizedBox(
                                                width: 24,
                                                child: commandButton(
                                                  key: const Key(
                                                    'validation-dropdown',
                                                  ),
                                                  tooltip:
                                                      'Choose a valid value (Alt+↓)',
                                                  padding: EdgeInsets.zero,
                                                  icon: const Icon(
                                                    Icons.arrow_drop_down,
                                                    size: 18,
                                                  ),
                                                  onPressed:
                                                      chooseValidationValue,
                                                ),
                                              ),
                                            if (filterHeader &&
                                                widget.onAutoFilter != null &&
                                                columnExtent(c) >= 42)
                                              SizedBox(
                                                width: 24,
                                                height: 28,
                                                child: commandButton(
                                                  key: Key(
                                                    'range-filter-${c - filterArea.left}',
                                                  ),
                                                  tooltip:
                                                      'Filter ${worksheetFilter!['columns'][c - filterArea.left]['name']}',
                                                  padding: EdgeInsets.zero,
                                                  icon: Icon(
                                                    (worksheetFilter['filters']
                                                                as Map)
                                                            .containsKey(
                                                              '${c - filterArea.left}',
                                                            )
                                                        ? Icons.filter_alt
                                                        : Icons.arrow_drop_down,
                                                    size: 17,
                                                    color: const Color(
                                                      0xff217346,
                                                    ),
                                                  ),
                                                  onPressed: () => filterTable(
                                                    worksheetFilter,
                                                    c - filterArea.left,
                                                  ),
                                                ),
                                              ),
                                            if (tableHeader &&
                                                widget.onTable != null &&
                                                columnExtent(c) >= 42)
                                              SizedBox(
                                                width: 24,
                                                height: 28,
                                                child: commandButton(
                                                  key: Key(
                                                    'table-filter-${table['id']}-${c - area.left}',
                                                  ),
                                                  tooltip:
                                                      'Filter ${table['columns'][c - area.left]['name']}',
                                                  padding: EdgeInsets.zero,
                                                  icon: Icon(
                                                    (table['filters'] as Map? ??
                                                                {})
                                                            .containsKey(
                                                              '${c - area.left}',
                                                            )
                                                        ? Icons.filter_alt
                                                        : Icons.arrow_drop_down,
                                                    size: 17,
                                                    color: active || inRange
                                                        ? tableColor(table)
                                                        : Colors.white,
                                                  ),
                                                  onPressed: () => filterTable(
                                                    table,
                                                    c - area.left,
                                                  ),
                                                ),
                                              ),
                                          ],
                                        ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _chart() {
    final items = <Map<String, dynamic>>[];
    for (var r = 0; r < 10000 && items.length < 10; r++) {
      final label = formatted('A${r + 1}'),
          value = widget.calculated['B${r + 1}'];
      if (label.isNotEmpty && value is num) {
        items.add({
          'label': label,
          'value': value,
          'display': formatted('B${r + 1}'),
        });
      }
    }
    final max = items.fold<double>(
      1,
      (a, b) => a > (b['value'] as num).abs()
          ? a
          : (b['value'] as num).abs().toDouble(),
    );
    return Container(
      height: 200,
      padding: const EdgeInsets.all(20),
      child: items.isEmpty
          ? const Center(
              child: Text('Add labels in A and numbers in B to see a chart.'),
            )
          : ListView(
              children: [
                const Text(
                  'COLUMN B OVERVIEW',
                  style: TextStyle(fontSize: 10, letterSpacing: 1.4),
                ),
                const SizedBox(height: 10),
                ...items.map(
                  (p) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 110,
                          child: Text(
                            p['label'],
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11),
                          ),
                        ),
                        Expanded(
                          child: FractionallySizedBox(
                            alignment: Alignment.centerLeft,
                            widthFactor: (p['value'] as num).abs() / max,
                            child: Container(
                              height: 12,
                              color: const Color(0xffa5b18f),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        SizedBox(
                          width: 70,
                          child: Text(
                            p['display'],
                            textAlign: TextAlign.right,
                            style: const TextStyle(fontSize: 11),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  Future<void>? _flushTask;
  Future<void> _flushGrid() =>
      _flushTask ??= _flushEntries().whenComplete(() => _flushTask = null);

  /// A paint is accepted at pointer-up. Save, Undo and leaving the file
  /// must see that edit even when the platform key arrives in the same frame.
  Future<void> flush() async {
    do {
      if (_paintDone case final pending?) await pending.future;
      if (!mounted) return;
      await _flushGrid();
    } while (_paintDone != null);
  }

  Future<void> _flushEntries() async {
    while (mounted) {
      if (!await _waitForEntrySequence() ||
          !await commit(keepEditing: true) ||
          !await commitFormula()) {
        throw StateError(
          _entryDetached
              ? 'The worksheet changed. Copy or discard the waiting typing before continuing.'
              : 'The cell edit could not be saved. Correct it or press Escape before continuing.',
        );
      }
      // A close request can arrive between a hardware key and its platform
      // text update. Allow another visible frame before detaching the client.
      // When hidden use the most recent accepted entry from the engine.
      await waitForCloseFrame();
      if (!mounted) return;
      if (_finishingEdit ||
          _entryDrain != null ||
          _entryKeys.isNotEmpty ||
          formulaDirty ||
          (editing && cellController.text != _committedText(selected))) {
        continue;
      }
      if (editing) setState(() => editing = false);
      return;
    }
  }

  @override
  void dispose() {
    _forgetPainter();
    editModeNotifier.dispose();
    _clearOverflowPainters();
    _announceSelection?.cancel();
    gridFocus.removeListener(_gridFocusChanged);
    if (widget.referenceOwner == null) _syncDesktopGridFocus(false);
    cellFocus.removeListener(_blurCell);
    formulaFocus.removeListener(_blurFormula);
    cellController.dispose();
    formulaController.dispose();
    cellFocus.dispose();
    formulaFocus.dispose();
    gridFocus.dispose();
    vertical.dispose();
    horizontal.dispose();
    super.dispose();
  }
}

/// A pan that wins the gesture arena on pointer down, so dragging the fill
/// handle never scrolls the grid.
class _HandlePan extends PanGestureRecognizer {
  _HandlePan() : super(debugOwner: null);

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }
}
