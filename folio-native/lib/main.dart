import 'src/command_buttons.dart';
import 'src/close_frame.dart';
import 'src/compatibility_report.dart';
import 'src/csv_export.dart';
import 'src/document_pdf.dart' show exportDocumentPdf;
import 'src/document_pictures.dart' show pictureBytes;
import 'src/name_manager.dart';
import 'src/document_word_count.dart';
import 'src/document_page_index.dart';
import 'src/document_status.dart';
import 'src/document_page_preview.dart';
import 'src/formula_inspector.dart';
import 'src/formula_problems.dart';
import 'src/iteration.dart';
import 'src/goal_seek_dialog.dart';
import 'src/scenario_manager.dart';
import 'src/watch_window.dart';
import 'src/document_columns.dart';
import 'src/working_files.dart';
import 'src/recent_files.dart';
import 'src/file_browser.dart';
import 'src/templates.dart';
import 'src/template_gallery.dart';
import 'src/workspace_file_commands.dart';
import 'src/workspace_focus.dart';
import 'src/document_text_style.dart';
import 'src/document_paragraph_format.dart';
import 'src/document_page_setup.dart';
import 'src/document_sections.dart';
import 'src/document_headers.dart';
import 'src/draft_text_field.dart';
import 'src/history_commands.dart';
import 'dart:async';
import 'src/document_tabs.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppExitResponse, AppExitType;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_quill/flutter_quill.dart' as q;
import 'package:file_selector/file_selector.dart';
import 'package:path_provider/path_provider.dart';
import 'src/calendar_refresh.dart';
import 'src/core.dart';
import 'src/agent.dart';
import 'src/document_codec.dart';
import 'src/document_clipboard.dart';
import 'src/document_bookmarks.dart';
import 'src/document_comments.dart';
import 'src/document_revisions.dart';
import 'src/document_review_view.dart';
import 'src/document_tracking.dart';
import 'src/document_bookmarks_dialog.dart';
import 'src/document_edit_tracking.dart';
import 'src/document_selection.dart';
import 'src/document_history_input.dart';
import 'src/document_history_change.dart';
import 'package:dart_quill_delta/dart_quill_delta.dart';
import 'src/document_view.dart';
import 'src/sheet_view.dart';
import 'src/sheet_formula_point.dart';
import 'src/sheet_go_to.dart' show parseTarget;
import 'src/sheet_zoom.dart';
import 'src/sheet_transfer.dart';
import 'src/sheet_status.dart';
import 'src/table_controls.dart' show VisibleRows, VisibleColumns;
import 'src/sheet_reviews.dart';
import 'src/document_anchor.dart';
import 'src/assistant_ui.dart';
import 'src/assistant_review.dart';
import 'src/workbook_block.dart';
import 'src/proofreading.dart';
import 'src/writing_panel.dart';
import 'src/search.dart';
import 'src/search_panel.dart';
import 'src/workspace_tabs.dart';
export 'src/workspace_tabs.dart' show lifecycleChannel;

const ink = Color(0xff242424),
    muted = Color(0xff616161),
    line = Color(0xffdfe3e8),
    paper = Color(0xffffffff),
    accent = Color(0xff185abd);
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  var engineReady = false;
  try {
    await CoreBridge.initialize();
    engineReady = true;
    final dir =
        Platform.environment['FOLIO_TEST_DATA'] ??
        '${(await getApplicationSupportDirectory()).path}/FolioNative';
    final model = await openWorkspaceTab(dir, 'main');
    runApp(
      FolioApp(
        model: model,
        agentDirectory: '$dir/agent',
        documentClipboard: Platform.isMacOS ? DocumentClipboard() : null,
      ),
    );
  } catch (error) {
    runApp(StartupFailure(engineReady: engineReady, error: error));
  }
}

/// The normal tab host owns native Quit. If startup fails before it exists,
/// the error screen must answer the same request or macOS cannot close it.
class StartupFailure extends StatefulWidget {
  final bool engineReady;
  final Object error;
  const StartupFailure({
    super.key,
    required this.engineReady,
    required this.error,
  });

  @override
  State<StartupFailure> createState() => _StartupFailureState();
}

class _StartupFailureState extends State<StartupFailure> {
  @override
  void initState() {
    super.initState();
    lifecycleChannel.setMethodCallHandler((call) async {
      if (call.method == 'prepareClose') return true;
      throw MissingPluginException();
    });
  }

