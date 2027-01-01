// Several open files (D01.07) and the restored session (D01.09). Each tab is
// a workspace with its own engine session and recovery file; only the
// active tab takes keyboard focus, animates and owns the native menus.
import 'command_buttons.dart';
import 'close_frame.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppExitResponse;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'core.dart';
import 'working_files.dart';

const lifecycleChannel = MethodChannel('folio/lifecycle');

/// Native window controls sit over Flutter content on macOS.
const double macWindowControlsWidth = 86;

/// One open workspace. The first tab (`main`) uses the engine's default
/// session and the data folder's own recovery file.
class WorkspaceTab extends ChangeNotifier {
  final String id;
  final WorkspaceModel model;
  final GlobalKey key = GlobalKey();
  final WorkingFiles files;
  bool spreadsheet;
  String? sheetId;
  WorkspaceTab(
    this.id,
    this.model, {
    this.spreadsheet = false,
    this.sheetId,
    WorkingFileAccess? fileAccess,
  }) : files = WorkingFiles(
         '${File(model.recoveryPath).parent.path}/working-files.json',
         access: fileAccess,
       );

  void filesChanged() => notifyListeners();

  List<WorkingFile> get boundFiles => [
    for (final kind in WorkingFileKind.values)
      ?files.bound(model.workspace, kind),
  ];

  String get title {
    final title = '${model.workspace['title'] ?? ''}'.trim();
    if (title.isNotEmpty && title != 'Untitled workspace') return title;
    return files.active(model.workspace, spreadsheet)?.name ??
        boundFiles.firstOrNull?.name ??
        (title.isEmpty ? 'Untitled' : title);
  }

  bool get hasChanges =>
      files.workspaceId != null &&
      files
          .pending(
            model.workspace,
            model.snapshot['fileStates'] as Map? ?? {},
            model.revision,
          )
          .isNotEmpty;

  String get description => [
    title,
    for (final file in boundFiles) file.path,
    if (hasChanges) 'Unsaved changes',
  ].join('\n');
}

/// Where a tab keeps its recovery file.
String workspaceTabRecoveryPath(String dataDirectory, String id) => id == 'main'
    ? '$dataDirectory/workspace.folio'
    : '$dataDirectory/tabs/$id/workspace.folio';

/// Opens the workspace a tab keeps in [dataDirectory].
Future<WorkspaceModel> openWorkspaceTab(String dataDirectory, String id) async {
  final path = workspaceTabRecoveryPath(dataDirectory, id);
  await Directory(File(path).parent.path).create(recursive: true);
  final fresh = !File(path).existsSync();
  final model = WorkspaceModel(
    CoreBridge(session: id == 'main' ? null : id),
    path,
  );
  try {
    await model.initialize();
    // A new tab starts blank, not with the engine's sample workspace.
    if (fresh) await model.newWorkspace();
    return model;
  } catch (_) {
    model.dispose();
    await model.core.close();
    rethrow;
  }
}

/// The tabs a data folder had open, and which was in front.
typedef OpenTabs = ({
  List<String> ids,
  int active,
  Map<String, String> workbooks,
});

OpenTabs readOpenTabs(String dataDirectory) {
  const first = (ids: ['main'], active: 0, workbooks: <String, String>{});
  try {
    final file = File('$dataDirectory/tabs.json');
    if (!file.existsSync()) return first;
    final stored = jsonDecode(file.readAsStringSync()) as Map;
    final raw = stored['tabs'] as List;
    final index = stored['active'] is int ? stored['active'] as int : 0;
    final front = index >= 0 && index < raw.length ? raw[index] : null;
    final ids = <String>{
      for (final id in raw)
        if (id is String &&
            RegExp(r'^[a-z0-9]{1,24}$').hasMatch(id) &&
            (id == 'main' ||
                File(workspaceTabRecoveryPath(dataDirectory, id)).existsSync()))
          id,
    }.toList();
    if (ids.isEmpty) return first;
    final views = stored['workbooks'];
    final workbooks = <String, String>{
      if (views is Map)
        for (final id in ids)
          if (views[id] is String) id: views[id] as String,
    };
    final active = front is String ? ids.indexOf(front) : -1;
    return (
      ids: ids,
      active: active < 0 ? index.clamp(0, ids.length - 1) : active,
      workbooks: workbooks,
    );
  } catch (_) {
    return first;
  }
}