  @override
  void dispose() {
    lifecycleChannel.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData(colorSchemeSeed: accent),
    home: Scaffold(
      backgroundColor: const Color(0xfff5f7fa),
      body: SafeArea(
        minimum: const EdgeInsets.all(24),
        child: Center(
          child: SingleChildScrollView(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Card(
                color: Colors.white,
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.description_outlined,
                        size: 32,
                        color: accent,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        widget.engineReady
                            ? 'Folio couldn’t open the workspace'
                            : 'Folio couldn’t start its editing engine',
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 21,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        widget.engineReady
                            ? 'Check that the workspace folder is available, has free space and allows Folio to save files. Then reopen Folio.'
                            : 'Check that you have the complete Folio app, then reopen it.',
                      ),
                      ExpansionTile(
                        tilePadding: EdgeInsets.zero,
                        title: const Text('Details'),
                        expandedAlignment: Alignment.centerLeft,
                        children: [SelectableText(widget.error.toString())],
                      ),
                      const SizedBox(height: 16),
                      Align(
                        alignment: Alignment.centerRight,
                        child: FilledButton(
                          onPressed: () => ServicesBinding.instance
                              .exitApplication(AppExitType.cancelable),
                          child: const Text('Quit Folio'),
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
  );
}

class FolioApp extends StatefulWidget {
  final WorkspaceModel model;
  final String agentDirectory;
  final DocumentClipboard? documentClipboard;

  /// Inject the desktop host for tests of native channel contracts. The
  /// packaged app always selects the running OS at startup.
  final DesktopHost? desktopHost;
  const FolioApp({
    this.desktopHost,
    this.documentClipboard,
    super.key,
    required this.model,
    required this.agentDirectory,
  });
  @override
  State<FolioApp> createState() => _FolioAppState();
}

class _FolioAppState extends State<FolioApp> {
  // The tab in front decides app-wide document settings.
  late final activeModel = ValueNotifier<WorkspaceModel>(widget.model);
  late final directory = File(widget.model.recoveryPath).parent.path;
  late final recent = RecentFiles('$directory/recent-files.json');
  late final proofing = ProofreadingSettings('$directory/proofreading.json');
  late final fileAccess = WorkingFileAccess(host: widget.desktopHost);
  late final templates = TemplateLibrary('$directory/Templates', fileAccess);

  @override
  void dispose() {
    activeModel.dispose();
    proofing.dispose();
    super.dispose();
  }

  WorkspaceScreenState? _screen(WorkspaceTab tab) =>
      tab.key.currentState as WorkspaceScreenState?;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Folio Native',
    builder: (context, child) => ValueListenableBuilder(
      valueListenable: activeModel,
      builder: (context, model, _) => AnimatedBuilder(
        animation: model,
        builder: (context, _) => DocumentTabSettings(
          intervalTwips: documentTabInterval(model.workspace['document']),
          child: q.QuillParagraphLayout(
            builder: layoutDocumentTabs,
            paddingBuilder: paragraphPadding,
            styleBuilder: paragraphTextStyle,
            inlineStyleBuilder: paragraphInlineStyle,
            alignmentBuilder: paragraphAlignment,
            strutBuilder: paragraphStrut,
            blockSpacingBuilder: paragraphBlockSpacing,
            child: WorkspaceFocusRing(child: child!),
          ),
        ),
      ),
    ),
    debugShowCheckedModeBanner: false,
    localizationsDelegates: const [
      GlobalMaterialLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      q.FlutterQuillLocalizations.delegate,
    ],
    theme: ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      scaffoldBackgroundColor: const Color(0xfff8f7f3),
      colorScheme: ColorScheme.fromSeed(seedColor: accent, surface: paper),
      fontFamily: '.AppleSystemUIFont',
      dividerColor: line,
      textTheme: const TextTheme(
        bodyMedium: TextStyle(color: ink, fontSize: 13),
        bodySmall: TextStyle(color: muted, fontSize: 11),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: const Color(0xff7f7968),
          minimumSize: const Size(30, 30),
          padding: const EdgeInsets.all(6),
        ),
      ),
      tooltipTheme: const TooltipThemeData(
        waitDuration: Duration(milliseconds: 600),
      ),
    ),
    home: WorkspaceTabs(
      fileAccess: fileAccess,
      first: widget.model,
      dataDirectory: directory,
      activeModel: activeModel,
      prepareClose: (tab, removing) async =>
          _screen(tab)?.stageClose(removing: removing),
      open: (tab) async =>
          await _screen(tab)?.fileCommand(WorkspaceFileCommand.open),
      onFocusEditor: (tab) => _screen(tab)?._focusEditor(),
      buildTab: (context, tab, active, host) => WorkspaceScreen(
        documentClipboard: widget.documentClipboard,
        key: tab.key,
        model: tab.model,
        tab: tab,
        sharedRecent: recent,
        sharedProofing: proofing,
        sharedTemplates: templates,
        onViewChanged: (book, sheet) => host.viewChanged(tab, book, sheet),
        agentDirectory: widget.agentDirectory,
        dataDirectory: directory,
        active: active,
        hostedLifecycle: true,
        onTabCommand: (command) async {
          switch (command) {
            case WorkspaceFileCommand.newTab:
              await host.newTab();
            case WorkspaceFileCommand.openInNewTab:
              await host.openInNewTab();
            case WorkspaceFileCommand.closeTab:
              await host.closeTab(tab);
            default:
          }
        },
      ),
    ),
  );
}

class WorkspaceScreen extends StatefulWidget {
  final WorkspaceModel model;
  final WorkspaceTab? tab;
  final RecentFiles? sharedRecent;
  final ProofreadingSettings? sharedProofing;
  final TemplateLibrary? sharedTemplates;
  final void Function(bool spreadsheet, String sheetId)? onViewChanged;
  final String agentDirectory;

  /// Where recent files, templates, recovery copies and proofreading
  /// settings are kept, shared by every tab. Defaults to the folder of the
  /// workspace's recovery file.
  final String? dataDirectory;

  /// Whether this is the tab in front, which owns the native menus.
  final bool active;

  /// Whether the tab host answers the window's close request for all tabs.
  final bool hostedLifecycle;

  /// Handles New Tab, Open in New Tab and Close Tab (D01.07).
  final Future<void> Function(WorkspaceFileCommand command)? onTabCommand;
  final DocumentClipboard? documentClipboard;
  const WorkspaceScreen({
    this.documentClipboard,
    super.key,
    required this.model,
    required this.agentDirectory,
    this.dataDirectory,
    this.tab,
    this.sharedRecent,
    this.sharedProofing,
    this.sharedTemplates,
    this.onViewChanged,
    this.active = true,
    this.hostedLifecycle = false,
    this.onTabCommand,
  });
  @override
  State<WorkspaceScreen> createState() => WorkspaceScreenState();
}

class WorkspaceScreenState extends State<WorkspaceScreen> {
  static WorkspaceScreenState? _menuOwner;
  WorkspaceModel get model => widget.model;
  late q.QuillController editor;
  late CodexAgent agent;
  late AssistantUi assistantUi;
  late ProofreadingController proofreading;
  bool writingPanel = false;
  bool searchPanel = false;
  bool watchPanel = false;
  final searchKey = GlobalKey<SearchPanelState>();
  final documentKey = GlobalKey<DocumentViewState>();
  final documentZoom = ValueNotifier<int>(100);
  final _documentStatus = GlobalKey<DocumentStatusState>();
  bool _draftView = false;
  DocumentAnchor? anchor;
  Map<String, dynamic>? attachedRange;
  String ribbon = 'Home';
  Color get officeColor =>
      spreadsheet ? const Color(0xff107c41) : const Color(0xff185abd);
  final prompt = TextEditingController(), chatScroll = ScrollController();
  final _workspaceFocus = FocusScopeNode(debugLabel: 'Folio workspace');
  final _promptFocus = FocusNode(debugLabel: 'Assistant prompt');
  final _ribbonFocus = <String, FocusNode>{
    for (final tab in [
      'Home',
      'Insert',
      'Layout',
      'Formulas',
      'Data',
      'Review',
    ])
      tab: FocusNode(debugLabel: 'Ribbon $tab'),
  };

  List<String> get _ribbonTabs => [
    'Home',
    'Insert',
    if (spreadsheet) ...['Formulas', 'Data'] else 'Layout',
    'Review',
  ];
  final sheetKey = GlobalKey<SheetViewState>();
  String? _referenceSheet;
  final proposals = <Map<String, dynamic>>[];
  final _reviews = Map<Map<String, dynamic>, ProposalReview>.identity();
  AssistantRequest? _request, _blocked;
  bool _sending = false, _applying = false, _wasAgentBusy = false;
  bool _reviewingAssistantForms = false;
  ({GrammarScope scope, String prompt})? _refreshedGrammar;

  void _clearReviews() {
    _reviews.clear();
    proposals.clear();
    _request = _blocked = null;
    _refreshedGrammar = null;
    _reviewingAssistantForms = false;
  }

  bool _spreadsheet = false, restoring = false;
  bool get spreadsheet => _spreadsheet;
  set spreadsheet(bool value) {
    if (_spreadsheet == value) return;
    _spreadsheet = value;
    if (!_ribbonTabs.contains(ribbon)) ribbon = 'Home';
    widget.onViewChanged?.call(value, sheetId);
  }

  bool _fileCommandBusy = false,
      _closePrepared = false,
      _leavingWorkspace = false;
  String? _fileMenuState;
  String? _historyMenuState;
  String? _historyMenuContext;
  bool _historyRouteCurrent = true;
  int _historyMenuGeneration = 0;
  late WorkingFiles workingFiles;
  late RecentFiles recentFiles;
  late RecoveryCatalog recoveryCopies;
  late TemplateLibrary templates;
  String? _templateError;
  String? _recentError;
  late Future<void> filesReady;
  late String _sheetId;
  String get sheetId => _sheetId;
  set sheetId(String id) {
    if (_sheetId == id) return;
    _sheetId = id;
    if (spreadsheet) widget.onViewChanged?.call(true, id);
  }

  String selectedCell = 'B4', _lastDocument = '';
  Set<SelectionAggregate> _statusAggregates = defaultAggregates;
  int _epoch = 0, _wordCount = 0;
  int _documentSession = 0, _modelRevision = 0;
  Future<void> _documentPending = Future.value();
  Object? _documentError;
  int _documentEditSerial = 0;
  bool _discardingDocumentEdits = false;
  bool _trackingBusy = false;
  bool _reviewingDocument = false;
  bool get recordingNeedsAuthor =>
      model.workspace['officeDocument']?['recordingRequested'] == true &&
      model.workspace['officeDocument']?['tracking'] == null;
  Map? get recording => model.workspace['officeDocument']?['tracking'] as Map?;
  Future<void> _historyPending = Future.value();
  DocumentHistoryInput? _historyInput, _rejectedInput;
  StreamSubscription<q.DocChange>? _inputSubscription;
  Delta? _inputChange;
  late DocumentEditCapture _documentEdits;
  AppLifecycleListener? _lifecycle;
  late CalendarRefresh _calendarRefresh;
  @override
  void initState() {
    super.initState();
    workingFiles =
        widget.tab?.files ??
        WorkingFiles(
          '${File(model.recoveryPath).parent.path}/working-files.json',
        );
    final shared = widget.dataDirectory ?? File(model.recoveryPath).parent.path;
    recentFiles =
        widget.sharedRecent ?? RecentFiles('$shared/recent-files.json');
    recoveryCopies = RecoveryCatalog('$shared/Snapshots');
    templates =
        widget.sharedTemplates ??
        TemplateLibrary('$shared/Templates', workingFiles.access);
    // Typing can start while local metadata loads. Preserve the startup
    // baseline now rather than treating those later edits as already saved.
    final initialWorkspace = model.workspace;
    final initialStates = model.snapshot['fileStates'] as Map?;
    final initiallyPristine =
        !model.recovered || model.snapshot['blankWorkspace'] == true;
    filesReady =
        (() async {
              // Migrate locations before blank-workspace initialization can replace
              // the old session's associations after Don't Save and restart.
              try {
                await recentFiles.load(migrateFrom: workingFiles.storePath);
              } catch (e) {
                _recentError = 'Recent files could not be loaded: $e';
              }
              try {
                await templates.load();
              } catch (e) {
                _templateError =
                    'Your template library could not be loaded: $e';
              }
              await workingFiles.load(
                initialWorkspace['id'] as String,
                workspace: initialWorkspace,
                fileStates: initialStates,
                pristine: initiallyPristine,
              );
            })()
            .catchError((Object e) {
              if (mounted) {
                notice(
                  'Saved file locations could not be restored. Use Save As. $e',
                );
              }
            })
            .whenComplete(() {
              if (mounted) {
                widget.tab?.filesChanged();
                setState(() {});
              }
            });
    _spreadsheet = widget.tab?.spreadsheet ?? false;
    final restoredSheet = widget.tab?.sheetId;
    _sheetId =
        restoredSheet != null &&
            model.sheets.any((s) => s['id'] == restoredSheet)
        ? restoredSheet
        : model.sheets.first['id'];
    final document = q.Document.fromDelta(
      documentToDelta(model.workspace['document']),
    );
    const initial = TextSelection.collapsed(offset: 0);
    final clipboard = widget.documentClipboard;
    editor = clipboard == null
        ? q.QuillController(
            document: document,
            selection: initial,
            readOnly: recordingNeedsAuthor,
          )
        : FolioDocumentController(
            document: document,
            selection: initial,
            readOnly: recordingNeedsAuthor,
            clipboard: clipboard,
            notice: notice,
            currentPackage: () =>
                model.workspace['officeDocument']?['packageId'] as String?,
            pictureReader: (src) => pictureBytes(model, src),
            pastePicture: (bytes, alt) async {
              final view = documentKey.currentState;
              if (view == null || !mounted || !widget.active || spreadsheet) {
                return false;
              }
              return view.pastePicture(bytes, alt: alt);
            },
            session: () => model.documentSession,
            active: () =>
                mounted &&
                widget.active &&
                !spreadsheet &&
                !_discardingDocumentEdits &&
                (ModalRoute.of(context)?.isCurrent ?? true),
            displayWorkbook: (attrs) {
              final id = attrs['sheetId'];
              final range = attrs['range'] as String;
              if (range == '#REF!' || !model.sheets.any((s) => s['id'] == id)) {
                return '[Missing source]';
              }
              final rows = rangeValues(
                model.snapshot['calculated']?[id] ?? {},
                range,
              );
              final labels = rangeValues({
                for (final e
                    in (model.snapshot['formatted']?[id] as Map? ?? {}).entries)
                  e.key: e.value['text'],
              }, range);
              return [
                for (int r = 0; r < rows.length; r++)
                  [
                    for (int c = 0; c < rows[r].length; c++)
                      labels[r][c] ?? displayCell(rows[r][c]),
                  ].join('\t'),
              ].join('\n');
            },
          );
    _attachDocumentCapture();
    _lastDocument = jsonEncode(
      deltaToDocument(editor.document.toDelta())['content'],
    );
    _wordCount = documentWordCount(model.workspace['document']);
    editor.addListener(_documentChanged);
    proofreading = ProofreadingController(
      editor,
      check: CoreBridge().call,
      sharedSettings: widget.sharedProofing,
      settingsPath: widget.sharedProofing == null
          ? '$shared/proofreading.json'
          : null,
    );
    proofreading.addListener(_proofreadingChanged);
    _epoch = model.documentEpoch;
    _documentSession = model.documentSession;
    _modelRevision = model.revision;
    model.addListener(_modelChanged);
    agent = CodexAgent(workingDirectory: widget.agentDirectory, onTool: _tool);
    agent.addListener(_agentChanged);
    assistantUi = AssistantUi(
      model: model,
      onAction: (action) => guard(() => _uiAction(action)),
      onOpen: openSource,
    );
    assistantUi.addListener(_agentChanged);
    if (widget.active) {
      _claimMenus();
      _restoreFileFocus(null);
    }
    FocusManager.instance.addListener(_syncHistoryMenu);
    focusedDraftHistory.addListener(_syncHistoryMenu);
    if (!widget.hostedLifecycle) {
      lifecycleChannel.setMethodCallHandler((call) async {
        if (call.method == 'prepareClose') return prepareClose();
        return null;
      });
    }
    _startCalendarRefresh();
  }

  /// The native File and Edit menus act on the tab in front.
  void _claimMenus() {
    _menuOwner = this;
    _fileMenuState = null;
    _historyMenuState = null;
    fileMenuChannel.setMethodCallHandler((call) async {
      if (call.method != 'command') return null;
      final command = WorkspaceFileCommand.values
          .where((value) => value.name == call.arguments)
          .firstOrNull;
      if (command != null) await guard(() => fileCommand(command));
      return null;
    });
    historyMenuChannel.setMethodCallHandler((call) async {
      if (call.method != 'command' || call.arguments is! Map) return null;
      _syncHistoryMenu();
      final args = call.arguments as Map;
      if (args['generation'] != _historyMenuGeneration ||
          !['undo', 'redo'].contains(args['command'])) {
        return null;
      }
      final state = _historyState();
      final redo = args['command'] == 'redo';
      if (state['available'] != true ||
          state[redo ? 'canRedo' : 'canUndo'] != true) {
        return null;
      }
      await guard(() => _invokeHistory(redo));
      _syncHistoryMenu();
      return null;
    });
  }

  @override
  void didUpdateWidget(WorkspaceScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) {
      _claimMenus();
      _restoreFileFocus(null);
    }
  }

  void _startCalendarRefresh() {
    _calendarRefresh = CalendarRefresh(
      onChange: () => model.refreshCalculations(),
      onError: (e) {
        if (mounted) notice('Date-based calculations could not refresh: $e');
      },
    )..start();
    _lifecycle = AppLifecycleListener(
      onResume: () => unawaited(
        _calendarRefresh.check().catchError((Object e) {
          if (mounted) notice(e.toString());
        }),
      ),
      onExitRequested: widget.hostedLifecycle
          ? null
          : () async {
              try {
                return await prepareClose()
                    ? AppExitResponse.exit
                    : AppExitResponse.cancel;
              } catch (error) {
                notice('Folio could not finish saving. $error');
                return AppExitResponse.cancel;
              }
            },
    );
  }

  Future<void> recalculate() async {
    await flush();
    await model.refreshCalculations(force: true);
  }

  void _attachDocumentCapture() {
    _documentEdits = DocumentEditCapture.attach(editor.document);
    _inputSubscription?.cancel();
    _inputChange = null;
    _inputSubscription = editor.document.synchronousChanges.listen((event) {
      if ((_historyInput != null || _rejectedInput != null) && !restoring) {
        _inputChange = (_inputChange ?? Delta()).compose(event.change);
      }
    });
  }

  void _documentChanged() {
    // Quill also notifies on every caret and selection change. The document
    // stream records content edits synchronously before that notification.
    if (restoring || (!_documentEdits.hasChanges && _inputChange == null)) {
      return;
    }
    final doc = deltaToDocument(
      editor.document.toDelta(),
      attributes: model.workspace['document']['attrs'] as Map?,
    );
    final encoded = jsonEncode(doc['content']);
    final edits = _documentEdits.hasChanges
        ? _documentEdits.take({
            'type': 'doc',
            'content': jsonDecode(_lastDocument),
          }, doc)
        : null;
    final inputChange = _inputChange;
    _inputChange = null;
    if (encoded == _lastDocument) return;
    _lastDocument = encoded;
    _wordCount = documentWordCount(doc);
    final historyInput = _historyInput ?? _rejectedInput;
    if (historyInput != null) {
      historyInput.commands.add(
        QueuedDocumentEdit(
          inputChange ?? historyInput.visible.diff(editor.document.toDelta()),
          edits,
        ),
      );
      if (_historyInput == null) {
        // Retry the exact rejected operations before submitting the next edit.
        // A snapshot-only retry would lose their bookmark journals.
        _rejectedInput = null;
        _documentPending = Future.value();
        _historyInput = historyInput;
        _historyPending = _drainHistoryInput(historyInput);
      }
      return;
    }
    final serial = ++_documentEditSerial;
    _documentPending = model
        .mutate({
          'op': 'document',
          'inheritStyleCatalog': true,
          'document': doc,
          'textEdits': ?edits,
        })
        .then((_) {
          if (mounted &&
              serial == _documentEditSerial &&
              _documentError != null) {
            setState(() => _documentError = null);
          }
        });
    // Surface the error, while retaining it so saving/closing cannot silently
    // succeed with an older document if the native engine rejects an edit.
    unawaited(
      _documentPending.catchError((Object e) {
        if (!mounted || serial != _documentEditSerial) return;
        setState(() => _documentError = e);
        model.recordDocumentSaveFailure(e);
      }),
    );
  }

  void _modelChanged() {
    if (!mounted) return;
    if (_documentSession != model.documentSession) {
      _reviewingDocument = false;
      _draftView = false;
    }
    editor.readOnly =
        recordingNeedsAuthor || _discardingDocumentEdits || _reviewingDocument;
    final previousRevision = _modelRevision;
    _modelRevision = model.revision;
    if (_epoch != model.documentEpoch) {
      restoring = true;
      final committed = documentToDelta(model.workspace['document']);
      final hint = model.snapshot['documentHistoryChange'];
      final exactChange =
          hint is Map &&
              hint['workspaceId'] == model.workspace['id'] &&
              hint['beforeRevision'] == previousRevision &&
              hint['afterRevision'] == model.revision
          ? exactDocumentHistoryChange(
              _historyInput?.base ?? editor.document.toDelta(),
              committed,
              hint['textEdits'],
            )
          : null;
      final inputChange =
          _historyInput?.rebase(committed, change: exactChange) ?? exactChange;
      final nextDocument = q.Document.fromDelta(
        _historyInput?.visible ?? committed,
      );
      final selection = _documentSession == model.documentSession
          ? selectionAfterDocumentRefresh(
              editor.document,
              nextDocument,
              editor.selection,
              change: inputChange,
            )
          : const TextSelection.collapsed(offset: 0);
      editor.document = nextDocument;
      _attachDocumentCapture();
      editor.updateSelection(selection, q.ChangeSource.local);
      _lastDocument = jsonEncode(
        deltaToDocument(editor.document.toDelta())['content'],
      );
      _wordCount = documentWordCount(deltaToDocument(nextDocument.toDelta()));
      _epoch = model.documentEpoch;
      _documentSession = model.documentSession;
      restoring = false;
    }
    if (!model.sheets.any((s) => s['id'] == sheetId)) {
      sheetId = model.sheets.first['id'];
    }
    setState(() {});
  }

  void _agentChanged() {
    if (!mounted) return;
    if (_wasAgentBusy && !agent.busy) {
      final request = _request;
      if (request != null &&
          request.conflict(model, attachedRange) != null &&
          !_reviews.values.any((review) => review.request == request)) {
        _blocked = request;
      }
      if (request != null &&
          agent.lastError != null &&
          prompt.text.trim().isEmpty &&
          request.session == model.documentSession &&
          !_reviews.values.any((review) => review.request == request)) {
        // Let the user decide whether to retry. Never send a failed request
        // automatically or overwrite text already typed for the next turn.
        prompt.text = request.prompt;
        _refreshedGrammar = request.grammar == null
            ? null
            : (scope: request.grammar!, prompt: request.prompt);
      }
      _request = null;
    }
    _wasAgentBusy = agent.busy;
    if (assistantUi.surfaces.isEmpty) _reviewingAssistantForms = false;
    setState(() {});
    _scrollAssistant();
  }

  void _scrollAssistant() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !chatScroll.hasClients || _reviewingAssistantForms) {
        return;
      }
      chatScroll.jumpTo(chatScroll.position.maxScrollExtent);
    });
  }

  void _toggleAssistantForms() {
    if (!chatScroll.hasClients) return;
    setState(() => _reviewingAssistantForms = !_reviewingAssistantForms);
    if (_reviewingAssistantForms) {
      chatScroll.jumpTo(chatScroll.position.minScrollExtent);
    } else {
      _scrollAssistant();
    }
  }

  void _proofreadingChanged() {
    if (mounted) setState(() {});
  }

  void _closeTaskPane() {
    setState(() {
      searchPanel = false;
      writingPanel = false;
    });
    _restoreFileFocus(null);
  }

  void showWritingEditor() {
    setState(() {
      searchPanel = false;
      writingPanel = true;
      spreadsheet = false;
      ribbon = 'Review';
    });
  }

  Future<void> _learnWord(WritingIssue issue) async {
    if (issue.category != 'spelling' || !proofreading.includes(issue)) {
      throw StateError('The passage changed. Check the word again.');
    }
    final settings = proofreading.settings;
    await proofreading.learn(issue.text);
    if (!mounted || !widget.active) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Added “${issue.text}” to your dictionary.'),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () {
            unawaited(guard(() => settings.update(forget: issue.text)));
          },
        ),
      ),
    );
  }

  Future<void> fixWriting(WritingIssue issue, String replacement) async {
    if (!mounted ||
        !widget.active ||
        spreadsheet ||
        editor.readOnly ||
        _leavingWorkspace ||
        _applying ||
        !proofreading.isCurrent() ||
        !proofreading.issues.any(
          (current) =>
              current.key == issue.key &&
              current.suggestions.contains(replacement),
        )) {
      throw StateError('The passage changed. Wait for the new writing check.');
    }
    final document = applyWritingEdits(editor, [
      {
        'start': issue.start,
        'end': issue.end,
        'expectedText': issue.text,
        'replacement': replacement,
      },
    ]);
    final journal = _exactDocumentEdits(document, [
      {'start': issue.start, 'end': issue.end, 'text': replacement},
    ]);
    // Publish a single local edit before the first await. Otherwise Save,
    // Undo or a keystroke just after mouse-up can pass the correction in
    // the engine queue. The verified copy supplies the original run styles.
    final end = issue.start + replacement.length;
    final fragment = documentToDelta(document).slice(issue.start, end);
    final edit = (Delta()..retain(issue.start)).concat(fragment)
      ..delete(issue.end - issue.start);
    final caret = TextSelection.collapsed(offset: end);
    DocumentEditCapture.apply(editor, journal, () {
      editor.compose(edit, caret, q.ChangeSource.local);
      editor.updateSelection(caret, q.ChangeSource.local);
    });
    await _documentPending;
    await _historyPending;
  }

  Future<void> changeSheetGeometry(Map<String, dynamic> action) async {
    await flush();
    await model.mutate({
      'op': 'sheetGeometry',
      'sheetId': sheetId,
      'baseRevision': model.revision,
      ...action,
    }, refreshDocument: true);
  }

  List<Map<String, dynamic>> _exactDocumentEdits(Map after, List<Map> edits) {
    final before = deltaToDocument(editor.document.toDelta());
    final result = checkedTextEdits(
      before,
      after,
      bookmarkEditorEdits(before, edits),
    );
    if (result == null) {
      throw StateError(
        'The document changed. Review the passage and try again.',
      );
    }
    return result;
  }

  Future<void> changeSheetStructure(
    Map<String, dynamic> action, {
    String? target,
  }) async {
    final id = target ?? sheetId;
    await flush();
    await model.mutate({
      'op': 'structure',
      'sheetId': id,
      'baseRevision': model.revision,
      ...action,
    }, refreshDocument: true);
    if (!mounted) return;
    setState(() {
      anchor = null;
      attachedRange = null;
    });
  }

  List<PopupMenuEntry<String>> sheetActions(Map sheet) {
    final index = model.sheets.indexWhere((s) => s['id'] == sheet['id']);
    return [
      const PopupMenuItem(value: 'rename', child: Text('Rename sheet')),
      PopupMenuItem(
        value: 'left',
        enabled: index > 0,
        child: const Text('Move sheet left'),
      ),
      PopupMenuItem(
        value: 'right',
        enabled: index < model.sheets.length - 1,
        child: const Text('Move sheet right'),
      ),
      PopupMenuItem(
        key: const Key('sheet-duplicate'),
        value: 'duplicate',
        enabled: model.sheets.length < 30,
        child: const Text('Duplicate sheet'),
      ),
      if (widget.tab != null)
        const PopupMenuItem(
          key: Key('sheet-transfer'),
          value: 'transfer',
          child: Text('Move or copy to workbook…'),
        ),
      const PopupMenuDivider(),
      PopupMenuItem(
        value: 'delete',
        enabled: model.sheets.length > 1,
        child: const Text('Delete sheet'),
      ),
    ];
  }

  Future<void> transferWorksheet(Map sheet) async {
    final host = context.findAncestorStateOfType<WorkspaceTabsState>();
    final tab = widget.tab;
    if (host == null || tab == null || !widget.active) return;
    final result = await showSheetTransfer(
      context,
      host: host,
      source: tab,
      sheet: sheet,
      prepare: (tab) async {
        final screen = tab.key.currentState as WorkspaceScreenState?;
        if (screen == null ||
            screen._fileCommandBusy ||
            screen._leavingWorkspace ||
            screen._closePrepared) {
          throw StateError('Finish the current file operation and try again.');
        }
        await screen.filesReady;
        await screen.flush();
      },
    );
    if (result == null || !mounted || !host.mounted) return;
    final dest = result.tab;
    host.select(host.tabs.indexOf(dest));
    await WidgetsBinding.instance.endOfFrame;
    final screen = dest.key.currentState as WorkspaceScreenState?;
    if (screen == null || !screen.mounted) return;
    await screen._showTransferredSheet(result.id, result.moved);
  }

  Future<void> _showTransferredSheet(String id, bool moved) async {
    if (!model.sheets.any((s) => s['id'] == id)) return;
    setState(() {
      sheetId = id;
      spreadsheet = true;
      selectedCell = 'A1';
    });
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || !widget.active || sheetId != id) return;
    await sheetKey.currentState?.select(0, 0, extend: false);
    sheetKey.currentState?.gridFocus.requestFocus();
    notice(
      moved
          ? 'Sheet moved. Save both files to keep the change.'
          : 'Sheet copied. The original is unchanged.',
    );
  }

  Future<void> sheetAction(Map sheet, String action) async {
    final id = sheet['id'] as String;
    if (action == 'rename') {
      var draft = sheet['name'] as String;
      final name = await showDialog<String>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('Rename sheet'),
          content: draftTextField(
            formField: true,
            key: const Key('sheet-name'),
            initialValue: draft,
            autofocus: true,
            onChanged: (value) => draft = value,
            decoration: const InputDecoration(labelText: 'Worksheet name'),
            onFieldSubmitted: (name) => Navigator.pop(dialog, name),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, draft),
              child: const Text('Rename'),
            ),
          ],
        ),
      );
      if (name != null && mounted) {
        await changeSheetStructure({
          'action': 'rename',
          'name': name,
        }, target: id);
      }
    } else if (action == 'transfer') {
      await transferWorksheet(sheet);
    } else if (action == 'duplicate') {
      await flush();
      final before = model.sheets.length;
      await model.mutate({
        'op': 'duplicateSheet',
        'sheetId': id,
        'baseRevision': model.revision,
      }, refreshDocument: true);
      // Excel shows the copy.
      if (mounted && model.sheets.length > before) {
        final index = model.sheets.indexWhere((s) => s['id'] == id) + 1;
        setState(() => sheetId = model.sheets[index]['id']);
      }
    } else if (action == 'delete') {
      final remove = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text('Delete ${sheet['name']}?'),
          content: const Text(
            'This removes the worksheet and its cells. Formulas and document links to it will show a missing reference. You can restore it with Undo.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('Delete'),
            ),
          ],
        ),
      );
      if (remove == true && mounted) {
        await changeSheetStructure({'action': 'delete'}, target: id);
      }
    } else {
      final index = model.sheets.indexWhere((s) => s['id'] == id);
      await changeSheetStructure({
        'action': 'move',
        'index': index + (action == 'left' ? -1 : 1),
      }, target: id);
    }
  }

  Future<void> sheetMenu(Map sheet, Offset position) async {
    final action = await showMenu<String>(
      context: context,
      popUpAnimationStyle: AnimationStyle.noAnimation,
      position: RelativeRect.fromLTRB(
        position.dx,
        position.dy,
        position.dx,
        position.dy,
      ),
      items: sheetActions(sheet),
    );
    if (action != null && mounted) await sheetAction(sheet, action);
  }

  Future<void> checkGrammarWithAi(bool entireDocument) async {
    if (agent.busy) {
      notice('Wait for the assistant to finish, or stop it first.');
      return;
    }
    await flush();
    anchor = DocumentAnchor.capture(
      editor,
      model.revision,
      model.workspace['id'],
    );
    setState(() {
      writingPanel = false;
      searchPanel = false;
      spreadsheet = false;
    });
    prompt.text =
        'Check spelling and grammar in ${entireDocument ? 'the entire document' : 'the selected text or current paragraph'} using ${proofreadingLanguages[proofreading.language]}. '
        'Read read_workspace.proofreading and use proofreadEdits for small, exact corrections. '
        'Keep my meaning, voice, formatting, names, facts and numbers. Do not rewrite for style unless required for grammar. '
        'Give an explanation for each correction and stage one proposal for review. Do not apply it. '
        'If partial is true, say the review covers only the supplied passages. If no corrections are needed, say so.';
    await send(
      preserveAnchor: true,
      grammar: entireDocument ? GrammarScope.document : GrammarScope.passage,
    );
  }

  void notice(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message), duration: const Duration(seconds: 5)),
      );
    }
  }

  Future<void> guard(Future<void> Function() work) async {
    try {
      await work();
    } catch (e) {
      notice(e.toString());
    }
  }

  Future<void> flush() async {
    if (editor case final FolioDocumentController controller) {
      await controller.clipboardReady;
    }
    await _flushEditor();
  }

  // Clipboard Paste can itself be waiting for an image insertion.
  Future<void> _flushEditor() async {
    await proofreading.flushSettings();
    await sheetKey.currentState?.flush();
    await _documentPending;
    await _historyPending;
    // The history queue can publish a failed input commit while it drains.
    await _documentPending;
    await model.flush();
  }

  Future<void> history(bool redo) =>
      _queueDocumentCommand(DocumentHistoryCommand(redo));

  Future<void> _queueDocumentCommand(DocumentHistoryCommand command) {
    if (_rejectedInput != null) return _documentPending;
    final existing = _historyInput;
    if (existing != null) {
      existing.commands.add(command);
    } else {
      // Establish the input boundary synchronously, before saving yields.
      final input = DocumentHistoryInput(editor.document.toDelta());
      input.commands.add(command);
      _historyInput = input;
      _historyPending = _drainHistoryInput(input);
      unawaited(_historyPending.catchError((Object e) => notice(e.toString())));
    }
    return command.done.future;
  }

  Future<void> _drainHistoryInput(DocumentHistoryInput input) async {
    try {
      await _documentPending;
      while (input.commands.isNotEmpty) {
        final command = input.commands.first;
        if (command is DocumentHistoryCommand) {
          try {
            await proofreading.flushSettings();
            await sheetKey.currentState?.flush();
            await model.flush();
            await model.mutate(command.request, refreshDocument: true);
            command.done.complete();
          } catch (error, stack) {
            // A rejected history request must not discard following input.
            command.done.completeError(error, stack);
          }
        } else if (command is QueuedDocumentEdit) {
          final next = input.base.compose(command.change);
          final document = deltaToDocument(
            next,
            attributes: model.workspace['document']['attrs'] as Map?,
          );
          final edits = checkedTextEdits(
            deltaToDocument(input.base),
            document,
            command.textEdits ?? bookmarkDeltaEdits(input.base, command.change),
          );
          await model.mutate({
            'op': 'document',
            'inheritStyleCatalog': true,
            'document': document,
            'textEdits': ?edits,
          });
          input.base = next;
        }
        input.commands.removeFirst();
      }
      if (mounted && _documentError != null) {
        setState(() => _documentError = null);
      }
    } catch (error, stack) {
      for (final command in input.commands) {
        if (command is DocumentHistoryCommand && !command.done.isCompleted) {
          command.done.completeError(error, stack);
        }
      }
      input.commands.removeWhere(
        (command) => command is DocumentHistoryCommand,
      );
      if (input.commands.isNotEmpty) _rejectedInput = input;
      // Keep the optimistic draft and its exact journals. Save/Close and further
      // history fail until a subsequent document edit successfully retries it.
      model.recordDocumentSaveFailure(error);
      if (mounted) setState(() => _documentError = error);
      _documentPending = Future<void>.error(error, stack);
      unawaited(
        _documentPending.catchError((Object e) => notice(e.toString())),
      );
    } finally {
      _historyInput = null;
      _inputChange = null;
    }
  }

  void historyShortcut(bool redo) {
    guard(() => _invokeHistory(redo));
  }

  Future<void> _invokeHistory(bool redo) async {
    final draft = focusedDraftHistory.value;
    if (draft != null) {
      (redo ? draft.redo : draft.undo)();
      return;
    }
    // Text fields own their drafts, including an empty Undo/Redo stack. Do not
    // flush or undo the document/workbook while one of those fields has focus.
    // Quill uses its own UndoWorkspace action for committed document edits.
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused != null &&
        focused.findAncestorWidgetOfExactType<q.QuillEditor>() == null) {
      if (redo && Actions.maybeFind<RedoTextIntent>(focused) != null) {
        Actions.maybeInvoke(
          focused,
          const RedoTextIntent(SelectionChangedCause.keyboard),
        );
        return;
      }
      if (!redo && Actions.maybeFind<UndoTextIntent>(focused) != null) {
        Actions.maybeInvoke(
          focused,
          const UndoTextIntent(SelectionChangedCause.keyboard),
        );
        return;
      }
    }
    if (_leavingWorkspace ||
        _fileCommandBusy ||
        !(ModalRoute.of(context)?.isCurrent ?? true)) {
      return;
    }
    await history(redo);
  }

  Map<String, dynamic> _historyState() {
    final draft = focusedDraftHistory.value;
    final focus = FocusManager.instance.primaryFocus;
    final focused = focus?.context;
    final documentFocused =
        focused?.findAncestorWidgetOfExactType<q.QuillEditor>() != null;
    final undoAction = focused == null || documentFocused
        ? null
        : Actions.maybeFind<UndoTextIntent>(focused);
    final redoAction = focused == null || documentFocused
        ? null
        : Actions.maybeFind<RedoTextIntent>(focused);
    final ownsText = draft != null || undoAction != null || redoAction != null;
    return {
      'available':
          !_leavingWorkspace &&
          !_fileCommandBusy &&
          (ownsText || _historyRouteCurrent),
      'canUndo':
          draft?.canUndo ??
          (ownsText
              ? undoAction?.isEnabled(
                      const UndoTextIntent(SelectionChangedCause.keyboard),
                    ) ==
                    true
              : model.canUndo),
      'canRedo':
          draft?.canRedo ??
          (ownsText
              ? redoAction?.isEnabled(
                      const RedoTextIntent(SelectionChangedCause.keyboard),
                    ) ==
                    true
              : model.canRedo),
      'context': ownsText
          ? 'text-${identityHashCode(draft?.owner ?? focus)}'
          : '${model.workspace['id']}:${model.documentSession}:${spreadsheet ? sheetId : 'document'}',
    };
  }

  bool get _usesAppKit => workingFiles.access.host == DesktopHost.appKit;

  void _syncHistoryMenu() {
    if (!mounted || !_usesAppKit || !widget.active) return;
    final state = _historyState();
    final encoded = jsonEncode(state);
    if (_historyMenuState == encoded) return;
    _historyMenuState = encoded;
    if (_historyMenuContext != state['context']) {
      _historyMenuContext = state['context'] as String;
      _historyMenuGeneration++;
    }
    unawaited(
      historyMenuChannel
          .invokeMethod<void>('state', {
            ...state,
            'generation': _historyMenuGeneration,
          })
          .catchError((Object error) {
            if (error is! MissingPluginException && mounted) {
              notice(error.toString());
            }
          }),
    );
  }

  AssistantRequest _captureRequest(String text, {GrammarScope? grammar}) =>
      AssistantRequest(
        model: model,
        passage: spreadsheet
            ? null
            : anchor ??
                  DocumentAnchor.capture(
                    editor,
                    model.revision,
                    model.workspace['id'],
                  ),
        sheetId: sheetId,
        cell: selectedCell,
        attachment: grammar == null ? attachedRange : null,
        prompt: text,
        grammar: grammar,
      );

  AssistantRequest? get _visibleConflict {
    final request = _blocked ?? _request;
    if (request == null ||
        _reviews.values.any((review) => review.request == request)) {
      return null;
    }
    return _blocked != null || request.conflict(model, attachedRange) != null
        ? request
        : null;
  }

  void _checkRequest(AssistantRequest request, {Map? read}) {
    if (!mounted || _leavingWorkspace || !identical(request, _request)) {
      throw StateError('This assistant request is no longer active.');
    }
    final reason = request.conflict(model, attachedRange);
    if (reason != null || (read != null && !request.matches(read))) {
      setState(() => _blocked = request);
      throw StateError(
        '${reason ?? 'The workspace changed.'} Wait for the user to review the current context. No edits were applied.',
      );
    }
  }

  Future<Map<String, dynamic>> _readSource(
    AssistantRequest request,
    String sheet,
    String range,
  ) async {
    final data = await model.core.call({
      'op': 'readRange',
      'sheetId': sheet,
      'range': range.toUpperCase(),
    });
    _checkRequest(request, read: data);
    request.remember(data);
    return data;
  }

  Future<Map<String, dynamic>> _tool(
    String name,
    Map<String, dynamic> arguments,
  ) async {
    if (_leavingWorkspace || _applying || !mounted) {
      throw StateError('The workspace is busy.');
    }
    final args = validateAssistantCall(name, arguments);
    final active = _request;
    await flush();
    if (!mounted || !identical(active, _request)) {
      throw StateError('This assistant request is no longer active.');
    }
    final request = _request ??= _captureRequest('');
    _checkRequest(request);
    request.checkTool(name, args);
    if (name == 'present_ui') {
      assistantUi.present(args['messages'] as List);
      return {'status': 'shown', 'surfaces': assistantUi.surfaces};
    }
    if (name == 'read_range') {
      return _readSource(request, args['sheetId'], args['range']);
    }
    if (name == 'read_workspace') {
      final review = request.captureWriting(editor);
      if (request.grammar != null) {
        request.writingReview = review;
        return review.grammarContext();
      }
      final result = await model.core.call({
        'op': 'context',
        'selection': request.selection,
      });
      _checkRequest(request, read: result);
      request.writingReview = review;
      result['attachedRange'] = request.attachment;
      result['proofreading'] = review.toJson();
      return result;
    }
    if (name == 'propose_changes') {
      if (args['baseRevision'] != request.revision) {
        throw StateError('Use the revision returned by read_workspace.');
      }
      if (args['linkedBlock'] case final Map link) {
        await _readSource(request, link['sheetId'], link['range']);
      }
      if (args['proofreadEdits'] is List) {
        final writingReview = request.writingReview;
        if (writingReview == null) {
          throw StateError('Read the workspace before proofreading.');
        }
        if ([
          'replaceSelection',
          'replaceDocument',
          'appendParagraphs',
          'linkedBlock',
          'cells',
          'document',
        ].any(args.containsKey)) {
          throw StateError('Submit proofreading as its own proposal.');
        }
        _prepareCorrections(args, writingReview);
      }
      if (args['replaceSelection'] is Map) {
        final selection = request.passage;
        if (selection == null) {
          throw StateError('Select a passage before requesting a replacement.');
        }
        args['document'] = selection.replace(
          editor,
          currentRevision: model.revision,
          currentWorkspaceId: model.workspace['id'],
          expectedText: args['replaceSelection']['expectedText'],
          replacement: args['replaceSelection']['text'],
        );
        args['_selectionBefore'] = selection.text;
        args['textEdits'] = _exactDocumentEdits(args['document'], [
          {
            'start': selection.start,
            'end': selection.end,
            'text': args['replaceSelection']['text'],
          },
        ]);
      }
      if (args['linkedBlock'] != null && args['textEdits'] is List) {
        // The engine appends the live block after the exact passage edit.
        // Journal its logical object + newline at the *old* body length. A
        // Quill offset would be incorrect for an earlier embedded table.
        final end = DocumentBookmarkIndex(
          model.workspace['document'],
        ).text.length;
        args['textEdits'] = [
          ...args['textEdits'],
          {'start': end, 'end': end, 'text': '\uFFFC\n'},
        ];
      }
      args['_calculationGeneration'] = request.generation;
      args['_workspaceId'] = request.workspaceId;
      final p = await model.core.call({'op': 'propose', 'proposal': args});
      _checkRequest(request);
      p['_status'] = 'pending';
      setState(() {
        _reviews[p] = ProposalReview(
          request,
          model,
          p,
          partial: request.writingReview?.partial ?? false,
        );
        // The preview can be reconstructed from the frozen request. Do not
        // retain full document text in completed requests.
        request.writingReview = null;
        if (p['proofreadEdits'] != null) {
          p.remove('document');
          p.remove('textEdits');
        }
        proposals.add(p);
        _blocked = null;
        if (!agent.busy) _request = null;
      });
      return {
        'status': 'proposed',
        'message':
            'Waiting for the user to review and Apply. No edits have been applied.',
      };
    }
    throw StateError('Unsupported tool: $name');
  }

  void _prepareCorrections(
    Map<String, dynamic> proposal,
    WritingReviewSnapshot writingReview,
  ) {
    final edits = writingReview.resolve(
      editor,
      model.revision,
      model.workspace['id'],
      proposal['proofreadEdits'],
    );
    proposal['document'] = applyWritingEdits(editor, edits);
    proposal['textEdits'] = _exactDocumentEdits(proposal['document'], [
      for (final e in edits)
        {'start': e['start'], 'end': e['end'], 'text': e['replacement']},
    ]);
  }

  Future<void> apply(Map<String, dynamic> p) async {
    final review = _reviews[p];
    if (review == null ||
        p['_status'] != 'pending' ||
        _applying ||
        _leavingWorkspace) {
      throw StateError('This proposal is no longer available.');
    }
    final focus = FocusManager.instance.primaryFocus;
    setState(() => _applying = true);
    try {
      await WidgetsBinding.instance.endOfFrame;
      await flush();
      if (!mounted ||
          _leavingWorkspace ||
          _reviews[p] != review ||
          p['_status'] != 'pending') {
        throw StateError('This proposal is no longer available.');
      }
      final reason = review.request.conflict(model, attachedRange);
      if (reason != null) {
        throw StateError('$reason Review the current context first.');
      }
      final edit = Map.of(p)
        ..remove('_status')
        ..remove('_selectionBefore')
        ..remove('_calculationPreview');
      if (review.corrections case final choices?) {
        // Always rebuild the checked subset against the original request.
        // An unchecked edit cannot leak in through the full proposal draft.
        edit['proofreadEdits'] = choices.selected;
        _prepareCorrections(edit, review.request.captureWriting(editor));
      }
      await model.mutate({
        'op': 'apply',
        'proposal': edit,
      }, refreshDocument: true);
      if (mounted) {
        setState(() {
          p['_status'] = 'applied';
          if (anchor == review.request.passage) anchor = null;
          if (_request == review.request && !agent.busy) _request = null;
        });
      }
    } finally {
      if (mounted) {
        setState(() => _applying = false);
        _restoreFileFocus(focus);
      }
    }
  }

  Future<void> refreshAssistantContext(
    AssistantRequest request, {
    Map? proposal,
  }) async {
    if (agent.busy || _leavingWorkspace || _applying || _sending) return;
    bool sameFile() =>
        mounted &&
        !_leavingWorkspace &&
        request.session == model.documentSession &&
        request.workspaceId == model.workspace['id'];
    if (!sameFile()) return;
    await flush();
    if (!sameFile()) return;
    final previous = attachedRange;
    Map<String, dynamic>? refreshed;
    if (previous != null && request.grammar == null) {
      refreshed = await model.core.call({
        'op': 'readRange',
        'sheetId': previous['sheetId'],
        'range': previous['range'],
      });
      if (refreshed['workspaceId'] != model.workspace['id'] ||
          refreshed['revision'] != model.revision ||
          refreshed['calculationGeneration'] !=
              model.snapshot['evaluatedCells']) {
        throw StateError(
          'The source changed again. Review it before refreshing.',
        );
      }
    }
    if (!sameFile() ||
        agent.busy ||
        _sending ||
        _applying ||
        !identical(previous, attachedRange)) {
      return;
    }
    setState(() {
      // Inspecting a cited sheet must not change a writing request into a
      // cell request. Let the user check the current caret before resending.
      if (request.passage != null) spreadsheet = false;
      _request = _blocked = null;
      if (request.grammar == null) attachedRange = refreshed;
      anchor = spreadsheet
          ? null
          : DocumentAnchor.capture(
              editor,
              model.revision,
              model.workspace['id'],
            );
      if (prompt.text.trim().isEmpty) prompt.text = request.prompt;
      _refreshedGrammar = request.grammar == null
          ? null
          : (scope: request.grammar!, prompt: request.prompt);
      if (proposal != null) proposal['_status'] = 'dismissed';
    });
    notice(
      'Context refreshed. Check the selection and request before sending.',
    );
  }

  bool fileCommandEnabled(WorkspaceFileCommand command) =>
      mounted &&
      !_fileCommandBusy &&
      !_applying &&
      (ModalRoute.of(context)?.isCurrent ?? true) &&
      (!(command == WorkspaceFileCommand.open ||
              command == WorkspaceFileCommand.fromTemplate ||
              command == WorkspaceFileCommand.recent ||
              command == WorkspaceFileCommand.newWorkspace) ||
          !agent.busy);

  Future<void> fileCommand(WorkspaceFileCommand command) async {
    if (command == WorkspaceFileCommand.newTab ||
        command == WorkspaceFileCommand.openInNewTab ||
        command == WorkspaceFileCommand.closeTab) {
      if (!_fileCommandBusy && !_leavingWorkspace) {
        await widget.onTabCommand?.call(command);
      }
      return;
    }
    if (!fileCommandEnabled(command)) return;
    // Claim the operation before the first await: native menus, keys and
    // toolbar clicks cannot enqueue duplicate panels or replace each other.
    final previousFocus = FocusManager.instance.primaryFocus;
    final previousSession = model.documentSession;
    setState(() {
      _fileCommandBusy = true;
      _leavingWorkspace =
          command == WorkspaceFileCommand.newWorkspace ||
          command == WorkspaceFileCommand.fromTemplate ||
          command == WorkspaceFileCommand.recent ||
          command == WorkspaceFileCommand.open;
    });
    try {
      if (_leavingWorkspace) await WidgetsBinding.instance.endOfFrame;
      await filesReady;
      await switch (command) {
        WorkspaceFileCommand.newWorkspace => newWorkspace(),
        WorkspaceFileCommand.open => open(),
        WorkspaceFileCommand.recent => browseRecentFiles(),
        WorkspaceFileCommand.fromTemplate => newFromTemplate(),
        WorkspaceFileCommand.saveTemplate => saveAsTemplate(),
        WorkspaceFileCommand.save => saveWorkingFile(),
        WorkspaceFileCommand.saveAs => saveWorkingFileAs(),
        WorkspaceFileCommand.saveCopy => saveCopy(),
        WorkspaceFileCommand.export => export(),
        WorkspaceFileCommand.exportPdf => exportPdf(),
        WorkspaceFileCommand.exportCsv => exportCsv(),
        WorkspaceFileCommand.compatibility => compatibility(),
        WorkspaceFileCommand.newTab ||
        WorkspaceFileCommand.openInNewTab ||
        WorkspaceFileCommand.closeTab => Future<void>.value(),
      };
    } finally {
      if (mounted) {
        final wasLeaving = _leavingWorkspace;
        setState(() {
          _fileCommandBusy = false;
          _leavingWorkspace = false;
        });
        if (wasLeaving) {
          _restoreFileFocus(
            model.documentSession == previousSession ? previousFocus : null,
          );
        }
      }
    }
  }

  bool get _navigationAllowed =>
      widget.active &&
      !_leavingWorkspace &&
      !_applying &&
      (ModalRoute.of(context)?.isCurrent ?? true);

  void _focusEditor() {
    if (spreadsheet) {
      final sheet = sheetKey.currentState;
      if (sheet != null &&
          !sheet.cellFocus.hasFocus &&
          !sheet.formulaFocus.hasFocus) {
        sheet.gridFocus.requestFocus();
      }
    } else if (_reviewingDocument) {
      WorkspaceRegion.focus(
        WorkspaceRegion.first(_workspaceFocus, WorkspacePane.editor),
      );
    } else {
      documentKey.currentState?.requestEditorFocus();
    }
  }

  bool _focusPane(WorkspacePane pane) {
    switch (pane) {
      case WorkspacePane.editor:
        _focusEditor();
        return true;
      case WorkspacePane.ribbon:
        return WorkspaceRegion.focus(_ribbonFocus[ribbon]);
      case WorkspacePane.task:
        if (searchPanel &&
            WorkspaceRegion.focus(searchKey.currentState?.queryFocus)) {
          return true;
        }
        if (!writingPanel &&
            !searchPanel &&
            WorkspaceRegion.focus(_promptFocus)) {
          return true;
        }
      case WorkspacePane.formula:
      case WorkspacePane.sheets:
        if (!spreadsheet) return false;
      default:
        break;
    }
    return WorkspaceRegion.focus(WorkspaceRegion.first(_workspaceFocus, pane));
  }

  void _movePane(PaneIntent intent) {
    if (intent.ribbon) {
      _focusPane(WorkspacePane.ribbon);
      return;
    }
    final here = WorkspaceRegion.of(FocusManager.instance.primaryFocus);
    const panes = WorkspacePane.values;
    final index =
        (here == WorkspacePane.commands
                ? WorkspacePane.ribbon
                : here ?? WorkspacePane.editor)
            .index;
    for (var step = 1; step < panes.length; step++) {
      final pane =
          panes[(index + (intent.reverse ? -step : step)) % panes.length];
      if (pane != WorkspacePane.commands && _focusPane(pane)) return;
    }
  }

  KeyEventResult _paneKey(FocusNode _, KeyEvent event) {
    if ((event is! KeyDownEvent && event is! KeyRepeatEvent) ||
        !_navigationAllowed) {
      return KeyEventResult.ignored;
    }
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isAltPressed ||
        keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        keyboard.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    final focus = FocusManager.instance.primaryFocus;
    final pane = WorkspaceRegion.of(focus);
    if (pane == null || pane == WorkspacePane.editor) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      final value = focus?.context
          ?.findAncestorStateOfType<EditableTextState>()
          ?.widget
          .controller
          .value;
      if (value != null &&
          value.composing.isValid &&
          !value.composing.isCollapsed) {
        return KeyEventResult.ignored;
      }
      _focusEditor();
      return KeyEventResult.handled;
    }
    if (pane != WorkspacePane.ribbon) return KeyEventResult.ignored;
    final tabs = _ribbonTabs;
    final index = tabs.indexWhere((tab) => _ribbonFocus[tab] == focus);
    if (index < 0) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.arrowDown) {
      // Tab can focus an unselected tab. Build its commands before focusing.
      if (ribbon == tabs[index]) {
        _focusPane(WorkspacePane.commands);
      } else {
        setState(() => ribbon = tabs[index]);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _navigationAllowed && focus!.hasPrimaryFocus) {
            _focusPane(WorkspacePane.commands);
          }
        });
      }
      return KeyEventResult.handled;
    }
    final next = switch (key) {
      LogicalKeyboardKey.arrowLeft => (index - 1) % tabs.length,
      LogicalKeyboardKey.arrowRight => (index + 1) % tabs.length,
      LogicalKeyboardKey.home => 0,
      LogicalKeyboardKey.end => tabs.length - 1,
      _ => null,
    };
    if (next == null) return KeyEventResult.ignored;
    setState(() => ribbon = tabs[next]);
    _focusPane(WorkspacePane.ribbon);
    return KeyEventResult.handled;
  }

  void _restoreFileFocus(FocusNode? previous) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !widget.active ||
          _leavingWorkspace ||
          _applying ||
          !(ModalRoute.of(context)?.isCurrent ?? true)) {
        return;
      }
      if (previous?.context != null &&
          previous!.canRequestFocus &&
          previous.ancestors.contains(_workspaceFocus)) {
        previous.requestFocus();
        return;
      }
      // The scope itself does not handle typing. Give keyboard input to the
      // foreground editor, but never steal it from a dialog or an active draft.
      if (spreadsheet && sheetKey.currentState != null) {
        final sheet = sheetKey.currentState!;
        if (!sheet.cellFocus.hasFocus && !sheet.formulaFocus.hasFocus) {
          sheet.gridFocus.requestFocus();
        }
      } else if (documentKey.currentState != null) {
        documentKey.currentState!.requestEditorFocus();
      } else {
        _workspaceFocus.requestFocus();
      }
    });
  }

  List<WorkingFile> changedWorkingFiles({WorkingFileKind? replacing}) => [
    for (final kind in WorkingFileKind.values)
      if (replacing == null ||
          replacing == WorkingFileKind.folio ||
          kind == WorkingFileKind.folio ||
          kind == replacing)
        if (workingFiles.bound(model.workspace, kind) case final file?)
          if (file.isDirty(
            model.snapshot['fileStates'] as Map? ?? {},
            model.revision,
          ))
            file,
  ];

  Future<LeaveFilesDecision> confirmWorkingFiles({
    WorkingFileKind? replacing,
  }) async {
    while (mounted) {
      await flush();
      final files = workingFiles.pending(
        model.workspace,
        await model.currentFileStates(),
        model.revision,
        replacing: replacing,
      );
      if (files.isEmpty) return LeaveFilesDecision.proceed;
      if (!mounted) return LeaveFilesDecision.cancel;
      final choice = await showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (context) => AlertDialog(
          title: const Text('Save changes to your files?'),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'This work has changes that have not been saved to a file:',
                  ),
                  const SizedBox(height: 12),
                  for (final file in files)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(file.label),
                    ),
                  const Text(
                    'Save writes the changes to your files. Don’t Save discards the work you are closing; a recovery snapshot is kept on this Mac.',
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, 'cancel'),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, 'discard'),
              child: const Text('Don’t Save'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, 'save'),
              child: const Text('Save'),
            ),
          ],
        ),
      );
      if (choice == 'discard') return LeaveFilesDecision.discard;
      if (choice != 'save') return LeaveFilesDecision.cancel;
      for (final pending in files) {
        final saved = pending.file == null
            ? await saveWorkingFileAs(kind: pending.kind)
            : await saveWorkingFile(target: pending.file);
        if (!saved) return LeaveFilesDecision.cancel;
      }
      // Typing during an asynchronous save remains pending. Recheck before
      // replacing the workspace or accepting a close request.
    }
    return LeaveFilesDecision.cancel;
  }

  Future<bool> prepareClose() async {
    if (_closePrepared) return true;
    return closeWorkspaces([this], (screen) => screen.stageClose());
  }

  Future<PendingWorkspaceClose?> stageClose({bool removing = false}) async {
    if (_fileCommandBusy ||
        _applying ||
        !(ModalRoute.of(context)?.isCurrent ?? true)) {
      return null;
    }
    final previousFocus = FocusManager.instance.primaryFocus;
    setState(() {
      _fileCommandBusy = true;
      _leavingWorkspace = true;
    });
    void unlock() {
      if (!mounted) return;
      setState(() {
        _fileCommandBusy = false;
        _leavingWorkspace = false;
      });
      _restoreFileFocus(previousFocus);
    }

    var staged = false;
    try {
      await waitForCloseFrame();
      if (!mounted) return null;
      await filesReady;
      final decision = await confirmWorkingFiles();
      if (decision == LeaveFilesDecision.cancel || !mounted) return null;
      final discard = decision == LeaveFilesDecision.discard;
      staged = true;
      return PendingWorkspaceClose(
        discard: discard,
        commitRecovery: () async {
          if (discard) {
            await preserveCurrent(reason: 'Closed without saving');
          } else {
            await flush();
          }
          if (discard || removing) await model.discardRecoveryOnClose();
        },
        finish: () {
          _calendarRefresh.dispose();
          agent.close();
          _closePrepared = true;
        },
        cancel: () async {
          try {
            await model.resumeRecoveryAfterCancelledClose();
          } finally {
            unlock();
          }
        },
      );
    } finally {
      if (!staged) unlock();
    }
  }

  void _syncFileMenu() {
    final state = {
      'available':
          !_fileCommandBusy && (ModalRoute.of(context)?.isCurrent ?? true),
      'canReplace': !agent.busy,
      'spreadsheet': spreadsheet,
    };
    final encoded = jsonEncode(state);
    if (_fileMenuState == encoded || !_usesAppKit || !widget.active) {
      return;
    }
    _fileMenuState = encoded;
    unawaited(
      fileMenuChannel.invokeMethod<void>('state', state).catchError((
        Object error,
      ) {
        // Unit tests and other desktop hosts have no AppKit menu channel.
        if (error is! MissingPluginException && mounted) {
          notice(error.toString());
        }
      }),
    );
  }

  WorkingFile? get activeWorkingFile =>
      workingFiles.active(model.workspace, spreadsheet);

  String get fileSaveStatus {
    final file = activeWorkingFile;
    if (model.saveStatus != 'Saved on this Mac') return model.saveStatus;
    if (file == null) {
      if (workingFiles.workspaceDraft) {
        return 'Recovered copy · Not saved to a file';
      }
      return workingFiles.untitledDirty(
            model.workspace,
            model.snapshot['fileStates'] as Map? ?? {},
            spreadsheet ? WorkingFileKind.xlsx : WorkingFileKind.docx,
          )
          ? 'Saved locally · Not saved to a file'
          : model.saveStatus;
    }
    return !file.isDirty(
          model.snapshot['fileStates'] as Map? ?? {},
          model.revision,
        )
        ? 'Saved · ${file.name}'
        : 'Changes saved locally · ${file.name}';
  }

  Future<({int revision, String fingerprint, String contentSignature})>
  _writeWorkingFile(
    WorkingFileKind kind,
    String path, {
    String? expectedFingerprint,
  }) async {
    final result = await model.core.call({
      'op': kind == WorkingFileKind.folio ? 'save' : 'exportOffice',
      'path': path,
      if (kind != WorkingFileKind.folio)
        'format': ['dotx', 'xltx'].contains(path.split('.').last.toLowerCase())
            ? path.split('.').last.toLowerCase()
            : kind.name,
      'expectedFingerprint': ?expectedFingerprint,
    });
    return (
      revision: result['revision'] as int,
      fingerprint: result['fingerprint'] as String,
      contentSignature: result['contentSignature'] as String,
    );
  }

  Future<void> _rememberWorkingFile(
    WorkingFileKind kind,
    String path,
    int revision, {
    bool replaceAll = false,
    String? bookmark,
    String? fingerprint,
    required String contentSignature,
    String? previousPath,
  }) async {
    final file = WorkingFile(
      kind: kind,
      path: path,
      revision: revision,
      contentSignature: contentSignature,
      sourceKey: WorkingFiles.sourceKey(model.workspace, kind),
      bookmark: bookmark ?? await workingFiles.access.capture(path),
      fingerprint: fingerprint ?? await fileFingerprint(path),
    );
    await workingFiles.bind(
      model.workspace['id'] as String,
      file,
      replaceAll: replaceAll,
    );
    await recordRecentFile(
      kind,
      path,
      bookmark: file.bookmark,
      previousPath: previousPath,
    );
    if (['dotx', 'xltx'].contains(file.format)) {
      try {
        await templates.remember(path, previousPath: previousPath);
      } catch (e) {
        _templateError = 'The template location could not be saved: $e';
      }
    }
    if (mounted) {
      widget.tab?.filesChanged();
      setState(() {});
    }
  }

  /// Before an export that would lose or invalidate something, lists it and
  /// offers a Folio copy instead (D02.17). False when the export shouldn't go
  /// ahead.
  Future<bool> confirmExportImpacts(String format) async {
    if (format == 'folio') return true;
    final content = ['xlsx', 'xltx'].contains(format) ? 'xlsx' : 'docx';
    final impacts = exportImpacts(
      await model.core.call({'op': 'compatibilityReport'}),
      content,
    );
    if (impacts.isEmpty) return true;
    if (!mounted) return false;
    final choice = await showExportImpacts(context, content, impacts);
    switch (choice) {
      case ExportChoice.export:
        return true;
      case ExportChoice.folioCopy:
        await saveCopy();
        return false;
      case ExportChoice.cancel:
        return false;
    }
  }

  Future<bool> saveWorkingFile({WorkingFile? target}) async {
    await flush();
    final file = target ?? activeWorkingFile;
    if (file == null) return saveWorkingFileAs();
    if (!await confirmExportImpacts(file.format)) return false;
    final lease = await workingFiles.access.acquire(file);
    try {
      final fingerprint = await fileFingerprint(lease.path);
      if (fingerprint != file.fingerprint) {
        if (!mounted) return false;
        final saveAs = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('This file changed outside Folio'),
            content: Text(
              '${file.name} has changed since it was opened or saved. Save As keeps both versions.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Save As…'),
              ),
            ],
          ),
        );
        return saveAs == true ? saveWorkingFileAs(target: file) : false;
      }
      final saved = await _writeWorkingFile(
        file.kind,
        lease.path,
        expectedFingerprint: file.fingerprint,
      );
      // Atomic replacement can change the file identity, so refresh its bookmark.
      await _rememberWorkingFile(
        file.kind,
        lease.path,
        saved.revision,
        fingerprint: saved.fingerprint,
        contentSignature: saved.contentSignature,
        previousPath: file.path,
      );
      notice('Saved ${File(lease.path).uri.pathSegments.last}.');
      return true;
    } finally {
      await lease.close();
    }
  }

  Future<bool> saveWorkingFileAs({
    WorkingFile? target,
    WorkingFileKind? kind,
  }) async {
    await flush();
    final current =
        target ??
        (kind == null
            ? activeWorkingFile
            : workingFiles.bound(model.workspace, kind));
    kind ??=
        current?.kind ??
        (workingFiles.workspaceDraft
            ? WorkingFileKind.folio
            : spreadsheet
            ? WorkingFileKind.xlsx
            : WorkingFileKind.docx);
    final format = current?.format ?? kind.name;
    if (!await confirmExportImpacts(format)) return false;
    final destination = await getSaveLocation(
      initialDirectory: current == null ? null : File(current.path).parent.path,
      suggestedName: suggestedSaveName(
        model.workspace['title'] as String,
        format,
        source: current,
        macOS: _usesAppKit,
      ),
      acceptedTypeGroups: [
        XTypeGroup(
          label: switch (kind) {
            WorkingFileKind.folio => 'Folio workspace',
            WorkingFileKind.docx =>
              format == 'dotx' ? 'Word template' : 'Word document',
            WorkingFileKind.xlsx =>
              format == 'xltx' ? 'Excel template' : 'Excel workbook',
          },
          extensions: [format],
        ),
      ],
    );
    if (destination == null) return false;
    await flush();
    final path = destination.path.toLowerCase().endsWith('.$format')
        ? destination.path
        : '${destination.path}.$format';
    await workingFiles.prepareChange();
    late ({int revision, String fingerprint, String contentSignature}) saved;
    try {
      saved = await _writeWorkingFile(kind, path);
    } catch (_) {
      await workingFiles.cancelChange();
      rethrow;
    }
    await _rememberWorkingFile(
      kind,
      path,
      saved.revision,
      fingerprint: saved.fingerprint,
      contentSignature: saved.contentSignature,
    );
    notice('Saved ${File(path).uri.pathSegments.last}.');
    return true;
  }

  Future<void> saveCopy() async {
    await flush();
    final destination = await getSaveLocation(
      suggestedName: suggestedSaveName(
        model.workspace['title'] as String,
        'folio',
        macOS: _usesAppKit,
      ),
      acceptedTypeGroups: const [
        XTypeGroup(label: 'Folio workspace', extensions: ['folio']),
      ],
    );
    if (destination != null) {
      await flush();
      await model.saveCopy(destination.path);
      await recordRecentFile(WorkingFileKind.folio, destination.path);
      notice('Workspace saved.');
    }
  }

  Future<void> preserveCurrent({
    String reason = 'Before opening a file',
  }) async {
    await flush();
    final path = await recoveryCopies.reserve();
    final saved = await model.core.call({
      'op': 'save',
      'path': path,
      'describe': true,
    });
    try {
      await recoveryCopies.describe(path, saved, reason);
    } catch (_) {
      // The immutable snapshot is already durable; missing preview metadata
      // must not hide or discard it, nor prevent the requested operation.
    }
  }

  Future<void> open() async {
    if (agent.busy) return;
    await flush();
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'Folio and Office files',
          extensions: ['folio', 'docx', 'xlsx', 'dotx', 'xltx'],
        ),
      ],
    );
    if (file == null) return;
    await openPath(file.path);
  }

  Future<bool> openPath(
    String path, {
    String? bookmark,
    String? previousPath,
  }) async {
    final resolved = await File(path).resolveSymbolicLinks();
    if (Directory(recoveryCopies.directory).existsSync()) {
      final recoveryRoot = await Directory(
        recoveryCopies.directory,
      ).resolveSymbolicLinks();
      if (resolved.startsWith('$recoveryRoot${Platform.pathSeparator}')) {
        return restoreRecovery(
          RecoveryCopy(resolved, (await File(resolved).stat()).modified),
        );
      }
    }
    final kind = workingFileKindForPath(path);
    if (!await File(path).exists()) {
      throw FileSystemException('This file no longer exists.', path);
    }
    if (await confirmWorkingFiles(replacing: kind) ==
        LeaveFilesDecision.cancel) {
      return false;
    }
    bookmark ??= await workingFiles.access.capture(path);
    final fingerprint = await fileFingerprint(path);
    await preserveCurrent();
    await workingFiles.prepareChange();
    try {
      if (kind == WorkingFileKind.folio) {
        await model.open(path);
      } else {
        await model.mutate({
          'op': 'importOffice',
          'path': path,
        }, refreshDocument: true);
        spreadsheet = kind == WorkingFileKind.xlsx;
        await model.flush();
      }
    } catch (_) {
      await workingFiles.cancelChange();
      rethrow;
    }
    await _rememberWorkingFile(
      kind,
      path,
      model.revision,
      replaceAll: kind == WorkingFileKind.folio,
      bookmark: bookmark,
      previousPath: previousPath,
      fingerprint: fingerprint,
      contentSignature: model.snapshot['fileStates'][kind.name] as String,
    );
    anchor = null;
    attachedRange = null;
    assistantUi.clear();
    agent.reset();
    setState(_clearReviews);
    return true;
  }

  Future<void> recordRecentFile(
    WorkingFileKind kind,
    String path, {
    String? bookmark,
    String? previousPath,
  }) async {
    try {
      await recentFiles.remember(
        kind,
        path,
        bookmark ?? await workingFiles.access.capture(path),
        previousPath: previousPath,
      );
    } catch (e) {
      _recentError =
          'The file operation succeeded, but its recent-file entry could not be saved: $e';
      if (mounted) notice(_recentError!);
    }
  }

  Future<void> browseRecentFiles() async {
    final choice = await showDialog<FileBrowserChoice>(
      context: context,
      builder: (_) => FileBrowser(
        recent: recentFiles,
        recovery: recoveryCopies,
        historyError: _recentError,
        inspect: (path) =>
            model.core.call({'op': 'inspectWorkspace', 'path': path}),
      ),
    );
    if (choice == null || !mounted) return;
    if (choice.browse) {
      await open();
      return;
    }
    if (choice.recovery != null) {
      await restoreRecovery(choice.recovery!);
      return;
    }
    if (choice.recent != null) await openRecentFile(choice.recent!);
  }

  Future<void> openRecentFile(RecentFile file) async {
    FileAccessLease? lease;
    try {
      lease = await workingFiles.access.acquireLocation(
        file.path,
        file.bookmark,
      );
      if (!await File(lease.path).exists()) {
        throw FileSystemException('The file was moved or removed.', lease.path);
      }
    } catch (_) {
      await lease?.close();
      if (!mounted) return;
      final locate = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Locate ${file.name}'),
          content: const Text(
            'The file may have moved, or Folio may need access again. '
            'Choose its current location to reopen it and update Recent Files.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Locate file…'),
            ),
          ],
        ),
      );
      if (locate != true) return;
      final located = await openFile(
        acceptedTypeGroups: [
          XTypeGroup(
            label: file.format.toUpperCase(),
            extensions: [file.format],
          ),
        ],
      );
      if (located != null) {
        if (!located.path.toLowerCase().endsWith('.${file.format}')) {
          throw StateError('Choose a .${file.format} file.');
        }
        await openPath(located.path, previousPath: file.path);
      }
      return;
    }
    try {
      await openPath(lease.path, previousPath: file.path);
    } finally {
      await lease.close();
    }
  }

  Future<bool> restoreRecovery(RecoveryCopy copy) async {
    // Validate before asking the user to leave the current work. The final
    // recovery load validates again, and always receives a new workspace ID.
    await model.core.call({'op': 'inspectWorkspace', 'path': copy.path});
    if (await confirmWorkingFiles() == LeaveFilesDecision.cancel) return false;
    await preserveCurrent(reason: 'Before restoring a recovery copy');
    await workingFiles.prepareChange();
    try {
      await model.open(copy.path, recover: true);
    } catch (_) {
      await workingFiles.cancelChange();
      rethrow;
    }
    await workingFiles.reset(model.workspace['id'] as String, asDraft: true);
    widget.tab?.filesChanged();
    anchor = null;
    attachedRange = null;
    assistantUi.clear();
    agent.reset();
    setState(_clearReviews);
    notice('Recovered a copy. Save chooses a new workspace file.');
    return true;
  }

  Future<void> newWorkspace() async {
    if (agent.busy) return;
    if (await confirmWorkingFiles() == LeaveFilesDecision.cancel) return;
    await preserveCurrent(reason: 'Before a new workspace');
    await workingFiles.prepareChange();
    try {
      await model.newWorkspace();
    } catch (_) {
      await workingFiles.cancelChange();
      rethrow;
    }
    await workingFiles.reset(
      model.workspace['id'] as String,
      workspace: model.workspace,
      fileStates: model.snapshot['fileStates'] as Map,
    );
    widget.tab?.filesChanged();
    anchor = null;
    attachedRange = null;
    assistantUi.clear();
    agent.reset();
    setState(_clearReviews);
  }

  Future<Map<String, dynamic>> previewTemplate(OfficeTemplate template) async {
    final lease = await templates.acquire(template);
    try {
      return await model.core.call({
        'op': 'inspectTemplate',
        'path': lease.path,
      });
    } finally {
      await lease.close();
    }
  }

  Future<OfficeTemplate?> browseTemplate(OfficeTemplate? previous) async {
    final selected = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'Word and Excel templates',
          extensions: ['dotx', 'xltx'],
        ),
      ],
    );
    if (selected == null) return null;
    await model.core.call({'op': 'inspectTemplate', 'path': selected.path});
    await templates.remember(selected.path, previousPath: previous?.file?.path);
    return templates.entries.firstWhere((e) => e.file?.path == selected.path);
  }

  Future<void> newFromTemplate() async {
    final choice = await showDialog<TemplateSelection>(
      context: context,
      builder: (_) => TemplateGallery(
        library: templates,
        preview: previewTemplate,
        browse: browseTemplate,
        libraryError: _templateError,
      ),
    );
    if (choice == null || !mounted) return;
    final lease = await templates.acquire(choice.template);
    try {
      if (choice.edit) {
        await openPath(lease.path, previousPath: choice.template.file?.path);
        return;
      }
      if (await confirmWorkingFiles() == LeaveFilesDecision.cancel) return;
      await preserveCurrent(reason: 'Before creating from a template');
      await workingFiles.prepareChange();
      late Map initialFileStates;
      late String createdKind;
      try {
        await model.mutate({
          'op': 'newFromTemplate',
          'path': lease.path,
          'expectedFingerprint': choice.fingerprint,
        }, refreshDocument: true);
        initialFileStates = model.snapshot['initialFileStates'] as Map;
        createdKind = model.snapshot['newFileKind'] as String;
        await model.flush();
      } catch (_) {
        await workingFiles.cancelChange();
        rethrow;
      }
      await workingFiles.reset(
        model.workspace['id'] as String,
        workspace: model.workspace,
        fileStates: initialFileStates,
      );
      widget.tab?.filesChanged();
      spreadsheet = createdKind == 'xlsx';
      sheetId = model.sheets.first['id'];
      anchor = null;
      attachedRange = null;
      assistantUi.clear();
      agent.reset();
      setState(_clearReviews);
      if (choice.template.file != null) {
        try {
          await templates.remember(
            lease.path,
            previousPath: choice.template.file!.path,
          );
        } catch (e) {
          notice(
            'Created the file. Its template location could not be updated: $e',
          );
        }
      }
    } finally {
      await lease.close();
    }
  }

  Future<void> saveAsTemplate() async {
    await flush();
    final format = spreadsheet ? 'xltx' : 'dotx';
    if (!await confirmExportImpacts(format)) return;
    final destination = await getSaveLocation(
      suggestedName: '${model.workspace['title']}.$format',
      acceptedTypeGroups: [
        XTypeGroup(
          label: spreadsheet ? 'Excel template' : 'Word template',
          extensions: [format],
        ),
      ],
    );
    if (destination == null) return;
    await flush();
    final path = destination.path.toLowerCase().endsWith('.$format')
        ? destination.path
        : '${destination.path}.$format';
    final saved = await model.core.call({
      'op': 'exportOffice',
      'format': format,
      'path': path,
    });
    final active = activeWorkingFile;
    if (active != null &&
        File(active.path).absolute.uri.normalizePath() ==
            File(path).absolute.uri.normalizePath()) {
      await _rememberWorkingFile(
        active.kind,
        path,
        saved['revision'] as int,
        contentSignature: saved['contentSignature'] as String,
        fingerprint: saved['fingerprint'] as String,
      );
    }
    try {
      await templates.remember(path);
    } catch (e) {
      notice('Template saved. It could not be added to your library: $e');
      return;
    }
    notice('Template saved. Find it in New from template.');
  }

  /// Export PDF (D05.04): the document as the page preview lays it out.
  Future<void> exportPdf() async {
    if (spreadsheet) {
      notice('PDF export is available for documents.');
      return;
    }
    await flush();
    final dest = await getSaveLocation(
      suggestedName: suggestedSaveName(
        model.workspace['title'] as String,
        'pdf',
        source: activeWorkingFile,
        macOS: _usesAppKit,
      ),
      acceptedTypeGroups: const [
        XTypeGroup(label: 'PDF', extensions: ['pdf']),
      ],
    );
    if (dest == null || !mounted) return;
    final path = dest.path.toLowerCase().endsWith('.pdf')
        ? dest.path
        : '${dest.path}.pdf';
    await exportDocumentPdf(
      model,
      path,
      locale: Localizations.maybeLocaleOf(context),
    );
    notice('Saved ${File(path).uri.pathSegments.last}.');
  }

  Future<void> exportCsv() async {
    await flush();
    if (!mounted || !spreadsheet) return;
    final id = sheetId;
    final session = model.documentSession;
    final revision = model.revision;
    final sheet = currentSheet['name'] as String;
    final options = await chooseCsvOptions(context, sheet);
    if (!mounted || options == null) return;
    final ext = options.extension;
    final destination = await getSaveLocation(
      suggestedName: '$sheet.$ext',
      acceptedTypeGroups: [
        XTypeGroup(label: ext.toUpperCase(), extensions: [ext]),
      ],
    );
    if (destination == null || !mounted) return;
    await flush();
    if (!mounted ||
        session != model.documentSession ||
        sheetId != id ||
        !spreadsheet ||
        model.revision != revision) {
      throw StateError('The sheet changed. Review it and export again.');
    }
    final path = destination.path.toLowerCase().endsWith('.$ext')
        ? destination.path
        : '${destination.path}.$ext';
    final result = await model.core.call({
      'op': 'exportCsv',
      'sheetId': id,
      'baseRevision': revision,
      'path': path,
      'delimiter': options.delimiter,
      'bom': options.bom,
      'protectText': options.protect,
    });
    final protected = result['protected'] as int;
    notice(
      'Exported $sheet to ${File(path).uri.pathSegments.last}.'
      '${protected == 0 ? '' : ' Protected $protected text values.'}',
    );
  }

  Future<void> export() async {
    await flush();
    final ext = spreadsheet ? 'xlsx' : 'docx';
    if (!await confirmExportImpacts(ext)) return;
    final dest = await getSaveLocation(
      suggestedName: '${model.workspace['title']}.$ext',
      acceptedTypeGroups: [
        XTypeGroup(
          label: spreadsheet ? 'Excel workbook' : 'Word document',
          extensions: [ext],
        ),
      ],
    );
    if (dest != null) {
      await model.core.call({
        'op': 'exportOffice',
        'format': ext,
        'path': dest.path,
      });
      await recordRecentFile(WorkingFileKind.values.byName(ext), dest.path);
      notice(
        'Saved .$ext. Check Compatibility for supported and preserved features.',
      );
    }
  }

  // A live block belongs to the document and follows a move. An assistant
  // attachment is a snapshot chosen for a specific request. Never rebind it
  // silently or offer to refresh a source that was just cleared.
  void _afterMove(Map<String, dynamic> action) {
    anchor = null;
    final source = attachedRange;
    if (source == null || source['sheetId'] != action['fromSheetId']) return;
    final old = parseTarget(action['fromRange'] as String);
    final range = parseTarget(source['range'] as String);
    if (old == null ||
        range == null ||
        old.bottom < range.top ||
        old.top > range.bottom ||
        old.right < range.left ||
        old.left > range.right) {
      return;
    }
    setState(() => attachedRange = null);
    if (assistantUi.surfaces.contains('workbook')) {
      assistantUi.close('workbook');
    }
    notice(
      'The attached cells moved. Choose Use workbook to attach their new location.',
    );
  }

  void openSource(String id, String range) {
    guard(() async {
      await sheetKey.currentState?.flush();
      if (!model.sheets.any((sheet) => sheet['id'] == id)) {
        throw StateError('The source worksheet is unavailable.');
      }
      final target = parseTarget(range);
      if (target == null || target.sheetName != null) {
        throw StateError('The source range is unavailable.');
      }
      if (!mounted) return;
      setState(() {
        sheetId = id;
        spreadsheet = true;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || sheetId != id) return;
        sheetKey.currentState?.selectTarget(target);
      });
    });
  }

  Future<void> contextAction(String action) async {
    if (action == 'comment') {
      await showComments(add: true);
      return;
    }
    if (action == 'proofread') {
      showWritingEditor();
      return;
    }
    if (action == 'grammar') {
      await checkGrammarWithAi(false);
      return;
    }
    await flush();
    anchor = DocumentAnchor.capture(
      editor,
      model.revision,
      model.workspace['id'],
    );
    if (action == 'workbook') {
      await attachWorkbook();
      return;
    }
    setState(() {
      searchPanel = false;
      writingPanel = false;
    });
    assistantUi.showChoices(
      id: 'selection',
      title: anchor!.text.isEmpty
          ? 'Choose an action for this document'
          : 'Selected passage: “${anchor!.text.length > 160 ? '${anchor!.text.substring(0, 160)}…' : anchor!.text}”',
      choices: [
        ('Use workbook figures', 'source'),
        ('Rewrite for clarity', 'rewrite'),
        ('Summarize this passage', 'summarize'),
        ('Suggest improvements', 'review'),
        ('Check grammar with AI', 'grammar'),
      ],
    );
  }

  Future<void> attachWorkbook() async {
    await flush();
    anchor = DocumentAnchor.capture(
      editor,
      model.revision,
      model.workspace['id'],
    );
    var selected = sheetId;
    final range = TextEditingController(
      text: attachedRange?['range'] ?? (spreadsheet ? selectedCell : 'A3:D9'),
    );
    String? validation;
    Map<String, dynamic>? result;
    if (!mounted) return;
    result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('Use workbook data'),
          content: SizedBox(
            width: 650,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Choose the figures your assistant should use. Linked blocks update when these cells change.',
                  ),
                  const SizedBox(height: 18),
                  DropdownButtonFormField<String>(
                    initialValue: selected,
                    items: [
                      for (final sheet in model.sheets)
                        DropdownMenuItem(
                          value: sheet['id'] as String,
                          child: Text(sheet['name']),
                        ),
                    ],
                    onChanged: (value) => update(() => selected = value!),
                    decoration: const InputDecoration(
                      labelText: 'Worksheet',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  draftTextField(
                    key: const Key('source-range'),
                    controller: range,
                    onChanged: (_) => update(() => validation = null),
                    decoration: InputDecoration(
                      labelText: 'Cell range',
                      hintText: 'A3:D9',
                      errorText: validation,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  WorkbookBlock(
                    model: model,
                    attributes: {
                      'sheetId': selected,
                      'range': range.text,
                      'title': 'Source preview',
                    },
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const Key('attach-range'),
              onPressed: () {
                try {
                  rangeValues({}, range.text);
                  Navigator.pop(context, {
                    'sheetId': selected,
                    'range': range.text.toUpperCase(),
                  });
                } catch (e) {
                  update(() => validation = e.toString());
                }
              },
              child: const Text('Use this range'),
            ),
          ],
        ),
      ),
    );
    range.dispose();
    if (result == null) return;
    final data = await model.core.call({'op': 'readRange', ...result});
    setState(() {
      attachedRange = data;
      searchPanel = false;
      writingPanel = false;
    });
    assistantUi.showChoices(
      id: 'workbook',
      title:
          '${data['sheetName']}!${data['range']} attached. How should we use it?',
      choices: [
        ('Write into selected passage', 'draft_from_source'),
        ('Explain these figures', 'explain_source'),
        ('Insert linked table', 'insert_table'),
        ('Insert linked chart', 'insert_chart'),
      ],
    );
  }

  Future<void> _uiAction(Map<String, dynamic> action) async {
    if (agent.busy) {
      notice('Wait for the assistant to finish, or stop it first.');
      return;
    }
    final name = action['name'];
    if (name == 'grammar') {
      await checkGrammarWithAi(false);
      return;
    }
    if (name == 'source') {
      await attachWorkbook();
      return;
    }
    if (name == 'insert_table' || name == 'insert_chart') {
      await flush();
      final source = attachedRange;
      if (source == null) throw StateError('Attach a workbook range first.');
      _request = _captureRequest('');
      await _tool('propose_changes', {
        'baseRevision': model.revision,
        'summary':
            'Insert a live ${name == 'insert_chart' ? 'chart' : 'table'} from ${source['sheetName']}!${source['range']}.',
        'linkedBlock': {
          'sheetId': source['sheetId'],
          'range': source['range'],
          'title': '${source['sheetName']} · ${source['range']}',
          'mode': name == 'insert_chart' ? 'chart' : 'table',
        },
      });
      return;
    }
    prompt.text = switch (name) {
      'rewrite' =>
        'Rewrite the selected passage for clarity. Preserve the meaning. Use replaceSelection and show a proposal.',
      'summarize' =>
        'Summarize the selected passage. Use replaceSelection and show a proposal.',
      'review' =>
        'Review the selected passage and suggest improvements without changing it.',
      'draft_from_source' =>
        'Use the attached workbook range to rewrite the selected passage with accurate figures. Read the source cells, cite the worksheet and range in the text, and propose replaceSelection. If the selection is empty, append a paragraph.',
      'explain_source' =>
        'Explain the attached workbook range. Include source references and flag missing or uncertain values. Do not change anything.',
      _ =>
        'I chose an assistant control: ${jsonEncode(action)}. Read current context before any proposal.',
    };
    await send(preserveAnchor: true);
  }

  Future<void> compatibility() async {
    await flush();
    final inventory = await model.core.call({'op': 'compatibilityReport'});
    if (!mounted) return;
    final reports = [
      model.workspace['officeDocument']?['report'],
      model.workspace['officeWorkbook']?['report'],
    ].whereType<Map>();
    final contents = (inventory['reports'] as List? ?? const [])
        .whereType<Map>();
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Office compatibility'),
        content: SizedBox(
          width: 600,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'DOCX and XLSX import and export are available. Full Microsoft Office fidelity is not yet complete.',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 12),
                const Text(
                  'Unchanged imported files export byte for byte. Edited files retain untouched package parts. Folio does not yet reproduce Word pagination, embedded objects, Excel charts, pivot tables, or every formula. Advanced content may be preserved without being displayed.',
                ),
                const SizedBox(height: 12),
                const Text(
                  'Limits: 32 MB per Office file, 30 worksheets, 100,000 populated cells per sheet. Legacy .doc/.xls, encrypted files, VBA execution and real-time coauthoring are not supported.',
                ),
                for (final report in contents) ...[
                  const Divider(),
                  CompatibilityReportView(report: report),
                ],
                for (final report in reports) ...[
                  const Divider(),
                  Text(
                    '${report['format'].toString().toUpperCase()} · ${report['preservedParts']} package parts retained',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  for (final warning in report['warnings'])
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text('• $warning'),
                    ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> rename() async {
    var draft = model.workspace['title'] as String;
    final title = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Workspace name'),
        content: draftTextField(
          initialValue: draft,
          onChanged: (value) => draft = value,
          autofocus: true,
          maxLength: 100,
          onSubmitted: (s) => Navigator.pop(context, s),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, draft),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (title != null && title.trim().isNotEmpty) {
      await model.mutate({'op': 'title', 'title': title.trim()});
    }
  }

  Future<void> send({
    bool preserveAnchor = false,
    GrammarScope? grammar,
  }) async {
    final text = prompt.text.trim();
    if (text.isEmpty ||
        agent.busy ||
        _sending ||
        _leavingWorkspace ||
        _applying) {
      return;
    }
    if (text.length > 20000) {
      notice('Shorten the request to 20,000 characters before sending.');
      return;
    }
    _sending = true;
    try {
      await flush();
      if (!mounted || _leavingWorkspace) return;
      if (!preserveAnchor) {
        if (_refreshedGrammar?.prompt == text) {
          grammar = _refreshedGrammar!.scope;
        }
        if (!spreadsheet) {
          anchor = DocumentAnchor.capture(
            editor,
            model.revision,
            model.workspace['id'],
          );
        }
      }
      final request = _request = _captureRequest(text, grammar: grammar);
      _checkRequest(request);
      if (grammar != null && request.captureWriting(editor).blocks.isEmpty) {
        _request = null;
        notice(
          'Select some editable text or click in a paragraph to check grammar.',
        );
        return;
      }
      _blocked = null;
      _refreshedGrammar = null;
      _reviewingAssistantForms = false;
      if (prompt.text.trim() == text) prompt.clear();
      await agent.send(text, proofreadOnly: grammar != null);
    } finally {
      _sending = false;
    }
  }

  Future<void> switchMode(bool value) async {
    await sheetKey.currentState?.flush();
    if (!mounted) return;
    setState(() => spreadsheet = value);
    _restoreFileFocus(null);
  }

  Map get currentSheet => model.sheets.firstWhere((s) => s['id'] == sheetId);

  Future<void> showSearch([bool replace = false]) async {
    final selection = editor.selection;
    final plain = editor.document.toPlainText();
    final initial =
        !spreadsheet &&
            selection.isValid &&
            !selection.isCollapsed &&
            selection.end <= plain.length
        ? plain.substring(selection.start, selection.end)
        : null;
    await flush();
    if (!mounted) return;
    setState(() {
      searchPanel = true;
      writingPanel = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      searchKey.currentState?.focusQuery(replace: replace, initial: initial);
    });
  }

  Future<void> addWatch({String? range}) async {
    if (!spreadsheet || _leavingWorkspace) return;
    final scope = (model.workspace['id'], model.documentEpoch, sheetId);
    final selection =
        range ?? sheetKey.currentState?.selectedRange ?? selectedCell;
    await flush();
    if (!mounted ||
        scope != (model.workspace['id'], model.documentEpoch, sheetId)) {
      return;
    }
    final revision = model.revision;
    final added = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AddWatchDialog(
        sheets: model.sheets,
        sheetId: sheetId,
        range: selection,
        onAdd: (id, range) async {
          if (scope.$1 != model.workspace['id'] ||
              scope.$2 != model.documentEpoch ||
              revision != model.revision) {
            throw StateError(
              'The workbook changed. Close Add watch and select the cells again.',
            );
          }
          await model.mutate({
            'op': 'cellWatches',
            'workspaceId': scope.$1,
            'baseRevision': revision,
            'action': 'add',
            'sheetId': id,
            'range': range,
          });
        },
      ),
    );
    if (mounted && added == true) setState(() => watchPanel = true);
    sheetKey.currentState?.gridFocus.requestFocus();
  }

  Future<void> removeWatches(List<Map<String, dynamic>> cells) async {
    final scope = (model.workspace['id'], model.documentEpoch);
    await flush();
    if (!mounted || scope != (model.workspace['id'], model.documentEpoch)) {
      throw StateError('The workbook changed. Select the watches again.');
    }
    await model.mutate({
      'op': 'cellWatches',
      'workspaceId': scope.$1,
      'baseRevision': model.revision,
      'action': 'remove',
      'cells': cells,
    });
  }

  Future<void> openWatchedCell(
    String id,
    String address, {
    bool inspect = false,
  }) async {
    final scope = (model.workspace['id'], model.documentEpoch);
    await flush();
    if (!mounted || scope != (model.workspace['id'], model.documentEpoch)) {
      return;
    }
    if (!model.sheets.any(
      (s) => s['id'] == id && s['cellWatches']?[address] == true,
    )) {
      return;
    }
    setState(() {
      sheetId = id;
      spreadsheet = true;
    });
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || scope != (model.workspace['id'], model.documentEpoch)) {
      return;
    }
    final (r, c) = parseCell(address);
    if (await sheetKey.currentState?.select(r, c, extend: false) == true &&
        inspect) {
      await showFormulaInspector(address);
    }
  }

  Future<void> showScenarios() async {
    if (!spreadsheet || _leavingWorkspace) return;
    final scope = (model.workspace['id'], model.documentEpoch, sheetId);
    final selection = selectedCell;
    await flush();
    if (!mounted ||
        scope != (model.workspace['id'], model.documentEpoch, sheetId)) {
      return;
    }
    var revision = model.revision;
    bool current() =>
        mounted &&
        !_leavingWorkspace &&
        scope.$1 == model.workspace['id'] &&
        scope.$2 == model.documentEpoch &&
        revision == model.revision;
    final result = await showDialog<String>(
      context: context,
      builder: (_) => ScenarioManager(
        sheets: () => model.sheets,
        sheetId: scope.$3,
        selection: selection,
        changes: model,
        isCurrent: current,
        onBrowseSource: () async {
          final file = await openFile(
            acceptedTypeGroups: const [
              XTypeGroup(
                label: 'Excel workbooks',
                extensions: ['xlsx', 'xltx'],
              ),
            ],
          );
          if (file == null) return null;
          if (!current()) {
            throw StateError('The workbook changed. Reopen Scenario Manager.');
          }
          final source = await model.core.call({
            'op': 'inspectScenarioSource',
            'path': file.path,
            'sheetId': scope.$3,
            'workspaceId': scope.$1,
            'baseRevision': revision,
          });
          return {...source, 'name': file.name};
        },
        onRead: (request) async {
          if (!current()) {
            throw StateError('The workbook changed. Reopen Scenario Manager.');
          }
          return model.core.call({
            ...request,
            'workspaceId': scope.$1,
            'baseRevision': revision,
          });
        },
        onCommand: (request) async {
          if (!current()) {
            throw StateError('The workbook changed. Reopen Scenario Manager.');
          }
          await model.mutate({
            ...request,
            'workspaceId': scope.$1,
            'baseRevision': revision,
          });
          if (!mounted ||
              scope.$1 != model.workspace['id'] ||
              scope.$2 != model.documentEpoch) {
            throw StateError('The active workbook changed.');
          }
          revision = model.revision;
        },
      ),
    );
    if (!mounted) return;
    if (result == 'summary' && current()) {
      setState(() {
        sheetId = model.sheets.last['id'] as String;
        selectedCell = 'A1';
      });
    }
    sheetKey.currentState?.gridFocus.requestFocus();
  }

  Future<void> showGoalSeek() async {
    if (!spreadsheet || _leavingWorkspace) return;
    final scope = (model.workspace['id'], model.documentEpoch, sheetId);
    final address =
        sheetKey.currentState?.selected ?? selectedCell.split(':').first;
    await flush();
    if (!mounted ||
        scope != (model.workspace['id'], model.documentEpoch, sheetId)) {
      return;
    }
    final revision = model.revision,
        generation = model.snapshot['evaluatedCells'];
    bool current() =>
        mounted &&
        !_leavingWorkspace &&
        scope.$1 == model.workspace['id'] &&
        scope.$2 == model.documentEpoch &&
        revision == model.revision &&
        generation == model.snapshot['evaluatedCells'];
    await showDialog<bool>(
      context: context,
      builder: (_) => GoalSeekDialog(
        sheets: model.sheets,
        sheetId: sheetId,
        address: address,
        changes: model,
        isCurrent: current,
        onCall: (request) async {
          if (request['op'] != 'goalSeekCancel' && !current()) {
            throw StateError('The workbook changed. Reopen Goal Seek.');
          }
          return model.core.call({
            'workspaceId': scope.$1,
            'baseRevision': revision,
            'calculationGeneration': generation,
            ...request,
          });
        },
        onApply: (request) async {
          if (!current()) {
            throw StateError('The workbook changed. Run Goal Seek again.');
          }
          await model.mutate(request);
        },
      ),
    );
    if (mounted) sheetKey.currentState?.gridFocus.requestFocus();
  }

  int get sheetErrorCount =>
      (model.snapshot['cellErrorCounts'] as Map?)?[sheetId] as int? ?? 0;

  Future<void> showIterationOptions() async {
    if (!spreadsheet || _leavingWorkspace) return;
    final opened = model.documentEpoch;
    bool active() =>
        mounted &&
        !_leavingWorkspace &&
        spreadsheet &&
        opened == model.documentEpoch;
    await flush();
    if (!mounted || !active()) return;
    final epoch = model.snapshot['epoch'];
    final target = await showDialog<Map>(
      context: context,
      barrierDismissible: false,
      builder: (_) => IterationDialog(model: model),
    );
    if (!active()) return;
    if (target != null && model.snapshot['epoch'] == epoch) {
      setState(() => sheetId = target['sheetId']);
      await WidgetsBinding.instance.endOfFrame;
      if (!active() || model.snapshot['epoch'] != epoch) return;
      final (row, column) = parseCell(target['address']);
      await sheetKey.currentState?.select(row, column, extend: false);
    }
    if (active()) sheetKey.currentState?.gridFocus.requestFocus();
  }

  Future<void> showFormulaProblems() async {
    if (!spreadsheet || _leavingWorkspace) return;
    final id = sheetId, opened = model.documentEpoch;
    bool active() =>
        mounted &&
        !_leavingWorkspace &&
        spreadsheet &&
        id == sheetId &&
        opened == model.documentEpoch;
    await flush();
    if (!mounted || !active()) return;
    final epoch = model.snapshot['epoch'];
    final result = await showDialog<Map>(
      context: context,
      barrierDismissible: false,
      builder: (_) => FormulaProblems(
        model: model,
        sheetId: id,
        name: currentSheet['name'] as String,
      ),
    );
    if (!active()) return;
    final address = result?['address'] as String?;
    if (address != null && model.snapshot['epoch'] == epoch) {
      final (row, column) = parseCell(address);
      await sheetKey.currentState?.select(row, column, extend: false);
    }
    if (active()) sheetKey.currentState?.gridFocus.requestFocus();
  }

  Future<void> showFormulaInspector(String address) async {
    if (!spreadsheet || _leavingWorkspace) return;
    final requestedSheet = sheetId, requestedEpoch = model.documentEpoch;
    await flush();
    if (!mounted ||
        requestedSheet != sheetId ||
        requestedEpoch != model.documentEpoch) {
      return;
    }
    final workspaceId = model.workspace['id'], revision = model.revision;
    final generation = model.snapshot['evaluatedCells'];
    bool isCurrent() =>
        mounted &&
        !_leavingWorkspace &&
        model.workspace['id'] == workspaceId &&
        model.revision == revision &&
        model.documentEpoch == requestedEpoch &&
        model.snapshot['evaluatedCells'] == generation;
    void checkCurrent() {
      if (!isCurrent()) {
        throw StateError('The workbook changed. Reopen Formula inspector.');
      }
    }

    final target = await showDialog<Map>(
      context: context,
      builder: (_) => FormulaInspector(
        sheetId: requestedSheet,
        address: address,
        changes: model,
        isCurrent: isCurrent,
        onRead: (request) async {
          checkCurrent();
          final result = await model.core.call({
            'op': 'formulaAudit',
            'workspaceId': workspaceId,
            'baseRevision': revision,
            'calculationGeneration': generation,
            ...request,
          });
          checkCurrent();
          return result;
        },
      ),
    );
    if (!mounted) return;
    if (target == null) {
      sheetKey.currentState?.gridFocus.requestFocus();
      return;
    }
    checkCurrent();
    setState(() => sheetId = target['sheetId']);
    await WidgetsBinding.instance.endOfFrame;
    checkCurrent();
    final range = (target['range'] as String).split(':');
    final (r1, c1) = parseCell(range.first);
    final (r2, c2) = parseCell(range.last);
    final view = sheetKey.currentState;
    if (await view?.select(r1, c1, extend: false) == true && range.length > 1) {
      checkCurrent();
      await view?.select(r2, c2, extend: true, shiftPressed: true);
    }
  }

  Future<void> showSheetReviews({String? kind, String? address}) async {
    if (!spreadsheet || _leavingWorkspace) return;
    await flush();
    if (!mounted) return;
    final workspaceId = model.workspace['id'];
    var revision = model.revision;
    final targetSheetId = sheetId;
    final targetAddress = address ?? selectedCell.split(':').first;
    void checkCurrent() {
      if (model.workspace['id'] != workspaceId || model.revision != revision) {
        throw StateError(
          'The workbook changed. Close Comments & notes and reopen it.',
        );
      }
    }

    final target = await showDialog<Map>(
      context: context,
      barrierDismissible: false,
      builder: (_) => SheetReviewsDialog(
        workbook: model.workspace,
        sheetId: targetSheetId,
        address: targetAddress,
        newKind: kind,
        onChange: (request) async {
          checkCurrent();
          await model.mutate({
            'op': 'sheetReview',
            'workspaceId': workspaceId,
            'baseRevision': revision,
            ...request,
          });
          revision = model.revision;
          return model.workspace;
        },
        onHistory: (redo) async {
          checkCurrent();
          await model.mutate({'op': redo ? 'redo' : 'undo'});
          revision = model.revision;
          return model.workspace;
        },
      ),
    );
    if (!mounted) return;
    if (target != null) {
      checkCurrent();
      setState(() => sheetId = target['sheetId']);
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      final (r, c) = parseCell(target['address']);
      await sheetKey.currentState?.select(r, c, extend: false);
    } else {
      sheetKey.currentState?.gridFocus.requestFocus();
    }
  }

  Future<void> discardUnrecordedEdits() async {
    if (_documentError == null || _discardingDocumentEdits) return;
    setState(() => _discardingDocumentEdits = true);
    editor.readOnly = true;
    try {
      await _documentPending.catchError((Object _) {});
      await _historyPending.catchError((Object _) {});
      _historyInput = null;
      _rejectedInput = null;
      _inputChange = null;
      _documentPending = Future.value();
      _historyPending = Future.value();
      _documentEditSerial++;
      _documentError = null;
      await model.restoreCommittedDocument();
    } finally {
      if (mounted) setState(() => _discardingDocumentEdits = false);
      editor.readOnly = recordingNeedsAuthor;
    }
  }

  Future<void> showTrackingSettings({bool? enabled}) async {
    if (spreadsheet ||
        _leavingWorkspace ||
        _trackingBusy ||
        ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    _trackingBusy = true;
    try {
      await flush();
      final data = await model.core.call({'op': 'documentRevisions'});
      if (!mounted) return;
      final settings = Map<String, dynamic>.from(data['tracking'] as Map);
      final first = (settings['author'] as String).isEmpty;
      if (first) {
        settings['formatting'] = data['sourceRecording']?['formatting'] ?? true;
      }
      settings['enabled'] = enabled ?? (first ? true : settings['enabled']);
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => DocumentTrackingDialog(
          settings: settings,
          unavailableReason: data['protected'] == true
              ? 'This document has enforced editing protection. Change its protection in Word first.'
              : data['recordingReason'] as String?,
          onApply: (request) async {
            await model.mutate({
              'op': 'documentTracking',
              'workspaceId': data['workspaceId'],
              'baseRevision': data['baseRevision'],
              ...request,
            }, refreshDocument: true);
          },
        ),
      );
    } finally {
      _trackingBusy = false;
    }
  }

  Future<void> toggleTracking() async {
    if (spreadsheet ||
        _leavingWorkspace ||
        _trackingBusy ||
        ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    if (recording == null) return showTrackingSettings(enabled: true);
    _trackingBusy = true;
    try {
      await flush();
      await model.mutate({
        'op': 'documentTracking',
        'workspaceId': model.workspace['id'],
        'baseRevision': model.revision,
        'author': recording!['author'],
        'enabled': recording!['enabled'] != true,
        'formatting': recording!['formatting'],
      }, refreshDocument: true);
    } finally {
      _trackingBusy = false;
    }
  }

  Future<void> showPageSetup({bool columns = false}) async {
    if (spreadsheet || _leavingWorkspace) return;
    await flush();
    final selection = editor.selection;
    final data = await model.core.call({'op': 'documentPageSetup'});
    if (!mounted) return;
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => columns
          ? DocumentColumnsDialog(
              data: data,
              initialSection: pageSectionAtSelection(
                model.workspace['document'] as Map,
                selection,
              ),
            )
          : DocumentPageSetupDialog(
              data: data,
              initialSection: pageSectionAtSelection(
                model.workspace['document'] as Map,
                selection,
              ),
            ),
    );
    if (result == null || !mounted) return;
    await flush();
    await model.mutate({
      'op': 'documentPageSetupApply',
      ...result,
      'workspaceId': data['workspaceId'],
      'baseRevision': data['baseRevision'],
    }, refreshDocument: true);
    if (mounted && selection.end < editor.document.length) {
      editor.updateSelection(selection, q.ChangeSource.local);
    }
  }

  Object get _pageVersion => (
    model.workspace['id'],
    model.documentSession,
    model.revision,
    model.documentEpoch,
    _documentEditSerial,
  );

  Future<DocumentPageIndex?> _readPages(Locale? locale) async {
    final version = _pageVersion;
    bool current() =>
        mounted &&
        widget.active &&
        !spreadsheet &&
        !_leavingWorkspace &&
        !_reviewingDocument &&
        version == _pageVersion;
    await _documentPending;
    await _historyPending;
    if (!current()) return null;
    final snapshot = await model.core.call({'op': 'documentPagePreview'});
    if (!current() ||
        snapshot['workspaceId'] != model.workspace['id'] ||
        snapshot['baseRevision'] != model.revision) {
      return null;
    }
    return DocumentPageIndex.build(
      snapshot,
      model.workspace['document'] as Map,
      locale: locale,
    );
  }

  void _changeDraftView(bool draft) {
    if (_reviewingDocument || draft == _draftView) return;
    final selection = editor.selection;
    setState(() => _draftView = draft);
    documentKey.currentState?.requestEditorFocus();
    if (selection.isValid) {
      documentKey.currentState?.revealCaret(selection.extentOffset);
    }
  }

  Future<void> showPagePreview({int initialPage = 1}) async {
    if (spreadsheet || _leavingWorkspace) return;
    await flush();
    if (!mounted || !widget.active || spreadsheet) return;
    final version = _pageVersion;
    final snapshot = await model.core.call({'op': 'documentPagePreview'});
    if (!mounted ||
        version != _pageVersion ||
        !widget.active ||
        spreadsheet ||
        ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (_) => DocumentPagePreview(
        snapshot: snapshot,
        model: model,
        initialPage: initialPage,
      ),
    );
  }

  Future<void> showWordCount() async {
    if (spreadsheet || _leavingWorkspace) return;
    await flush();
    if (!mounted || !widget.active || spreadsheet) return;
    final version = _pageVersion;
    final range = editor.selection;
    final delta = editor.document.toDelta();
    final selection = selectedParagraphs(delta, range);
    final document = selection == null
        ? documentParagraphs(deltaToDocument(delta))
        : <String>[];
    final notes = selection == null
        ? notesParagraphs(await model.core.call({'op': 'documentNotesText'}))
        : <String>[];
    Map? layout;
    if (selection == null) {
      try {
        layout = await model.core.call({'op': 'documentPagePreview'});
      } on StateError {
        // The engine can reject layout for a preserved object. Text still counts.
      } on FormatException {
        // Expose missing layout without hiding text statistics.
      }
    }
    if (!mounted ||
        spreadsheet ||
        !widget.active ||
        version != _pageVersion ||
        range != editor.selection ||
        ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (_) => DocumentWordCountDialog(
        document: document,
        notes: notes,
        selection: selection,
        layout: layout,
      ),
    );
  }

  Future<void> showHeaders() async {
    if (spreadsheet || _leavingWorkspace) return;
    await flush();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => DocumentHeadersDialog(
        model: model,
        body: model.workspace['document'] as Map,
        initialSection: pageSectionAtSelection(
          model.workspace['document'] as Map,
          editor.selection,
        ),
        read: (target) async {
          await flush();
          return model.core.call({'op': 'documentHeaders', ...target});
        },
        apply: (request) async {
          await flush();
          await model.mutate({
            'op': 'documentHeadersApply',
            ...request,
          }, refreshDocument: true);
        },
      ),
    );
  }

  Future<void> showSectionBreaks() async {
    if (spreadsheet || _leavingWorkspace) return;
    await flush();
    final selection = editor.selection;
    final index = DocumentBookmarkIndex(model.workspace['document'] as Map);
    final logical = selection.isValid && selection.isCollapsed
        ? index.logicalOffset(selection.start)
        : null;
    final paragraph = logical == null ? null : index.paragraph(logical);
    final target = <String, dynamic>{
      if (paragraph != null && !paragraph.embedded) ...{
        'path': paragraph.path,
        'offset': logical! - paragraph.start,
      },
    };
    final data = await model.core.call({
      'op': 'documentSectionContext',
      ...target,
    });
    if (_reviewingDocument) {
      data['canInsert'] = false;
      data['insertReason'] =
          'Return to editing to place an insertion point for a new section.';
    }
    if (!mounted) return;
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => DocumentSectionBreakDialog(data: data),
    );
    if (result == null || !mounted) return;
    await flush();
    await model.mutate({
      'op': 'documentSectionBreak',
      ...target,
      ...result,
      'workspaceId': data['workspaceId'],
      'baseRevision': data['baseRevision'],
    }, refreshDocument: true);
    if (mounted && result['action'] == 'insert') {
      editor.updateSelection(
        TextSelection.collapsed(
          offset: (selection.start + 1).clamp(0, editor.document.length - 1),
        ),
        q.ChangeSource.local,
      );
    }
  }

  Future<void> showDocumentReview() async {
    if (spreadsheet || _leavingWorkspace || _reviewingDocument) return;
    await flush();
    if (!mounted) return;
    FocusScope.of(context).unfocus();
    editor.readOnly = true;
    setState(() => _reviewingDocument = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _reviewingDocument) _workspaceFocus.requestFocus();
    });
  }

  Future<Map> readDocumentReview(String mode) async {
    await flush();
    final result = await model.core.call({
      'op': 'documentReviewView',
      'mode': mode,
    });
    if (result['workspaceId'] != model.workspace['id'] ||
        result['baseRevision'] != model.revision) {
      throw StateError(
        'The document changed while preparing this view. Retry to refresh it.',
      );
    }
    return result;
  }

  Future<void> showRevisions() async {
    if (spreadsheet || _leavingWorkspace) return;
    await flush();
    final data = await model.core.call({'op': 'documentRevisions'});
    if (!mounted) return;
    final workspaceId = data['workspaceId'];
    var revision = data['baseRevision'];
    void checkCurrent() {
      if (model.workspace['id'] != workspaceId || model.revision != revision) {
        throw StateError(
          'The document changed. Close Track Changes and reopen it.',
        );
      }
    }

    Future<Map> read() async {
      revision = model.revision;
      return model.core.call({'op': 'documentRevisions'});
    }

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => DocumentRevisionsDialog(
        data: data,
        onChange: (request) async {
          checkCurrent();
          await model.mutate({
            'op': 'documentRevision',
            'workspaceId': workspaceId,
            'baseRevision': revision,
            ...request,
          }, refreshDocument: true);
          return read();
        },
        onHistory: (redo) async {
          checkCurrent();
          await model.mutate({
            'op': redo ? 'redo' : 'undo',
          }, refreshDocument: true);
          return read();
        },
      ),
    );
  }

  Future<void> showComments({bool add = false}) async {
    if (spreadsheet || _leavingWorkspace) return;
    await flush();
    if (!mounted) return;
    final workspaceId = model.workspace['id'];
    var revision = model.revision;
    final document = model.workspace['document'] as Map;
    final selection = DocumentBookmarkIndex(document).capture(editor.selection);
    void checkCurrent() {
      if (model.workspace['id'] != workspaceId || model.revision != revision) {
        throw StateError('The document changed. Close Comments and reopen it.');
      }
    }

    final id = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => DocumentCommentsDialog(
        document: document,
        selection: selection,
        newComment: add,
        onChange: (action) async {
          checkCurrent();
          await model.mutate({
            'op': 'documentComment',
            'workspaceId': workspaceId,
            'baseRevision': revision,
            ...action,
          });
          revision = model.revision;
          return model.workspace['document'];
        },
        onHistory: (redo) async {
          checkCurrent();
          await model.mutate({'op': redo ? 'redo' : 'undo'});
          revision = model.revision;
          return model.workspace['document'];
        },
      ),
    );
    if (!mounted || id == null) return;
    checkCurrent();
    final thread = documentComments(
      model.workspace['document'],
    ).where((t) => t['id'] == id).firstOrNull;
    if (thread == null) throw StateError('This comment no longer exists.');
    await documentKey.currentState?.revealBookmark(
      model.workspace['document'],
      thread,
    );
  }

  Future<void> showBookmarks() async {
    if (spreadsheet) return;
    await flush();
    if (!mounted) return;
    final selection = editor.selection;
    final workspaceId = model.workspace['id'];
    var revision = model.revision;
    final document = model.workspace['document'] as Map;
    final selected = DocumentBookmarkIndex(document).capture(selection);
    final name = await showDialog<String>(
      context: context,
      builder: (_) => DocumentBookmarksDialog(
        document: document,
        selection: selected,
        onChange: (action) async {
          if (model.workspace['id'] != workspaceId ||
              model.revision != revision) {
            throw StateError(
              'The document changed. Close Bookmarks and reopen it.',
            );
          }
          await model.mutate({
            'op': 'bookmark',
            'baseRevision': revision,
            'workspaceId': workspaceId,
            ...action,
          });
          revision = model.revision;
          return model.workspace['document'];
        },
      ),
    );
    if (!mounted || name == null) return;
    if (model.workspace['id'] != workspaceId || model.revision != revision) {
      throw StateError(
        'The document changed. Reopen Bookmarks to go to its current location.',
      );
    }
    final bookmark = documentBookmarks(
      model.workspace['document'],
    ).where((b) => b['name'] == name).firstOrNull;
    if (bookmark == null) throw StateError('This bookmark no longer exists.');
    await documentKey.currentState?.revealBookmark(
      model.workspace['document'],
      bookmark,
    );
  }

  Future<void> navigateSearch(SearchHit hit) async {
    if (hit.block != null) {
      documentKey.currentState?.reveal(hit.documentStart, hit.documentEnd);
    } else {
      await sheetKey.currentState?.flush();
      if (!mounted) return;
      setState(() => sheetId = hit.sheetId!);
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      final (row, col) = parseCell(hit.address!);
      await sheetKey.currentState?.select(
        row,
        col,
        requestFocus: false,
        extend: false,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    model.rowTextScaler = MediaQuery.textScalerOf(context);
    model.rowTextDirection = Directionality.of(context);
    _historyRouteCurrent = ModalRoute.of(context)?.isCurrent ?? true;
    _syncFileMenu();
    _syncHistoryMenu();
    return Shortcuts(
      shortcuts: {
        ...paneShortcuts,
        ...workspaceFileShortcuts(reserveControlShiftE: !spreadsheet),
        if (!spreadsheet) trackingShortcut: const ToggleTrackingIntent(),
        ...searchShortcuts,
        if (!spreadsheet) ...bookmarkShortcuts,
        if (!spreadsheet) ...wordCountShortcuts,
        if (!spreadsheet && !_reviewingDocument)
          const SingleActivator(
            LogicalKeyboardKey.keyG,
            control: true,
            alt: true,
          ): const GoToPageIntent(),
        ...commentShortcuts,
        if (spreadsheet)
          const SingleActivator(LogicalKeyboardKey.f2, shift: true):
              const NewNoteIntent(),
        if (spreadsheet)
          const SingleActivator(LogicalKeyboardKey.f9):
              const RecalculateIntent(),
        const SingleActivator(LogicalKeyboardKey.keyZ, meta: true):
            const UndoWorkspace(),
        const SingleActivator(LogicalKeyboardKey.keyZ, meta: true, shift: true):
            const UndoWorkspace(true),
      },
      child: Actions(
        actions: {
          PaneIntent: CallbackAction<PaneIntent>(
            onInvoke: (intent) {
              if (_navigationAllowed) _movePane(intent);
              return null;
            },
          ),
          KeyboardGuideIntent: CallbackAction<KeyboardGuideIntent>(
            onInvoke: (_) {
              if (_navigationAllowed) {
                unawaited(showKeyboardGuide(context, sheet: spreadsheet));
              }
              return null;
            },
          ),
          ToggleTrackingIntent: CallbackAction<ToggleTrackingIntent>(
            onInvoke: (_) {
              guard(toggleTracking);
              return null;
            },
          ),
          RecalculateIntent: CallbackAction<RecalculateIntent>(
            onInvoke: (_) {
              if (_leavingWorkspace) return null;
              guard(recalculate);
              return null;
            },
          ),
          NewCommentIntent: CallbackAction<NewCommentIntent>(
            onInvoke: (_) {
              if (!_leavingWorkspace) {
                guard(
                  () => spreadsheet
                      ? showSheetReviews(kind: 'comment')
                      : showComments(add: true),
                );
              }
              return null;
            },
          ),
          NewNoteIntent: CallbackAction<NewNoteIntent>(
            onInvoke: (_) {
              if (!_leavingWorkspace) {
                guard(() => showSheetReviews(kind: 'note'));
              }
              return null;
            },
          ),
          GoToPageIntent: CallbackAction<GoToPageIntent>(
            onInvoke: (_) {
              if (ModalRoute.of(context)?.isCurrent == true) {
                unawaited(_documentStatus.currentState?.goToPage());
              }
              return null;
            },
          ),
          WordCountIntent: CallbackAction<WordCountIntent>(
            onInvoke: (_) {
              if (_leavingWorkspace) return null;
              guard(showWordCount);
              return null;
            },
          ),
          BookmarksIntent: CallbackAction<BookmarksIntent>(
            onInvoke: (_) {
              if (_leavingWorkspace) return null;
              guard(showBookmarks);
              return null;
            },
          ),
          FindIntent: CallbackAction<FindIntent>(
            onInvoke: (intent) {
              if (_leavingWorkspace) return null;
              guard(() => showSearch(intent.replace));
              return null;
            },
          ),
          FindNextIntent: CallbackAction<FindNextIntent>(
            onInvoke: (intent) {
              if (_leavingWorkspace) return null;
              if (searchPanel) {
                searchKey.currentState?.next(intent.backwards);
              } else {
                guard(showSearch);
              }
              return null;
            },
          ),
          WorkspaceFileIntent: CallbackAction<WorkspaceFileIntent>(
            onInvoke: (intent) {
              if (_leavingWorkspace) return null;
              guard(() => fileCommand(intent.command));
              return null;
            },
          ),
          UndoWorkspace: CallbackAction<UndoWorkspace>(
            onInvoke: (intent) {
              if (_leavingWorkspace) return null;
              historyShortcut(intent.redo);
              return null;
            },
          ),
        },
        child: FocusScope(
          node: _workspaceFocus,
          onKeyEvent: _paneKey,
          autofocus: true,
          canRequestFocus: !_leavingWorkspace && !_applying,
          descendantsAreFocusable: !_leavingWorkspace && !_applying,
          child: AbsorbPointer(
            absorbing: _leavingWorkspace || _applying,
            child: Scaffold(
              body: Column(
                children: [
                  Container(
                    height: 52,
                    color: officeColor,
                    padding: const EdgeInsets.only(
                      left: macWindowControlsWidth,
                      right: 14,
                    ),
                    child: Row(
                      children: [
                        const Text(
                          'FOLIO',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1,
                          ),
                        ),
                        const SizedBox(width: 18),
                        if (spreadsheet)
                          commandButton(
                            key: const Key('calculate-now'),
                            tooltip: 'Recalculate workbook (F9)',
                            onPressed: () => guard(recalculate),
                            icon: const Icon(
                              Icons.calculate_outlined,
                              color: Colors.white,
                              size: 19,
                            ),
                          ),
                        commandButton(
                          tooltip: 'Save (⌘S / Ctrl+S)',
                          onPressed:
                              fileCommandEnabled(WorkspaceFileCommand.save)
                              ? () => guard(
                                  () => fileCommand(WorkspaceFileCommand.save),
                                )
                              : null,
                          icon: const Icon(
                            Icons.save_outlined,
                            color: Colors.white,
                            size: 19,
                          ),
                        ),
                        commandButton(
                          key: const Key('undo'),
                          tooltip: 'Undo',
                          onPressed: model.canUndo
                              ? () => guard(() => history(false))
                              : null,
                          icon: const Icon(
                            Icons.undo,
                            color: Colors.white,
                            size: 19,
                          ),
                        ),
                        commandButton(
                          key: const Key('redo'),
                          tooltip: 'Redo',
                          onPressed: model.canRedo
                              ? () => guard(() => history(true))
                              : null,
                          icon: const Icon(
                            Icons.redo,
                            color: Colors.white,
                            size: 19,
                          ),
                        ),
                        const SizedBox(width: 15),
                        Expanded(
                          child: InkWell(
                            key: const Key('workspace-rename'),
                            onTap: () => guard(rename),
                            child: Semantics(
                              button: true,
                              hint: 'Rename workspace',
                              child: Text(
                                '${widget.tab?.title ?? model.workspace['title']}  ·  ${spreadsheet ? 'Workbook' : 'Document'}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 13,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 260),
                          child: Tooltip(
                            message: fileSaveStatus,
                            child: Text(
                              fileSaveStatus,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 11,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 16),
                        TextButton(
                          onPressed:
                              fileCommandEnabled(WorkspaceFileCommand.export)
                              ? () => guard(
                                  () =>
                                      fileCommand(WorkspaceFileCommand.export),
                                )
                              : null,
                          child: Text(
                            spreadsheet ? 'Export Excel' : 'Export Word',
                            style: const TextStyle(color: Colors.white),
                          ),
                        ),
                      ],
                    ),
                  ).inWorkspacePane(WorkspacePane.quick),
                  Expanded(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _sidebar().inWorkspacePane(WorkspacePane.navigation),
                        Expanded(child: _workspace()),
                        SizedBox(
                          width: 360,
                          child: searchPanel
                              ? SearchPanel(
                                  key: searchKey,
                                  model: model,
                                  editor: editor,
                                  spreadsheet: spreadsheet,
                                  sheetId: sheetId,
                                  flush: flush,
                                  onNavigate: navigateSearch,
                                  onClose: _closeTaskPane,
                                )
                              : writingPanel
                              ? WritingPanel(
                                  controller: proofreading,
                                  onLearnWord: (issue) =>
                                      guard(() => _learnWord(issue)),
                                  onClose: _closeTaskPane,
                                  onSelect: (issue) => editor.updateSelection(
                                    TextSelection(
                                      baseOffset: issue.start,
                                      extentOffset: issue.end,
                                    ),
                                    q.ChangeSource.local,
                                  ),
                                  onFix: (issue, replacement) => guard(
                                    () => fixWriting(issue, replacement),
                                  ),
                                  onAi: (entire) =>
                                      guard(() => checkGrammarWithAi(entire)),
                                  guard: guard,
                                  aiBusy: agent.busy,
                                )
                              : _assistant(),
                        ).inWorkspacePane(WorkspacePane.task),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _badge(String s) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
    decoration: BoxDecoration(
      border: Border.all(color: line),
      borderRadius: BorderRadius.circular(4),
    ),
    child: Text(
      s,
      style: const TextStyle(fontSize: 8, letterSpacing: 1.3, color: muted),
    ),
  );
  Widget _sidebar() => Container(
    width: 62,
    decoration: const BoxDecoration(
      color: Color(0xfff5f6f8),
      border: Border(right: BorderSide(color: line)),
    ),
    child: Column(
      children: [
        const SizedBox(height: 12),
        commandButton(
          tooltip: 'Document',
          isSelected: !spreadsheet,
          onPressed: () => guard(() => switchMode(false)),
          icon: const Icon(Icons.description_outlined),
          selectedIcon: const Icon(Icons.description, color: Color(0xff185abd)),
        ),
        const Text('Word', style: TextStyle(fontSize: 9)),
        const SizedBox(height: 18),
        commandButton(
          tooltip: 'Workbook',
          isSelected: spreadsheet,
          onPressed: () => guard(() => switchMode(true)),
          icon: const Icon(Icons.grid_on),
          selectedIcon: const Icon(Icons.grid_on, color: Color(0xff107c41)),
        ),
        const Text('Sheets', style: TextStyle(fontSize: 9)),
        const SizedBox(height: 18),
        commandButton(
          tooltip: 'Open workspace or Office file (⌘O / Ctrl+O)',
          onPressed: fileCommandEnabled(WorkspaceFileCommand.open)
              ? () => guard(() => fileCommand(WorkspaceFileCommand.open))
              : null,
          icon: const Icon(Icons.folder_open),
        ),
        commandButton(
          tooltip: 'New workspace (⌘N / Ctrl+N)',
          onPressed: fileCommandEnabled(WorkspaceFileCommand.newWorkspace)
              ? () =>
                    guard(() => fileCommand(WorkspaceFileCommand.newWorkspace))
              : null,
          icon: const Icon(Icons.add),
        ),
        commandButton(
          tooltip: 'Recent files and recovery',
          onPressed: fileCommandEnabled(WorkspaceFileCommand.recent)
              ? () => guard(() => fileCommand(WorkspaceFileCommand.recent))
              : null,
          icon: const Icon(Icons.history),
        ),
        commandButton(
          tooltip: 'New from template',
          icon: const Icon(Icons.dashboard_customize_outlined),
          onPressed: fileCommandEnabled(WorkspaceFileCommand.fromTemplate)
              ? () =>
                    guard(() => fileCommand(WorkspaceFileCommand.fromTemplate))
              : null,
        ),
        const Spacer(),
        commandButton(
          key: const Key('keyboard-guide'),
          tooltip: 'Keyboard shortcuts (F1)',
          icon: const Icon(Icons.keyboard_outlined),
          onPressed: () => showKeyboardGuide(context, sheet: spreadsheet),
        ),
        commandButton(
          tooltip: 'Office compatibility',
          onPressed: () =>
              guard(() => fileCommand(WorkspaceFileCommand.compatibility)),
          icon: const Icon(Icons.verified_outlined),
        ),
        const SizedBox(height: 12),
      ],
    ),
  );
  Widget _workspace() => Column(
    children: [
      if (model.snapshot['calculationError'] != null)
        MaterialBanner(
          content: Text(
            'Some calculations could not be completed: ${model.snapshot['calculationError']}',
          ),
          actions: [
            TextButton(
              onPressed: () =>
                  guard(() => fileCommand(WorkspaceFileCommand.compatibility)),
              child: const Text('Details'),
            ),
          ],
        ),
      if (model.error != null)
        Container(
          color: const Color(0xffffeed8),
          padding: const EdgeInsets.all(12),
          child: SelectableText(
            model.error!,
            style: const TextStyle(fontSize: 11),
          ),
        ),
      Container(
        height: 40,
        color: const Color(0xfff4f5f7),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Row(
          children: [
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    commandMenu<WorkspaceFileCommand>(
                      tooltip: 'File',
                      enabled: !_fileCommandBusy,
                      onSelected: (command) =>
                          guard(() => fileCommand(command)),
                      itemBuilder: (_) => [
                        PopupMenuItem(
                          value: WorkspaceFileCommand.newWorkspace,
                          enabled: !agent.busy,
                          child: const Text('New workspace'),
                        ),
                        PopupMenuItem(
                          value: WorkspaceFileCommand.fromTemplate,
                          enabled: !agent.busy,
                          child: const Text('New from template…'),
                        ),
                        PopupMenuItem(
                          value: WorkspaceFileCommand.open,
                          enabled: !agent.busy,
                          child: const Text('Open workspace or Office file…'),
                        ),
                        PopupMenuItem(
                          value: WorkspaceFileCommand.recent,
                          enabled: !agent.busy,
                          child: const Text('Recent files and recovery…'),
                        ),
                        const PopupMenuDivider(),
                        const PopupMenuItem(
                          value: WorkspaceFileCommand.save,
                          child: Text('Save'),
                        ),
                        const PopupMenuItem(
                          value: WorkspaceFileCommand.saveAs,
                          child: Text('Save As…'),
                        ),
                        const PopupMenuItem(
                          value: WorkspaceFileCommand.saveCopy,
                          child: Text('Save workspace copy…'),
                        ),
                        const PopupMenuItem(
                          value: WorkspaceFileCommand.saveTemplate,
                          child: Text('Save as template…'),
                        ),
                        PopupMenuItem(
                          value: WorkspaceFileCommand.export,
                          child: Text(
                            spreadsheet ? 'Export Excel…' : 'Export Word…',
                          ),
                        ),
                        if (!spreadsheet)
                          const PopupMenuItem(
                            value: WorkspaceFileCommand.exportPdf,
                            child: Text('Export PDF…'),
                          )
                        else
                          const PopupMenuItem(
                            value: WorkspaceFileCommand.exportCsv,
                            child: Text('Export sheet as CSV or TSV…'),
                          ),
                        const PopupMenuDivider(),
                        const PopupMenuItem(
                          value: WorkspaceFileCommand.compatibility,
                          child: Text('Compatibility report'),
                        ),
                      ],
                      child: const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 14),
                        child: Text('File'),
                      ),
                    ),
                    for (final tab in _ribbonTabs)
                      Semantics(
                        selected: tab == ribbon,
                        hint:
                            'Left or right to switch tabs. Down for commands.',
                        child: TextButton(
                          key: ValueKey('ribbon-$tab'),
                          focusNode: _ribbonFocus[tab],
                          onPressed: () => setState(() => ribbon = tab),
                          style: TextButton.styleFrom(
                            foregroundColor: ribbon == tab ? officeColor : ink,
                          ),
                          child: Text(
                            tab,
                            style: TextStyle(
                              fontWeight: ribbon == tab
                                  ? FontWeight.w600
                                  : FontWeight.normal,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            commandButton(
              key: const Key('find-replace'),
              tooltip: 'Find and replace',
              onPressed: () => guard(showSearch),
              icon: const Icon(Icons.search, size: 20),
            ),
            if (!spreadsheet)
              commandButton(
                key: const Key('writing-editor'),
                tooltip: 'Spelling and grammar',
                onPressed: showWritingEditor,
                icon: Badge(
                  isLabelVisible: proofreading.issues.isNotEmpty,
                  label: Text('${proofreading.issues.length}'),
                  child: const Icon(Icons.spellcheck, size: 20),
                ),
              ),
            TextButton.icon(
              onPressed: () => guard(attachWorkbook),
              icon: const Icon(Icons.attach_file, size: 16),
              label: const Text('Use workbook'),
            ),
          ],
        ),
      ).inWorkspacePane(WorkspacePane.ribbon),
      if (ribbon == 'Layout' && !spreadsheet)
        Container(
          color: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 6,
            children: [
              TextButton.icon(
                key: const Key('document-page-setup'),
                onPressed: () => guard(showPageSetup),
                icon: const Icon(Icons.description_outlined, size: 18),
                label: const Text('Page setup…'),
              ),
              TextButton.icon(
                key: const Key('document-section-breaks'),
                onPressed: () => guard(showSectionBreaks),
                icon: const Icon(Icons.splitscreen_outlined, size: 18),
                label: const Text('Section breaks…'),
              ),
              TextButton.icon(
                key: const Key('document-columns'),
                onPressed: () => guard(() => showPageSetup(columns: true)),
                icon: const Icon(Icons.view_column_outlined, size: 18),
                label: const Text('Columns…'),
              ),
              TextButton.icon(
                key: const Key('document-headers'),
                onPressed: () => guard(showHeaders),
                icon: const Icon(Icons.vertical_distribute, size: 18),
                label: const Text('Headers & footers…'),
              ),
              TextButton.icon(
                key: const Key('document-page-preview'),
                onPressed: () => guard(showPagePreview),
                icon: const Icon(Icons.find_in_page_outlined, size: 18),
                label: const Text('Page preview…'),
              ),
              const SizedBox(width: 12),
              Text(
                _draftView
                    ? 'Draft view · Wrap to window'
                    : 'Continuous view · Section 1 page size',
                style: const TextStyle(fontSize: 12, color: muted),
              ),
            ],
          ),
        ).inWorkspacePane(WorkspacePane.commands),
      if (ribbon == 'Data' && spreadsheet)
        Container(
          color: Colors.white,
          padding: const EdgeInsets.all(8),
          child: Wrap(
            spacing: 8,
            children: [
              TextButton.icon(
                key: const Key('scenario-manager-button'),
                onPressed: () => guard(showScenarios),
                icon: const Icon(Icons.layers_outlined, size: 18),
                label: const Text('Scenario Manager'),
              ),
              TextButton.icon(
                key: const Key('goal-seek-button'),
                onPressed: () => guard(showGoalSeek),
                icon: const Icon(Icons.adjust, size: 18),
                label: const Text('Goal Seek'),
              ),
            ],
          ),
        ).inWorkspacePane(WorkspacePane.commands),
      if (ribbon == 'Formulas' && spreadsheet)
        Container(
          color: Colors.white,
          padding: const EdgeInsets.all(8),
          child: Wrap(
            spacing: 8,
            children: [
              TextButton.icon(
                key: const Key('formula-inspector-button'),
                onPressed: () => guard(
                  () => showFormulaInspector(
                    sheetKey.currentState?.selected ??
                        selectedCell.split(':').first,
                  ),
                ),
                icon: const Icon(Icons.account_tree_outlined, size: 18),
                label: const Text('Formula inspector'),
              ),
              TextButton.icon(
                key: const Key('error-checking-button'),
                onPressed: () => guard(showFormulaProblems),
                icon: const Icon(Icons.rule_outlined, size: 18),
                label: const Text('Error Checking'),
              ),
              TextButton.icon(
                key: const Key('calculation-options-button'),
                onPressed: () => guard(showIterationOptions),
                icon: const Icon(Icons.tune_outlined, size: 18),
                label: const Text('Calculation Options'),
              ),
              TextButton.icon(
                key: const Key('name-manager-button'),
                onPressed: () => guard(() async {
                  await flush();
                  if (!mounted) return;
                  await showNameManager(context, model, activeSheetId: sheetId);
                }),
                icon: const Icon(Icons.label_outline, size: 18),
                label: const Text('Name Manager'),
              ),
              TextButton.icon(
                key: const Key('watch-toggle'),
                onPressed: () => setState(() => watchPanel = !watchPanel),
                icon: Icon(
                  watchPanel ? Icons.visibility : Icons.visibility_outlined,
                  size: 18,
                ),
                label: const Text('Watch Window'),
              ),
              TextButton.icon(
                onPressed: () => guard(recalculate),
                icon: const Icon(Icons.calculate_outlined, size: 18),
                label: const Text('Calculate now'),
              ),
            ],
          ),
        ).inWorkspacePane(WorkspacePane.commands),
      if (ribbon == 'Review')
        Container(
          color: Colors.white,
          padding: const EdgeInsets.all(8),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                if (spreadsheet) ...[
                  TextButton.icon(
                    key: const Key('sheet-new-comment'),
                    onPressed: () =>
                        guard(() => showSheetReviews(kind: 'comment')),
                    icon: const Icon(Icons.add_comment_outlined, size: 17),
                    label: const Text('New comment'),
                  ),
                  TextButton.icon(
                    key: const Key('sheet-new-note'),
                    onPressed: () =>
                        guard(() => showSheetReviews(kind: 'note')),
                    icon: const Icon(Icons.sticky_note_2_outlined, size: 17),
                    label: const Text('New note'),
                  ),
                  TextButton.icon(
                    key: const Key('sheet-reviews'),
                    onPressed: () => guard(showSheetReviews),
                    icon: const Icon(Icons.forum_outlined, size: 17),
                    label: const Text('Comments & notes'),
                  ),
                ],
                if (!spreadsheet) ...[
                  TextButton.icon(
                    key: const Key('document-tracking-toggle'),
                    onPressed: () => guard(toggleTracking),
                    icon: Icon(
                      recording?['enabled'] == true
                          ? Icons.fiber_manual_record
                          : Icons.edit_note,
                      size: 17,
                    ),
                    label: Text(
                      recording?['enabled'] == true
                          ? 'Recording on'
                          : 'Record changes',
                    ),
                  ),
                  commandButton(
                    key: const Key('document-tracking-settings'),
                    tooltip: 'Recording settings',
                    onPressed: () => guard(showTrackingSettings),
                    icon: const Icon(Icons.tune, size: 17),
                  ),
                  TextButton.icon(
                    key: const Key('document-revisions'),
                    onPressed: () => guard(showRevisions),
                    icon: const Icon(Icons.track_changes, size: 17),
                    label: const Text('Track Changes'),
                  ),
                  TextButton.icon(
                    key: const Key('document-review-view'),
                    onPressed: () => guard(showDocumentReview),
                    icon: const Icon(Icons.rate_review_outlined, size: 17),
                    label: const Text('Review in document'),
                  ),
                  TextButton.icon(
                    key: const Key('document-new-comment'),
                    onPressed: () => guard(() => showComments(add: true)),
                    icon: const Icon(Icons.add_comment_outlined, size: 17),
                    label: const Text('New comment'),
                  ),
                  TextButton.icon(
                    key: const Key('document-comments'),
                    onPressed: () => guard(showComments),
                    icon: const Icon(Icons.chat_bubble_outline, size: 17),
                    label: Text(
                      'Comments (${documentComments(model.workspace['document']).length})',
                    ),
                  ),
                ],
                if (!spreadsheet)
                  TextButton.icon(
                    onPressed: showWritingEditor,
                    icon: const Icon(Icons.spellcheck, size: 17),
                    label: const Text('Spelling & grammar'),
                  ),
                if (!spreadsheet)
                  TextButton.icon(
                    onPressed: agent.busy
                        ? null
                        : () => guard(() => checkGrammarWithAi(false)),
                    icon: const Icon(Icons.auto_awesome, size: 17),
                    label: const Text('AI grammar'),
                  ),
                TextButton.icon(
                  onPressed: () => guard(() => contextAction('ask')),
                  icon: const Icon(Icons.auto_awesome, size: 17),
                  label: const Text('Review selection'),
                ),
                TextButton.icon(
                  onPressed: () => guard(
                    () => fileCommand(WorkspaceFileCommand.compatibility),
                  ),
                  icon: const Icon(Icons.verified_outlined, size: 17),
                  label: const Text('Compatibility report'),
                ),
              ],
            ),
          ),
        ).inWorkspacePane(WorkspacePane.commands),
      if (anchor != null && !spreadsheet)
        Container(
          color: const Color(0xffedf3fc),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Row(
            children: [
              const Icon(Icons.format_quote, size: 16, color: accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  anchor!.text.isEmpty
                      ? 'Insertion point selected'
                      : anchor!.text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11),
                ),
              ),
              TextButton(
                onPressed: () => guard(() => contextAction('ask')),
                child: const Text('Ask'),
              ),
              commandButton(
                tooltip: 'Clear selection context',
                onPressed: () => setState(() => anchor = null),
                icon: const Icon(Icons.close, size: 15),
              ),
            ],
          ),
        ),
      if (!spreadsheet && (recording != null || recordingNeedsAuthor))
        Container(
          color: const Color(0xffedf3fc),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  recordingNeedsAuthor
                      ? 'This Word file requests Track Changes. Choose a review author before editing.'
                      : recording!['enabled'] == true
                      ? 'Recording changes as ${recording!['author']}'
                      : 'Recording is off. Earlier changes remain available for review.',
                  key: const Key('document-recording-status'),
                  style: const TextStyle(fontSize: 12),
                ),
              ),
              TextButton(
                onPressed: () => guard(showTrackingSettings),
                child: Text(
                  recordingNeedsAuthor ? 'Choose author' : 'Settings',
                ),
              ),
            ],
          ),
        ),
      if (!spreadsheet && _documentError != null)
        Container(
          key: const Key('document-edit-error'),
          color: const Color(0xfffff4e5),
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'These edits have not been saved.',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              Text(_documentError.toString()),
              const Text(
                'Your draft is still visible below. Copy it before discarding any unrecorded edits you want to keep.',
              ),
              Wrap(
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: () async {
                      await Clipboard.setData(
                        ClipboardData(text: editor.document.toPlainText()),
                      );
                      notice('Draft text copied.');
                    },
                    child: const Text('Copy draft text'),
                  ),
                  TextButton(
                    key: const Key('discard-unrecorded-edits'),
                    onPressed: _discardingDocumentEdits
                        ? null
                        : () => guard(discardUnrecordedEdits),
                    child: const Text('Discard unrecorded edits'),
                  ),
                ],
              ),
            ],
          ),
        ),
      Expanded(
        child: IndexedStack(
          index: spreadsheet ? 1 : 0,
          children: [
            if (_reviewingDocument)
              DocumentReviewView(
                key: ValueKey('document-review-${model.documentSession}'),
                revision: model.revision,
                read: readDocumentReview,
                review: (request) async {
                  await flush();
                  await model.mutate({
                    'op': 'documentRevision',
                    ...request,
                  }, refreshDocument: true);
                },
                close: () {
                  editor.readOnly = recordingNeedsAuthor;
                  setState(() => _reviewingDocument = false);
                },
              ).inWorkspacePane(WorkspacePane.editor)
            else
              DocumentView(
                key: documentKey,
                controller: editor,
                onFlush: _flushEditor,
                onInsertPicture: (request) => _queueDocumentCommand(
                  DocumentHistoryCommand.picture(request),
                ),
                isActive: () =>
                    mounted &&
                    widget.active &&
                    !spreadsheet &&
                    !_leavingWorkspace,
                model: model,
                zoom: documentZoom,
                draft: _draftView,
                ribbon: ribbon,
                proofreading: proofreading,
                onBookmarks: () => guard(showBookmarks),
                onWritingFix: (issue, replacement) =>
                    guard(() => fixWriting(issue, replacement)),
                onLearnWord: (issue) => guard(() => _learnWord(issue)),
                onContextAction: (action) => guard(() => contextAction(action)),
                onOpenSource: openSource,
                undo: () => guard(() => history(false)),
                redo: () => guard(() => history(true)),
              ),
            Column(
              children: [
                Expanded(
                  child: SheetView(
                    key: sheetKey,
                    onReferenceSheet: (id) =>
                        setState(() => _referenceSheet = id),
                    referenceBuilder: (id, owner, key) {
                      final sheet = model.sheets
                          .cast<Map>()
                          .where((s) => s['id'] == id)
                          .firstOrNull;
                      if (sheet == null) {
                        return const Center(
                          child: Text(
                            'The referenced worksheet is no longer available.',
                          ),
                        );
                      }
                      return SheetView(
                        key: key,
                        referenceOwner: owner,
                        sheet: sheet,
                        workspaceId: model.workspace['id'],
                        revision: model.revision,
                        calculationGeneration:
                            model.snapshot['evaluatedCells'] as int? ?? 0,
                        calculated:
                            (model.snapshot['calculated'] as Map?)?[id] ?? {},
                        formattedCells:
                            (model.snapshot['formatted'] as Map?)?[id] ?? {},
                        spills: (model.snapshot['spills'] as Map?)?[id] ?? {},
                        onConditionalRange: (request) => model.core.call({
                          'op': 'conditionalRange',
                          ...request,
                        }),
                        onChanges: (_) async => throw StateError(
                          'Finish the formula before editing another sheet.',
                        ),
                        onSelection: (_) {},
                      );
                    },
                    onDefinedNames: () async {
                      final result = await model.core.call({
                        'op': 'definedNames',
                      });
                      return (result['names'] as List? ?? []).cast<Map>();
                    },
                    onGoToSheet: (target) async {
                      final name = target.sheetName!.toLowerCase();
                      final sheet = model.sheets.cast<Map?>().firstWhere(
                        (s) => (s!['name'] as String).toLowerCase() == name,
                        orElse: () => null,
                      );
                      if (sheet == null) return false;
                      await flush();
                      setState(() => sheetId = sheet['id']);
                      WidgetsBinding.instance.addPostFrameCallback(
                        (_) => sheetKey.currentState?.selectTarget(target),
                      );
                      return true;
                    },
                    sheet: currentSheet,
                    workspaceId: model.workspace['id'] as String?,
                    revision: model.revision,
                    calculationGeneration:
                        model.snapshot['evaluatedCells'] as int? ?? 0,
                    calculated:
                        (model.snapshot['calculated'] as Map?)?[sheetId] ?? {},
                    formattedCells:
                        (model.snapshot['formatted'] as Map?)?[sheetId] ?? {},
                    spills: (model.snapshot['spills'] as Map?)?[sheetId] ?? {},
                    conditionalWarnings:
                        (model.snapshot['conditionalWarnings']
                            as Map?)?[sheetId] ??
                        [],
                    onConditionalRange: (request) =>
                        model.core.call({'op': 'conditionalRange', ...request}),
                    onConditionalCheck: (request) =>
                        model.core.call({'op': 'conditionalCheck', ...request}),
                    onConditionalFormat: (request) =>
                        model.mutate({'op': 'conditionalFormat', ...request}),
                    onNumberPreview: (request) => model.core.call({
                      'op': 'previewNumberFormat',
                      ...request,
                    }),
                    onChanges: (changes) =>
                        model.mutate({'op': 'cells', 'cells': changes}),
                    onEntryCheck: (request) => model.core.call({
                      'op': 'validationEntryCheck',
                      ...request,
                    }),
                    onEntry: (request) async {
                      await model.mutate({'op': 'enterCell', ...request});
                      return model.revision;
                    },
                    onValidationChoices: (request) => model.core.call({
                      'op': 'validationChoices',
                      ...request,
                    }),
                    onValidation: (request) =>
                        model.mutate({'op': 'dataValidation', ...request}),
                    onReview: (address, kind) => guard(
                      () => showSheetReviews(address: address, kind: kind),
                    ),
                    onAudit: (address) =>
                        guard(() => showFormulaInspector(address)),
                    onWatch: (range) => guard(() => addWatch(range: range)),
                    onSelection: (s) => setState(() => selectedCell = s),
                    onStructure: changeSheetStructure,
                    onFill: (action) async {
                      await flush();
                      await model.mutate({
                        'op': 'fillCells',
                        'sheetId': sheetId,
                        'baseRevision': model.revision,
                        ...action,
                      }, refreshDocument: true);
                    },
                    onZoom: (percent) async {
                      await flush();
                      await model.mutate({
                        'op': 'sheetView',
                        'sheetId': sheetId,
                        'action': 'zoom',
                        'zoom': percent,
                        'baseRevision': model.revision,
                      });
                    },
                    onBorders: (action) async {
                      await flush();
                      await model.mutate({
                        'op': 'borderCells',
                        'baseRevision': model.revision,
                        ...action,
                      }, refreshDocument: true);
                    },
                    onClear: (action) async {
                      await flush();
                      await model.mutate({
                        'op': 'clearRange',
                        'baseRevision': model.revision,
                        ...action,
                      }, refreshDocument: true);
                    },
                    onPainterCommand: model.painterCommand,
                    onCopy: (action) async {
                      await flush();
                      return model.core.call({
                        'op': 'copyCells',
                        'baseRevision': model.revision,
                        ...action,
                      });
                    },
                    onCutCommand: (action) async {
                      if (action['op'] == 'cutCells') await flush();
                      return model.core.call(action);
                    },
                    onPaste: (action) async {
                      // The sheet owns pending format operations. Reentering
                      // flush here would make a paint wait on itself.
                      if (action['op'] != 'paintFormats') await flush();
                      await model.mutate({
                        'op': 'pasteCells',
                        'baseRevision': model.revision,
                        ...action,
                      }, refreshDocument: true);
                      if (mounted && action['move'] == true) {
                        _afterMove(action);
                      }
                    },
                    onGeometry: changeSheetGeometry,
                    onView: (action) async {
                      await flush();
                      await model.mutate({
                        'op': 'sheetView',
                        'sheetId': sheetId,
                        'baseRevision': model.revision,
                        ...action,
                      }, refreshDocument: true);
                    },
                    onTable: (action) async {
                      await flush();
                      await model.mutate({
                        'op': 'table',
                        'sheetId': sheetId,
                        'baseRevision': model.revision,
                        ...action,
                      }, refreshDocument: true);
                    },
                    onAutoFilter: (action) async {
                      await flush();
                      await model.mutate({
                        'op': 'autoFilter',
                        'sheetId': sheetId,
                        'baseRevision': model.revision,
                        ...action,
                      }, refreshDocument: true);
                    },
                    onFilterChoices: (action) async {
                      await flush();
                      return model.core.call({
                        'op': 'filterChoices',
                        'sheetId': sheetId,
                        ...action,
                      });
                    },
                    onSortRange: (action) async {
                      await flush();
                      await model.mutate({
                        'op': 'sortRange',
                        'sheetId': sheetId,
                        'baseRevision': model.revision,
                        ...action,
                      }, refreshDocument: true);
                    },
                    onFormat: (addresses, style, {baseRevision}) =>
                        model.mutate({
                          'op': 'formatCells',
                          'sheetId': sheetId,
                          'baseRevision': baseRevision ?? model.revision,
                          'addresses': addresses,
                          'style': style,
                        }),
                    onFormatText: (action) => model.mutate({
                      'op': 'formatCellText',
                      'sheetId': sheetId,
                      ...action,
                    }),
                  ),
                ),
                if (watchPanel)
                  WatchWindow(
                    workbook: model.workspace,
                    documentEpoch: model.documentEpoch,
                    calculated: model.snapshot['calculated'] as Map? ?? {},
                    formatted: model.snapshot['formatted'] as Map? ?? {},
                    onAdd: () => guard(addWatch),
                    onClose: () => setState(() => watchPanel = false),
                    onRemove: removeWatches,
                    onOpen: (id, a) => guard(() => openWatchedCell(id, a)),
                    onInspect: (id, a) =>
                        guard(() => openWatchedCell(id, a, inspect: true)),
                  ),
                Container(
                  height: 43,
                  color: const Color(0xfff5f6f7),
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    children: [
                      for (final s in model.sheets)
                        Padding(
                          padding: const EdgeInsets.only(right: 5),
                          child: TextFieldTapRegion(
                            child: GestureDetector(
                              // The text button owns activation. Menu actions
                              // are also available in Sheet options.
                              excludeFromSemantics: true,
                              onSecondaryTapDown: _referenceSheet != null
                                  ? null
                                  : (details) => guard(
                                      () =>
                                          sheetMenu(s, details.globalPosition),
                                    ),
                              child: TextButton.icon(
                                key: ValueKey('sheet-tab-${s['id']}'),
                                onPressed: () => guard(() async {
                                  final view = sheetKey.currentState;
                                  if (view?.browseReference(s['id']) == true) {
                                    return;
                                  }
                                  await view?.flush();
                                  if (mounted &&
                                      view == sheetKey.currentState &&
                                      model.sheets.any(
                                        (sheet) => sheet['id'] == s['id'],
                                      )) {
                                    setState(() => sheetId = s['id']);
                                    view?.gridFocus.requestFocus();
                                  }
                                }),
                                icon: const Icon(
                                  Icons.table_chart_outlined,
                                  size: 13,
                                ),
                                label: Text(
                                  s['name'],
                                  style: const TextStyle(fontSize: 10),
                                ),
                                style: TextButton.styleFrom(
                                  backgroundColor: s['id'] == _referenceSheet
                                      ? const Color(0xffd9e9ff)
                                      : s['id'] == sheetId
                                      ? const Color(0xffe3f0e8)
                                      : null,
                                  foregroundColor: const Color(0xff107c41),
                                ),
                              ),
                            ),
                          ),
                        ),
                      commandButton(
                        tooltip: 'Add sheet',
                        onPressed: () => guard(() async {
                          await flush();
                          await model.mutate({'op': 'addSheet'});
                          setState(() => sheetId = model.sheets.last['id']);
                        }),
                        icon: const Icon(Icons.add, size: 16),
                      ),
                      commandMenu<String>(
                        key: const Key('sheet-actions'),
                        tooltip: 'Sheet options',
                        icon: const Icon(Icons.more_horiz, size: 18),
                        itemBuilder: (_) => sheetActions(currentSheet),
                        onSelected: (action) =>
                            guard(() => sheetAction(currentSheet, action)),
                      ),
                    ],
                  ),
                ).inWorkspacePane(WorkspacePane.sheets),
              ],
            ),
          ],
        ),
      ),
      Container(
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: line)),
        ),
        child: !spreadsheet
            ? _reviewingDocument
                  ? const Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'Reviewing changes',
                        style: TextStyle(fontSize: 11, color: muted),
                      ),
                    )
                  : _documentStatusBar()
            : Row(
                children: [
                  Tooltip(
                    message: 'Check errors on this sheet',
                    child: Semantics(
                      button: true,
                      child: InkWell(
                        key: const Key('status-error-checking'),
                        onTap: () => guard(showFormulaProblems),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              sheetErrorCount == 0
                                  ? Icons.check_circle_outline
                                  : Icons.error_outline,
                              size: 13,
                              color: sheetErrorCount == 0
                                  ? officeColor
                                  : const Color(0xffa84919),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              sheetErrorCount == 1
                                  ? '1 error'
                                  : '$sheetErrorCount errors',
                              style: const TextStyle(
                                fontSize: 10,
                                color: muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (model.snapshot['iteration'] case final Map iteration)
                    if (iterationLabel(iteration) case final String label)
                      Padding(
                        padding: const EdgeInsets.only(left: 10),
                        child: Tooltip(
                          message: iterationDescription(iteration),
                          child: InkWell(
                            key: const Key('status-iteration'),
                            onTap: () => guard(showIterationOptions),
                            child: Text(
                              label,
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                                color: label == 'Converged'
                                    ? officeColor
                                    : const Color(0xffa84919),
                              ),
                            ),
                          ),
                        ),
                      ),
                  const SizedBox(width: 20),
                  Text(
                    'Revision ${model.revision}',
                    style: const TextStyle(fontSize: 9, color: muted),
                  ),
                  const SizedBox(width: 12),
                  if (sheetKey.currentState != null)
                    ValueListenableBuilder<EditMode?>(
                      valueListenable: sheetKey.currentState!.editModeNotifier,
                      builder: (_, mode, _) => mode == null
                          ? const SizedBox.shrink()
                          : Padding(
                              padding: const EdgeInsets.only(right: 12),
                              child: Text(
                                mode.label,
                                key: const Key('edit-mode'),
                                style: const TextStyle(
                                  fontSize: 9,
                                  color: muted,
                                ),
                              ),
                            ),
                    ),
                  Expanded(child: _sheetStatusSummary()),
                  const SizedBox(width: 20),
                  SheetZoomControl(
                    key: ValueKey('zoom-control-$sheetId'),
                    zoom: clampZoom((currentSheet['zoom'] as num?) ?? 100),
                    onZoom: (percent, {required commit}) =>
                        sheetKey.currentState?.setZoom(percent, commit: commit),
                    onZoomToSelection: () =>
                        sheetKey.currentState?.zoomToSelection(),
                  ),
                ],
              ),
      ).inWorkspacePane(WorkspacePane.status),
    ],
  );

  Widget _documentStatusBar() => DocumentStatus(
    key: _documentStatus,
    editor: editor,
    active: widget.active && !_reviewingDocument,
    version: _pageVersion,
    words: _wordCount,
    revision: model.revision,
    draft: _draftView,
    language: proofreading.language,
    readPages: _readPages,
    onLanguage: (language) => guard(() async {
      await proofreading.configure(language: language);
      if (mounted) documentKey.currentState?.requestEditorFocus();
    }),
    onDraft: _changeDraftView,
    onPreview: (page) => guard(() => showPagePreview(initialPage: page)),
    onJump: (offset) =>
        documentKey.currentState?.reveal(offset, offset, requestFocus: true),
    onCount: () => guard(showWordCount),
    zoom: ValueListenableBuilder<int>(
      valueListenable: documentZoom,
      builder: (_, percent, _) => SheetZoomControl(
        key: const Key('document-zoom-control'),
        zoom: percent,
        steps: documentZoomSteps,
        onZoom: (percent, {required commit}) =>
            documentKey.currentState?.setZoom(percent),
        presets: [
          (
            'zoom-page-width',
            'Page Width',
            () {
              _changeDraftView(false);
              documentKey.currentState?.zoomToPageWidth();
            },
          ),
          (
            'zoom-whole-page',
            'Whole Page',
            () {
              _changeDraftView(false);
              documentKey.currentState?.zoomToWholePage();
            },
          ),
        ],
      ),
    ),
  );

  /// Selection aggregates for a worksheet range (Average, Count and Sum
  /// by default, right-click to choose).
  Widget _sheetStatusSummary() {
    final sheet = currentSheet;
    final rows = VisibleRows(sheet), columns = VisibleColumns(sheet);
    final stats = selectionStats(
      range: selectedCell,
      cells: sheet['cells'] as Map? ?? {},
      calculated: (model.snapshot['calculated'] as Map?)?[sheetId] ?? {},
      formatted: (model.snapshot['formatted'] as Map?)?[sheetId] ?? {},
      rowHidden: rows.isHidden,
      columnHidden: columns.isHidden,
    );
    final text = stats == null
        ? '1,048,576 rows · 16,384 columns'
        : statusText(stats, _statusAggregates);
    Future<void> choose(Offset at) async {
      final chosen = await chooseAggregates(context, at, _statusAggregates);
      if (chosen != null && mounted) {
        setState(() => _statusAggregates = chosen);
      }
    }

    return Builder(
      builder: (button) => Tooltip(
        message: 'Choose selection statistics',
        child: Semantics(
          button: true,
          child: InkWell(
            key: const Key('status-summary'),
            onTap: () {
              final box = button.findRenderObject()! as RenderBox;
              choose(box.localToGlobal(Offset(box.size.width, 0)));
            },
            onSecondaryTapDown: (details) => choose(details.globalPosition),
            child: Text(
              text,
              textAlign: TextAlign.right,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 9, color: muted),
            ),
          ),
        ),
      ),
    );
  }

  Widget _assistant() => Container(
    decoration: const BoxDecoration(
      color: Color(0xfffcfbf8),
      border: Border(left: BorderSide(color: line)),
    ),
    child: Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 23, 22, 14),
          child: Row(
            children: [
              const Icon(Icons.auto_awesome_outlined, size: 19, color: accent),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'Assistant',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                ),
              ),
              const SizedBox(width: 9),
              if (assistantUi.surfaces.isEmpty)
                _badge('BETA')
              else ...[
                TextButton(
                  key: const Key('show-assistant-forms'),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(44, 32),
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                  ),
                  onPressed: _toggleAssistantForms,
                  child: Text(
                    _reviewingAssistantForms
                        ? 'Latest reply'
                        : 'Forms (${assistantUi.surfaces.length})',
                    style: const TextStyle(fontSize: 11),
                  ),
                ),
              ],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 22),
          child: Row(
            children: [
              Icon(
                Icons.circle,
                size: 5,
                color: agent.signedIn ? const Color(0xff7b9570) : muted,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  !agent.signedIn
                      ? 'Codex disconnected'
                      : agent.activeModel == null
                      ? 'Connected to Codex'
                      : 'Codex · ${agent.activeModel}',
                  style: const TextStyle(fontSize: 10, color: muted),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              TextButton(
                key: const Key('connect'),
                onPressed: agent.busy ? null : () => guard(agent.login),
                child: Text(
                  agent.signedIn ? 'Reconnect' : 'Connect',
                  style: const TextStyle(fontSize: 10, color: accent),
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView(
            controller: chatScroll,
            padding: const EdgeInsets.symmetric(horizontal: 23),
            children: [
              if (agent.messages.isEmpty &&
                  proposals.isEmpty &&
                  assistantUi.surfaces.isEmpty)
                _welcome(),
              if (attachedRange != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: InputChip(
                    label: Text(
                      '${attachedRange!['sheetName']}!${attachedRange!['range']} · r${attachedRange!['revision']}',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11),
                    ),
                    avatar: const Icon(Icons.grid_on, size: 15),
                    onDeleted: () => setState(() => attachedRange = null),
                    onPressed: () => openSource(
                      attachedRange!['sheetId'],
                      attachedRange!['range'],
                    ),
                  ),
                ),
              for (final id in assistantUi.surfaces)
                Container(
                  margin: const EdgeInsets.only(top: 12),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    border: Border.all(color: line),
                    borderRadius: BorderRadius.circular(8),
                    color: Colors.white,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Align(
                        alignment: Alignment.centerRight,
                        child: commandButton(
                          tooltip: 'Close assistant form',
                          onPressed: () => assistantUi.close(id),
                          icon: const Icon(Icons.close, size: 14),
                        ),
                      ),
                      assistantUi.surface(id),
                    ],
                  ),
                ),
              for (final m in agent.messages)
                Padding(
                  padding: const EdgeInsets.only(top: 22, bottom: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        m.role == 'user' ? 'YOU' : 'FOLIO',
                        style: const TextStyle(
                          fontSize: 8,
                          letterSpacing: 1.3,
                          color: muted,
                        ),
                      ),
                      const SizedBox(height: 10),
                      SelectableText(
                        m.text,
                        style: const TextStyle(
                          fontSize: 12,
                          height: 1.7,
                          color: Color(0xff686151),
                        ),
                      ),
                    ],
                  ),
                ),
              for (final p in proposals)
                KeyedSubtree(key: ObjectKey(p), child: _proposal(p)),
              if (_visibleConflict case final request?)
                AssistantConflict(
                  request: request,
                  reason:
                      request.conflict(model, attachedRange) ??
                      'The workspace changed.',
                  model: model,
                  editor: editor,
                  onOpen: openSource,
                  onRefresh: agent.busy || _applying
                      ? null
                      : () => guard(() => refreshAssistantContext(request)),
                ),
              if (agent.lastError != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Text(
                    agent.lastError!,
                    style: const TextStyle(
                      fontSize: 11,
                      color: Color(0xffa76750),
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (agent.busy)
          Padding(
            padding: const EdgeInsets.fromLTRB(23, 5, 23, 8),
            child: Row(
              children: [
                const SizedBox(
                  width: 10,
                  height: 10,
                  child: CircularProgressIndicator(strokeWidth: 1.5),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    agent.activity,
                    style: const TextStyle(fontSize: 10, color: muted),
                  ),
                ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '•  ${spreadsheet
                    ? '${currentSheet['name']} · $selectedCell'
                    : anchor != null
                    ? 'Selected passage + workbook'
                    : 'Document + workbook'}',
                style: const TextStyle(fontSize: 9, color: muted),
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.fromLTRB(13, 7, 10, 9),
                decoration: BoxDecoration(
                  color: paper,
                  border: Border.all(color: const Color(0xffdcd5c6)),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(
                  children: [
                    Focus(
                      skipTraversal: true,
                      canRequestFocus: false,
                      onKeyEvent: (_, e) {
                        if (e is KeyDownEvent &&
                            e.logicalKey == LogicalKeyboardKey.enter &&
                            !HardwareKeyboard.instance.isShiftPressed) {
                          guard(send);
                          return KeyEventResult.handled;
                        }
                        return KeyEventResult.ignored;
                      },
                      child: Semantics(
                        container: true,
                        explicitChildNodes: true,
                        label: 'Assistant prompt',
                        child: draftTextField(
                          key: const Key('prompt'),
                          controller: prompt,
                          focusNode: _promptFocus,
                          minLines: 3,
                          maxLines: 6,
                          style: const TextStyle(fontSize: 12, height: 1.5),
                          decoration: const InputDecoration(
                            hintText: 'What would you like to work on?',
                            hintStyle: TextStyle(color: muted, fontSize: 12),
                            border: InputBorder.none,
                          ),
                        ),
                      ),
                    ),
                    Row(
                      children: [
                        const Text(
                          'Codex',
                          style: TextStyle(fontSize: 9, color: muted),
                        ),
                        const Spacer(),
                        SizedBox(
                          width: 30,
                          height: 30,
                          child: commandButton(
                            key: const Key('send'),
                            tooltip: agent.busy
                                ? 'Stop assistant'
                                : 'Send request',
                            onPressed: () =>
                                guard(agent.busy ? agent.stop : send),
                            style: IconButton.styleFrom(
                              backgroundColor: accent,
                              foregroundColor: Colors.white,
                              padding: EdgeInsets.zero,
                            ),
                            icon: Icon(
                              agent.busy
                                  ? Icons.stop_rounded
                                  : Icons.arrow_upward,
                              size: 18,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                'AI requests send workspace context to OpenAI.\nProposed edits stay yours to review.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 9, height: 1.5, color: muted),
              ),
            ],
          ),
        ),
      ],
    ),
  );
  Widget _welcome() => Padding(
    padding: const EdgeInsets.only(top: 42),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 45,
          height: 45,
          decoration: BoxDecoration(
            color: const Color(0xfff0eadf),
            borderRadius: BorderRadius.circular(12),
          ),
          child: const Icon(
            Icons.auto_awesome_outlined,
            color: accent,
            size: 23,
          ),
        ),
        const SizedBox(height: 24),
        const Text(
          'Work with your\nwords and numbers.',
          style: TextStyle(
            fontFamily: 'Georgia',
            fontSize: 24,
            height: 1.2,
            letterSpacing: -.8,
            color: Color(0xff514c3e),
          ),
        ),
        const SizedBox(height: 17),
        const Text(
          'Write, explore, and make sense of your work—with an assistant that sees the whole workspace.',
          style: TextStyle(fontSize: 12, height: 1.8, color: muted),
        ),
        const SizedBox(height: 27),
        _suggestion(
          'Turn numbers into a story',
          Icons.description_outlined,
          'Read the workbook and propose a concise budget summary to append to the document.',
        ),
        _suggestion(
          'Find a clearer way to say it',
          Icons.auto_awesome_outlined,
          'Read the document and suggest three ways to improve its clarity. Do not edit yet.',
        ),
        _suggestion(
          'Make sense of this workbook',
          Icons.grid_on,
          'Read the workbook, check the formulas, and explain the budget. Do not edit yet.',
        ),
      ],
    ),
  );
  Widget _suggestion(String title, IconData icon, String text) => Padding(
    padding: const EdgeInsets.only(bottom: 9),
    child: OutlinedButton(
      onPressed: () => prompt.text = text,
      style: OutlinedButton.styleFrom(
        side: const BorderSide(color: line),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 15),
      ),
      child: Row(
        children: [
          Icon(icon, size: 14, color: muted),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              title,
              style: const TextStyle(fontSize: 11, color: Color(0xff7f745f)),
            ),
          ),
          const Icon(Icons.arrow_forward, size: 12, color: muted),
        ],
      ),
    ),
  );
  Widget _proposal(Map<String, dynamic> p) {
    final status = p['_status'];
    final review = _reviews[p]!;
    final conflict = review.request.conflict(model, attachedRange);
    final canChoose =
        status == 'pending' &&
        conflict == null &&
        !_applying &&
        !_leavingWorkspace;
    final choices = review.corrections;
    return Container(
      key: const Key('proposal'),
      margin: const EdgeInsets.symmetric(vertical: 15),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xfff5f7ef),
        border: Border.all(color: const Color(0xffd7dccb)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Material(
        color: Colors.transparent,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '✧  PROPOSED CHANGES',
              style: TextStyle(
                fontSize: 8,
                letterSpacing: 1,
                color: Color(0xff8b9576),
              ),
            ),
            const SizedBox(height: 9),
            Text(
              p['summary'],
              style: const TextStyle(fontSize: 12, height: 1.5),
            ),
            const SizedBox(height: 10),
            if (status == 'pending' &&
                conflict == null &&
                p['_calculationPreview'] is Map)
              CalculationReview(
                preview: p['_calculationPreview'],
                onOpen: openSource,
              ),
            ExpansionTile(
              initiallyExpanded: choices != null,
              tilePadding: EdgeInsets.zero,
              childrenPadding: EdgeInsets.zero,
              title: const Text(
                'Review changes',
                style: TextStyle(fontSize: 11),
              ),
              children: [
                for (final source in review.sources)
                  SourceReview(
                    source: source,
                    model: model,
                    onOpen: openSource,
                  ),
                if (choices != null)
                  CorrectionReview(
                    choices: choices,
                    partial: review.partial,
                    onChanged: canChoose ? () => setState(() {}) : null,
                  ),
                if (p['replaceSelection'] != null) ...[
                  const Text(
                    'Selected passage · before',
                    style: TextStyle(fontSize: 11, color: Colors.red),
                  ),
                  SelectableText(p['_selectionBefore'] ?? ''),
                  const SizedBox(height: 8),
                  const Text(
                    'Proposed replacement',
                    style: TextStyle(fontSize: 11, color: Color(0xff107c41)),
                  ),
                  SelectableText(
                    p['replaceSelection']['text'],
                    style: const TextStyle(fontSize: 12, height: 1.5),
                  ),
                ],
                if (p['linkedBlock'] != null && conflict == null) ...[
                  if (p['_calculationPreview'] != null)
                    const Text(
                      'Current source before applying changes',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  WorkbookBlock(
                    model: model,
                    attributes: p['linkedBlock'],
                    onOpen: openSource,
                  ),
                ],
                if (p['replaceDocument'] != null) ...[
                  const Text(
                    'Replace all document content and formatting:',
                    style: TextStyle(fontSize: 11, color: Colors.brown),
                  ),
                  SelectableText(
                    (p['replaceDocument'] as List).join('\n\n'),
                    style: const TextStyle(fontSize: 12),
                  ),
                ],
                if (p['appendParagraphs'] != null) ...[
                  const Text(
                    'Append paragraphs:',
                    style: TextStyle(fontSize: 11),
                  ),
                  SelectableText(
                    (p['appendParagraphs'] as List).join('\n\n'),
                    style: const TextStyle(fontSize: 12, height: 1.6),
                  ),
                ],
                for (final (i, c)
                    in ((p['cells'] as List?) ?? const []).indexed)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        '${c['sheetId']}!${c['address']}\n${review.before[i]} → ${c['value']}',
                        style: const TextStyle(fontSize: 11, height: 1.6),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            if (status == 'pending' && conflict != null)
              AssistantConflict(
                request: review.request,
                reason: conflict,
                review: review,
                proposal: p,
                model: model,
                editor: editor,
                onOpen: openSource,
                onRefresh: agent.busy || _applying
                    ? null
                    : () => guard(
                        () => refreshAssistantContext(
                          review.request,
                          proposal: p,
                        ),
                      ),
              ),
            if (status == 'pending')
              Wrap(
                children: [
                  FilledButton(
                    key: const Key('apply-proposal'),
                    onPressed: canChoose && choices?.count != 0
                        ? () => guard(() => apply(p))
                        : null,
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xff83936c),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(5),
                      ),
                    ),
                    child: Text(
                      choices == null
                          ? 'Apply changes'
                          : 'Apply selected (${choices.count})',
                      style: const TextStyle(fontSize: 11),
                    ),
                  ),
                  TextButton(
                    onPressed: _applying
                        ? null
                        : () => setState(() => p['_status'] = 'dismissed'),
                    child: const Text(
                      'Dismiss',
                      style: TextStyle(fontSize: 10),
                    ),
                  ),
                ],
              )
            else
              Text(
                status == 'applied'
                    ? choices == null
                          ? 'Applied · included in workspace history'
                          : 'Applied ${choices.count} of ${choices.all.length} · one Undo'
                    : 'Dismissed',
                style: const TextStyle(fontSize: 10, color: Color(0xff7e8b6a)),
              ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_syncHistoryMenu);
    focusedDraftHistory.removeListener(_syncHistoryMenu);
    if (_menuOwner == this) {
      _menuOwner = null;
      historyMenuChannel.setMethodCallHandler(null);
      fileMenuChannel.setMethodCallHandler(null);
    }
    _workspaceFocus.dispose();
    _promptFocus.dispose();
    for (final node in _ribbonFocus.values) {
      node.dispose();
    }
    if (!widget.hostedLifecycle) lifecycleChannel.setMethodCallHandler(null);
    _lifecycle?.dispose();
    _calendarRefresh.dispose();
    documentZoom.dispose();
    model.removeListener(_modelChanged);
    agent.removeListener(_agentChanged);
    assistantUi.dispose();
    agent.dispose();
    _inputSubscription?.cancel();
    editor.removeListener(_documentChanged);
    proofreading.removeListener(_proofreadingChanged);
    proofreading.dispose();
    editor.dispose();
    prompt.dispose();
    chatScroll.dispose();
    super.dispose();
  }
}

class RecalculateIntent extends Intent {
  const RecalculateIntent();
}