/// A tab stays locked while the rest of the window answers the Quit request.
/// Saving to a named file is immediate. Discarding recovery and shutting down
/// services must wait until *every* tab agrees to close.
class PendingWorkspaceClose {
  const PendingWorkspaceClose({
    required this.discard,
    required this.commitRecovery,
    required this.finish,
    required this.cancel,
  });
  final bool discard;
  final Future<void> Function() commitRecovery;
  final VoidCallback finish;
  final Future<void> Function() cancel;
}

Future<bool> closeWorkspaces<T>(
  Iterable<T> order,
  Future<PendingWorkspaceClose?> Function(T) stage, {
  void Function(Set<T> discarded)? remember,
}) async {
  final pending = <T, PendingWorkspaceClose>{};
  var complete = false;
  try {
    for (final tab in order) {
      final close = await stage(tab);
      if (close == null) return false;
      pending[tab] = close;
    }
    for (final close in pending.values) {
      await close.commitRecovery();
    }
    remember?.call({
      for (final entry in pending.entries)
        if (entry.value.discard) entry.key,
    });
    for (final close in pending.values) {
      close.finish();
    }
    complete = true;
    return true;
  } finally {
    if (!complete) {
      // Always unlock all tabs, even if a recovery write itself fails.
      await Future.wait([for (final close in pending.values) close.cancel()]);
    }
  }
}

class WorkspaceTabs extends StatefulWidget {
  /// The workspace the app opened with (the `main` tab).
  final WorkspaceModel first;
  final String dataDirectory;
  final Widget Function(
    BuildContext context,
    WorkspaceTab tab,
    bool active,
    WorkspaceTabsState host,
  )
  buildTab;

  /// Asks a tab's workspace to save or discard its work before it closes.
  final Future<PendingWorkspaceClose?> Function(WorkspaceTab tab, bool removing)
  prepareClose;

  /// Runs Open in a tab.
  final Future<void> Function(WorkspaceTab tab) open;
  final ValueChanged<WorkspaceTab>? onFocusEditor;

  /// Follows the tab in front, for app-wide settings that come from it.
  final ValueNotifier<WorkspaceModel>? activeModel;

  /// Reopens the tabs the data folder had open when it was last closed.
  final bool restore;

  /// Shared by the first tab, restored tabs and new transfer destinations.
  final WorkingFileAccess? fileAccess;

  const WorkspaceTabs({
    this.fileAccess,
    super.key,
    required this.first,
    required this.dataDirectory,
    required this.buildTab,
    this.onFocusEditor,
    required this.prepareClose,
    required this.open,
    this.activeModel,
    this.restore = true,
  });

  @override
  State<WorkspaceTabs> createState() => WorkspaceTabsState();
}

class WorkspaceTabsState extends State<WorkspaceTabs> {
  final tabs = <WorkspaceTab>[];
  static const _tabWidth = 220.0;
  final _stripScroll = ScrollController(keepScrollOffset: false);
  bool _revealPending = false;
  int active = 0;
  bool _busy = false, _quitPrepared = false;
  AppLifecycleListener? _lifecycle;

  WorkspaceTab get current => tabs[active];

  @override
  void initState() {
    super.initState();
    final stored = widget.restore ? readOpenTabs(widget.dataDirectory) : null;
    tabs.add(
      WorkspaceTab(
        'main',
        widget.first,
        fileAccess: widget.fileAccess,
        spreadsheet: stored?.workbooks.containsKey('main') ?? false,
        sheetId: stored?.workbooks['main'],
      ),
    );
    lifecycleChannel.setMethodCallHandler((call) async {
      if (call.method == 'prepareClose') return prepareCloseAll();
      return null;
    });
    _lifecycle = AppLifecycleListener(
      onExitRequested: () async => await prepareCloseAll()
          ? AppExitResponse.exit
          : AppExitResponse.cancel,
    );
    if (stored != null &&
        (stored.ids.length != 1 || stored.ids.single != 'main')) {
      _busy = true;
      unawaited(_restore(stored).whenComplete(() => _busy = false));
    }
  }

  Future<void> _restore(OpenTabs stored) async {
    final front = stored.ids[stored.active];
    final restored = <WorkspaceTab>[];
    for (final id in stored.ids) {
      if (id == 'main') {
        restored.add(tabs.first);
        continue;
      }
      try {
        restored.add(
          WorkspaceTab(
            id,
            await openWorkspaceTab(widget.dataDirectory, id),
            fileAccess: widget.fileAccess,
            spreadsheet: stored.workbooks.containsKey(id),
            sheetId: stored.workbooks[id],
          ),
        );
      } catch (_) {
        // A tab whose recovery file cannot be read stays closed; its file is
        // kept for Recent Files and Recovery.
      }
    }
    if (!mounted) {
      for (final tab in restored) {
        if (tab.id != 'main') {
          tab.dispose();
          tab.model.dispose();
          await tab.model.core.close();
        }
      }
      return;
    }
    final main = tabs.first;
    // A closed first tab keeps no work. If its recovery isn't blank, keep it.
    final dropMain =
        !restored.contains(main) &&
        restored.isNotEmpty &&
        widget.first.snapshot['blankWorkspace'] == true;
    if (!dropMain && !restored.contains(main)) restored.insert(0, main);
    setState(() {
      tabs
        ..clear()
        ..addAll(restored);
      final index = tabs.indexWhere((tab) => tab.id == front);
      active = index < 0 ? 0 : index;
    });
    _publishActive();
    if (dropMain) {
      await WidgetsBinding.instance.endOfFrame;
      await _release(main);
    }
  }

  void viewChanged(WorkspaceTab tab, bool spreadsheet, String sheetId) {
    if (!mounted || !tabs.contains(tab) || _quitPrepared) return;
    if (tab.spreadsheet == spreadsheet && tab.sheetId == sheetId) return;
    tab.spreadsheet = spreadsheet;
    tab.sheetId = sheetId;
    tab.filesChanged();
    if (!_busy) _remember();
  }

  void _publishActive() {
    widget.activeModel?.value = current.model;
    _revealActive();
  }

  /// Wait for the list to include a newly opened or restored tab. Preserve
  /// manual scrolling until the selection or viewport actually changes.
  void _revealActive() {
    if (_revealPending) return;
    _revealPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _revealPending = false;
      if (!mounted || !_stripScroll.hasClients || tabs.length < 2) return;
      final position = _stripScroll.position;
      if (!position.hasContentDimensions) return;
      final start = active * _tabWidth;
      final visible = position.viewportDimension;
      final end = start + _tabWidth;
      var target = position.pixels;
      if (start < target || visible <= _tabWidth) {
        target = start;
      } else if (end > target + visible) {
        target = end - visible;
      }
      target = target.clamp(position.minScrollExtent, position.maxScrollExtent);
      if (target != position.pixels) _stripScroll.jumpTo(target);
    });
  }

  /// Records the open tabs so the next launch restores them.
  void _remember({
    Set<WorkspaceTab> discarded = const {},
    bool requiredForRecovery = false,
    WorkspaceTab? pending,
  }) {
    final file = File('${widget.dataDirectory}/tabs.json');
    final open = [
      for (final tab in tabs)
        if (!discarded.contains(tab)) tab,
      ?pending,
    ];
    try {
      if (open.isEmpty ||
          (open.length == 1 &&
              open.single.id == 'main' &&
              !open.single.spreadsheet)) {
        if (file.existsSync()) file.deleteSync();
        return;
      }
      final index = open.indexOf(current);
      final temp = File('${file.path}.tmp');
      temp.writeAsStringSync(
        jsonEncode({
          'tabs': [for (final tab in open) tab.id],
          'active': index >= 0 ? index : active.clamp(0, open.length - 1),
          if (open.any((tab) => tab.spreadsheet))
            'workbooks': {
              for (final tab in open)
                if (tab.spreadsheet) tab.id: tab.sheetId ?? '',
            },
        }),
        flush: true,
      );
      temp.renameSync(file.path);
    } on FileSystemException {
      // Quitting and moving sheets depend on every recovery file being
      // reachable after a restart. Fail before removing any user data.
      if (requiredForRecovery) rethrow;
    }
  }

  String _newId({bool reuseMain = true}) {
    if (reuseMain && !tabs.any((t) => t.id == 'main')) return 'main';
    final random = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    var id = 't$random';
    while (tabs.any((t) => t.id == id) ||
        Directory('${widget.dataDirectory}/tabs/$id').existsSync()) {
      id = '${id}x';
    }
    return id;
  }

  void select(int index) {
    if (_busy || _quitPrepared) return;
    if (index == active) {
      _revealActive();
      WidgetsBinding.instance.scheduleFrame();
      return;
    }
    _select(index);
    _remember();
  }

  void _select(int index) {
    if (index < 0 || index >= tabs.length || index == active) return;
    setState(() => active = index);
    _publishActive();
  }

  /// Make a new tab discoverable on relaunch before the engine writes its
  /// recovery. Existing targets can also be missing after a prior I/O error.
  void rememberTransferDestination(WorkspaceTab target) {
    if (!_busy || _quitPrepared || target == current) {
      throw StateError('The destination changed. Review the transfer again.');
    }
    try {
      _remember(
        requiredForRecovery: true,
        pending: tabs.contains(target) ? null : target,
      );
    } on FileSystemException {
      throw StateError(
        'Could not save the open file list. Neither workbook changed. Check available storage and try again.',
      );
    }
  }

  /// Keep both sessions open until the engine publishes the transfer.
  /// A blank destination is opened privately and becomes a tab on success.
  Future<T?> withTransferDestination<T extends Object>(
    WorkspaceTab source,
    WorkspaceTab? destination,
    Future<T?> Function(WorkspaceTab target) apply,
  ) async {
    if (_busy ||
        _quitPrepared ||
        source != current ||
        (destination != null &&
            (!tabs.contains(destination) || destination == source))) {
      throw StateError('The open files changed. Review the destination again.');
    }
    _busy = true;
    try {
      final target = destination ?? await _emptyTransferTab();
      try {
        final result = await apply(target);
        if (destination == null) {
          if (result == null) {
            await _release(target);
          } else if (mounted) {
            setState(() => tabs.add(target));
            _remember();
          }
        }
        return result;
      } catch (_) {
        if (destination == null) {
          await _release(target);
          if (mounted) _remember();
        }
        rethrow;
      }
    } finally {
      _busy = false;
    }
  }

  Future<WorkspaceTab> _emptyTransferTab() async {
    final id = _newId(reuseMain: false);
    final model = await openWorkspaceTab(widget.dataDirectory, id);
    return WorkspaceTab(
      id,
      model,
      spreadsheet: true,
      fileAccess: widget.fileAccess,
    );
  }

  /// Opens a blank workspace in a new tab and brings it to the front.
  Future<WorkspaceTab?> newTab() async {
    if (_busy || _quitPrepared) return null;
    _busy = true;
    try {
      final id = _newId();
      final model = await openWorkspaceTab(widget.dataDirectory, id);
      if (!mounted) {
        model.dispose();
        await model.core.close();
        return null;
      }
      final tab = WorkspaceTab(id, model, fileAccess: widget.fileAccess);
      setState(() {
        tabs.add(tab);
        active = tabs.length - 1;
      });
      _publishActive();
      _remember();
      return tab;
    } finally {
      _busy = false;
    }
  }

  /// Runs Open in a new tab. A tab left blank by a cancelled Open closes.
  Future<void> openInNewTab() async {
    final front = current;
    final tab = await newTab();
    if (tab == null) return;
    _busy = true;
    final session = tab.model.documentSession;
    try {
      await WidgetsBinding.instance.endOfFrame;
      if (mounted) await widget.open(tab);
    } finally {
      try {
        if (mounted && tabs.contains(tab)) {
          if (tab.model.documentSession == session &&
              tab.model.snapshot['blankWorkspace'] == true &&
              tab.boundFiles.isEmpty) {
            _select(tabs.indexOf(front));
            await _remove(tab);
          } else {
            _remember();
          }
        }
      } finally {
        _busy = false;
      }
    }
  }

  /// Closes a tab after its workspace saves or discards its work. The last
  /// tab stays open.
  Future<bool> closeTab(WorkspaceTab tab) async {
    if (tabs.length < 2 || !tabs.contains(tab)) return false;
    return _close([tab], removing: true);
  }

  Future<bool> _close(
    List<WorkspaceTab> order, {
    required bool removing,
  }) async {
    if (_busy || _quitPrepared) return false;
    _busy = true;
    final front = current;
    try {
      final accepted = await closeWorkspaces<WorkspaceTab>(
        order,
        (tab) async {
          if (!mounted) return null;
          if (tab != current) {
            _select(tabs.indexOf(tab));
            await waitForCloseFrame();
          }
          if (!mounted) return null;
          return widget.prepareClose(tab, removing);
        },
        remember: removing
            ? null
            : (discarded) {
                _select(tabs.indexOf(front));
                _remember(discarded: discarded, requiredForRecovery: true);
              },
      );
      if (!accepted || !mounted) return false;
      if (removing) {
        if (front != order.single) _select(tabs.indexOf(front));
        await _remove(order.single);
      } else {
        _quitPrepared = true;
      }
      return true;
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Folio could not finish closing. $error')),
        );
      }
      return false;
    } finally {
      if (mounted && tabs.contains(front)) _select(tabs.indexOf(front));
      _busy = false;
    }
  }

  Future<void> _remove(WorkspaceTab tab) async {
    final index = tabs.indexOf(tab);
    if (index < 0) return;
    setState(() {
      tabs.removeAt(index);
      if (active > index || active >= tabs.length) active--;
      if (active < 0) active = 0;
    });
    _publishActive();
    _remember();
    // The workspace screen lets go of the model when it leaves the tree.
    await WidgetsBinding.instance.endOfFrame;
    await _release(tab);
  }

  Future<void> _release(WorkspaceTab tab) async {
    tab.dispose();
    try {
      await tab.model.releaseClosedTab();
      // The first tab shares the application data folder.
      if (tab.id == 'main') return;
      await Directory(
        '${widget.dataDirectory}/tabs/${tab.id}',
      ).delete(recursive: true);
    } catch (_) {
      // Left for the next launch's clean-up; the tab is no longer listed.
    }
  }

  /// Prepares every tab for the app to quit, front tab first. Each tab that
  /// has unsaved work comes to the front to ask.
  Future<bool> prepareCloseAll() async {
    if (_quitPrepared) return true;
    return _close([
      current,
      ...tabs.where((t) => t != current),
    ], removing: false);
  }

  @override
  void dispose() {
    lifecycleChannel.setMethodCallHandler(null);
    _lifecycle?.dispose();
    _stripScroll.dispose();
    for (final tab in tabs) {
      tab.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        if (tabs.length > 1)
          for (final reverse in [false, true])
            SingleActivator(
              LogicalKeyboardKey.f6,
              control: true,
              shift: reverse,
              includeRepeats: false,
            ): () =>
                select((active + (reverse ? -1 : 1)) % tabs.length),
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (tabs.length > 1)
            CallbackShortcuts(
              bindings: {
                if (widget.onFocusEditor != null)
                  for (final key in [
                    const SingleActivator(LogicalKeyboardKey.escape),
                    const SingleActivator(LogicalKeyboardKey.f6),
                    const SingleActivator(LogicalKeyboardKey.f6, shift: true),
                  ])
                    key: () => widget.onFocusEditor!(current),
              },
              child: _strip(),
            ),
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                for (final (index, tab) in tabs.indexed)
                  KeyedSubtree(
                    key: ValueKey('workspace-tab-${tab.id}'),
                    child: Offstage(
                      offstage: index != active,
                      child: TickerMode(
                        enabled: index == active,
                        // Tooltip overlays are outside Offstage. Dispose the
                        // hidden tab's overlays before its tickers are paused.
                        child: TooltipVisibility(
                          visible: index == active,
                          child: ExcludeFocus(
                            excluding: index != active,
                            child: widget.buildTab(
                              context,
                              tab,
                              index == active,
                              this,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _tabMenu() => commandMenu<WorkspaceTab>(
    key: const ValueKey('workspace-tab-list'),
    tooltip: 'Show all tabs',
    icon: const Icon(Icons.keyboard_arrow_down, size: 18),
    padding: EdgeInsets.zero,
    onSelected: (tab) => select(tabs.indexOf(tab)),
    itemBuilder: (context) => [
      for (final (index, tab) in tabs.indexed)
        CheckedPopupMenuItem<WorkspaceTab>(
          key: ValueKey('workspace-tab-option-${tab.id}'),
          value: tab,
          checked: tab == current,
          child: Tooltip(
            message: tab.description,
            child: Text(
              '${index + 1}. ${tab.title}${tab.hasChanges ? ' •' : ''}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
    ],
  );

  Widget _strip() => Material(
    key: const ValueKey('workspace-tab-strip'),
    color: const Color(0xffebe9e3),
    child: SizedBox(
      height: 32,
      child: Row(
        children: [
          // Keep the window controls outside the scrollable viewport so tabs
          // cannot slide behind Close, Minimize and Zoom.
          if (Theme.of(context).platform == TargetPlatform.macOS)
            const SizedBox(width: macWindowControlsWidth),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) => Row(
                children: [
                  Expanded(
                    child: NotificationListener<ScrollMetricsNotification>(
                      onNotification: (notification) {
                        if (notification.depth == 0) _revealActive();
                        return false;
                      },
                      child: ListView(
                        controller: _stripScroll,
                        itemExtent: _tabWidth,
                        scrollDirection: Axis.horizontal,
                        children: [
                          for (final (index, tab) in tabs.indexed)
                            AnimatedBuilder(
                              key: ValueKey(tab.id),
                              animation: Listenable.merge([tab, tab.model]),
                              builder: (context, _) => _TabChip(
                                key: ValueKey('workspace-tab-chip-${tab.id}'),
                                title: tab.title,
                                description: tab.description,
                                changed: tab.hasChanges,
                                selected: index == active,
                                onSelect: () => select(index),
                                onClose: () => unawaited(closeTab(tab)),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  if (tabs.length * _tabWidth > constraints.maxWidth)
                    _tabMenu(),
                ],
              ),
            ),
          ),
          commandButton(
            key: const ValueKey('workspace-tab-new'),
            tooltip: 'New tab',
            iconSize: 16,
            onPressed: () => unawaited(newTab()),
            icon: const Icon(Icons.add),
          ),
        ],
      ),
    ),
  );
}

class _TabChip extends StatelessWidget {
  final String title, description;
  final bool selected, changed;
  final VoidCallback onSelect, onClose;
  const _TabChip({
    super.key,
    required this.title,
    required this.description,
    required this.changed,
    required this.selected,
    required this.onSelect,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    button: true,
    label: description,
    child: Tooltip(
      message: description,
      excludeFromSemantics: true,
      child: InkWell(
        onTap: onSelect,
        child: Container(
          padding: const EdgeInsets.only(left: 12, right: 2),
          decoration: BoxDecoration(
            color: selected ? const Color(0xfff8f7f3) : null,
            border: const Border(right: BorderSide(color: Color(0xffd6d3cb))),
          ),
          child: Row(
            children: [
              if (changed)
                const Padding(
                  padding: EdgeInsets.only(right: 6),
                  child: Icon(Icons.circle, size: 7, color: Color(0xff185abd)),
                ),
              Expanded(
                child: Text(
                  title,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ),
              commandButton(
                tooltip: 'Close tab',
                iconSize: 13,
                onPressed: onClose,
                icon: const Icon(Icons.close),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
