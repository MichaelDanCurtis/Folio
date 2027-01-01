import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'rust/frb_generated.dart';
import 'rust/api.dart' as rust;
import 'sheet_autofit.dart';

typedef CoreCall = Future<Map<String, dynamic>> Function(Map<String, dynamic>);

class CoreBridge {
  /// The engine session this bridge talks to (D01.07). Each open file tab
  /// has its own; `null` is the first tab's engine.
  final String? session;
  CoreBridge({this.session});
  Future<void> _tail = Future.value();
  Future<void>? _closing;
  static Future<void> initialize() async {
    final contents = File(Platform.resolvedExecutable).parent.parent.path;
    final candidates = [
      Platform.environment['FOLIO_CORE_PATH'],
      const String.fromEnvironment('FOLIO_CORE_PATH'),
      '$contents/Frameworks/libfolio_core.dylib',
      '${Directory.current.path}/rust/target/release/libfolio_core.dylib',
    ];
    final path = candidates.whereType<String>().firstWhere(
      (p) => File(p).existsSync(),
      orElse: () => throw StateError(
        'The Rust engine was not packaged. Run scripts/build_macos.sh.',
      ),
    );
    await RustLib.init(externalLibrary: ExternalLibrary.open(path));
  }

  Future<Map<String, dynamic>> call(Map<String, dynamic> request) =>
      transaction((dispatch) => dispatch(request));

  /// Keep reads, saves and later edits outside the complete prepare/measure/
  /// commit sequence. A failed measurement never publishes half an edit.
  Future<T> transaction<T>(Future<T> Function(CoreCall dispatch) action) {
    if (_closing != null) {
      return Future.error(StateError('This file has closed.'));
    }
    final complete = Completer<T>();
    _tail = _tail.then((_) async {
      try {
        complete.complete(await action(_dispatch));
      } catch (e, st) {
        complete.completeError(e, st);
      }
    });
    return complete.future;
  }

  /// Finish already queued actions, then release the session exactly once.
  /// A late callback from this tab must never reopen a session or act on a
  /// different file that has since taken the default slot.
  Future<void> close() => _closing ??= transaction((dispatch) async {
    await dispatch({'op': 'closeSession'});
  });

  Future<Map<String, dynamic>> _dispatch(Map<String, dynamic> request) async {
    final result =
        jsonDecode(
              await rust.dispatch(
                request: jsonEncode(
                  session == null ? request : {...request, 'session': session},
                ),
              ),
            )
            as Map;
    if (result['ok'] != true) throw StateError(result['error'].toString());
    return Map<String, dynamic>.from(result['value']);
  }
}

/// Keys every full engine snapshot has. Any other key belongs to the one
/// response that carried it (for example `documentHistoryChange`).
const _snapshotKeys = {
  'blankWorkspace',
  'fileStates',
  'workspace',
  'calculated',
  'formatted',
  'conditionalWarnings',
  'date1904',
  'calculationError',
  'cellErrorCounts',
  'iteration',
  'canUndo',
  'canRedo',
  'evaluatedCells',
  'localCalendarDay',
  'localUtcOffset',
  'rows',
  'columns',
  'epoch',
};

/// The engine's map key order: its JSON objects are sorted by UTF-8 bytes,
/// which is Unicode code point order.
int _engineKeyOrder(String a, String b) {
  final x = a.runes.iterator, y = b.runes.iterator;
  while (true) {
    final more = (x.moveNext(), y.moveNext());
    if (!more.$1 || !more.$2) return more.$1 ? 1 : (more.$2 ? -1 : 0);
    final d = x.current - y.current;
    if (d != 0) return d;
  }
}

/// Sets [key] in [map] (owned by the caller), keeping the engine's key order
/// so the result encodes exactly as a full snapshot would.
void _setInOrder(Map<String, dynamic> map, String key, Object? value) {
  if (map.containsKey(key) ||
      map.isEmpty ||
      _engineKeyOrder(map.keys.last, key) < 0) {
    map[key] = value;
    return;
  }
  final entries = map.entries.toList();
  map.clear();
  var placed = false;
  for (final entry in entries) {
    if (!placed && _engineKeyOrder(key, entry.key) < 0) {
      map[key] = value;
      placed = true;
    }
    map[entry.key] = entry.value;
  }
  if (!placed) map[key] = value;
}

/// The engine state after [response], given the state [base] the request was
/// made against. A `{"delta": …}` response lists only what changed; parts of
/// [base] it doesn't touch are shared, never modified, so earlier snapshots
/// stay valid. Deltas omit `fileStates`, which keep [base]'s value.
@visibleForTesting
Map<String, dynamic> applyEngineDelta(
  Map<String, dynamic> base,
  Map<String, dynamic> response,
) {
  final delta = response['delta'] as Map?;
  if (delta == null) return response;
  final next = <String, dynamic>{
    for (final MapEntry(:key, :value) in base.entries)
      if (_snapshotKeys.contains(key)) key: value,
  };
  // Containers already copied for this delta may be written in place.
  final copied = Set<Object>.identity();
  T own<T extends Object>(T value) {
    if (copied.contains(value)) return value;
    final copy =
        switch (value) {
              Map() => Map<String, dynamic>.of(value as Map<String, dynamic>),
              List() => List<dynamic>.of(value),
              _ => throw StateError('Cannot edit ${value.runtimeType}'),
            }
            as T;
    copied.add(copy);
    return copy;
  }

  next['workspace'] = own(next['workspace'] as Object);
  for (final op in delta['workspace'] as List) {
    final path = op['path'] as List;
    Object node = next['workspace'] as Object;
    for (final key in path.take(path.length - 1)) {
      final container = node as dynamic;
      final child = own(container[key] as Object);
      container[key] = child;
      node = child;
    }
    final last = path.last;
    if ((op as Map).containsKey('value')) {
      if (node is Map<String, dynamic>) {
        _setInOrder(node, last as String, op['value']);
      } else {
        (node as List)[last as int] = op['value'];
      }
    } else {
      (node as Map).remove(last);
    }
  }
  for (final key in const ['calculated', 'formatted']) {
    final all = next[key] = own(next[key] as Object) as Map<String, dynamic>;
    for (final MapEntry(key: id, value: cells) in (delta[key] as Map).entries) {
      final sheet = all[id] = own(all[id] as Object? ?? <String, dynamic>{});
      for (final MapEntry(key: address, value: value)
          in (cells as Map).entries) {
        if (value == null) {
          (sheet as Map).remove(address);
        } else {
          _setInOrder(sheet as Map<String, dynamic>, address, value);
        }
      }
    }
  }
  for (final MapEntry(:key, :value) in (delta['set'] as Map).entries) {
    _setInOrder(next, key as String, value);
  }
  for (final MapEntry(:key, :value) in response.entries) {
    if (key != 'delta') _setInOrder(next, key, value);
  }
  return next;
}

class WorkspaceModel extends ChangeNotifier {
  final CoreBridge core;
  final String recoveryPath;
  Map<String, dynamic> snapshot = {};
  // The epoch whose file-state digests `snapshot['fileStates']` holds.
  // Deltas don't carry digests; `flush` (run by the save timer shortly
  // after every edit) fetches them.
  Object? _fileStatesEpoch;
  String saveStatus = 'Opening…';
  String? error;
  String? _documentSaveError;
  int documentEpoch = 0;
  // An open/new document starts a new selection context. Ordinary committed
  // refreshes (including Undo/Redo) retain the current editor position.
  int documentSession = 0;
  Timer? _saveTimer;
  bool recoveryBlocked = false, recovered = false, _closedRecovery = false;
  bool _disposed = false;
  TextScaler rowTextScaler = TextScaler.noScaling;
  TextDirection rowTextDirection = TextDirection.ltr;
  @visibleForTesting
  Future<Map<String, dynamic>> Function(Map<String, dynamic>)? rowMeasurer;
  void _changed() {
    if (!_disposed) notifyListeners();
  }

  WorkspaceModel(this.core, this.recoveryPath);
  Map<String, dynamic> get workspace =>
      Map<String, dynamic>.from(snapshot['workspace'] ?? {});
  List<dynamic> get sheets => workspace['sheets'] ?? [];
  int get revision => workspace['revision'] ?? 0;
  bool get canUndo => snapshot['canUndo'] == true;
  bool get canRedo => snapshot['canRedo'] == true;
  Future<void> initialize() async {
    snapshot = await core.call({'op': 'get'});
    if (File(recoveryPath).existsSync()) {
      try {
        snapshot = await core.call({'op': 'load', 'path': recoveryPath});
        recovered = true;
      } catch (e) {
        final backup =
            '$recoveryPath.unreadable-${DateTime.now().millisecondsSinceEpoch}';
        try {
          await File(recoveryPath).copy(backup);
          error =
              'The saved workspace could not be opened. Its original contents are preserved at $backup. $e';
        } catch (_) {
          recoveryBlocked = true;
          error =
              'The saved workspace could not be opened. Save a copy of new work before closing. The original file remains at $recoveryPath. $e';
        }
      }
    }
    saveStatus = recoveryBlocked
        ? 'Recovery file needs attention'
        : 'Saved on this Mac';
    _changed();
  }

  // A late release after a tab closes must not recreate its engine session.
  Future<Map<String, dynamic>> painterCommand(Map<String, dynamic> action) {
    if (_disposed && action['op'] == 'releaseFormats') return Future.value({});
    if (_disposed) throw StateError('This workbook has closed.');
    return core.call(action);
  }

  Future<void> mutate(
    Map<String, dynamic> request, {
    bool refreshDocument = false,
  }) async {
    const measuredEdits = {
      'cells',
      'enterCell',
      'goalSeekAccept',
      'repairDecimals',
      'setIteration',
      'scenarioShow',
      'scenarioSummary',
      'apply',
      'formatCells',
      'conditionalFormat',
      'formatCellText',
      'fillCells',
      'pasteCells',
      'paintFormats',
      'sheetGeometry',
      'structure',
      'table',
      'sortRange',
      'autoFilter',
    };
    var viaDelta = false;
    final result = await core.transaction((dispatch) async {
      // Ask for changes against the state this model holds. The engine
      // answers with a full snapshot whenever that state isn't its latest.
      final base = snapshot;
      Future<Map<String, dynamic>> send(Map<String, dynamic> r) async {
        final response = await dispatch({
          ...r,
          if (base['epoch'] != null) 'delta': base['epoch'],
        });
        viaDelta = response.containsKey('delta');
        return applyEngineDelta(base, response);
      }

      if (!measuredEdits.contains(request['op'])) return send(request);
      final prepared = await send({'op': 'prepareLayoutEdit', 'edit': request});
      final token = prepared['layoutToken'];
      try {
        final sizes =
            await (rowMeasurer?.call(prepared) ??
                measureAutomaticRows(
                  prepared,
                  scaler: rowTextScaler,
                  direction: rowTextDirection,
                ));
        if (_disposed) {
          throw StateError('The workspace closed before the edit completed.');
        }
        return await send({
          'op': 'commitLayoutEdit',
          'token': token,
          'sizes': sizes,
        });
      } catch (_) {
        await dispatch({'op': 'cancelLayoutEdit', 'token': token});
        rethrow;
      }
    });
    _adopt(result, statesCurrent: !viaDelta);
    if (_disposed) return;
    if (request['op'] == 'document') {
      if (error == _documentSaveError) error = null;
      _documentSaveError = null;
    }
    if (request['op'] == 'new' ||
        request['op'] == 'newFromTemplate' ||
        request['op'] == 'load' ||
        (request['op'] == 'importOffice' &&
            ['docx', 'dotx'].contains(
              (request['path'] as String).split('.').last.toLowerCase(),
            ))) {
      documentSession++;
    }
    if (refreshDocument) documentEpoch++;
    _scheduleSave();
  }

  void _scheduleSave() {
    saveStatus = recoveryBlocked
        ? 'Save a copy to keep your changes'
        : 'Saving…';
    _changed();
    _saveTimer?.cancel();
    _saveTimer = Timer(
      const Duration(milliseconds: 350),
      () => flush().catchError((Object e) {
        error = e.toString();
        saveStatus = 'Save failed';
        _changed();
      }),
    );
  }

  Map<String, dynamic> get _transferVersion => {
    'epoch': snapshot['epoch'],
    'id': workspace['id'],
    'revision': revision,
  };

  /// Preview and commit both go through the two tab queues. The engine
  /// verifies both versions again after acquiring its own ordered locks.
  Future<Map<String, dynamic>> transferWorksheet(
    WorkspaceModel target, {
    required Map<String, dynamic> request,
    Map<String, dynamic>? preview,
  }) async {
    if (core.session == target.core.session) {
      throw StateError('Select a different workbook.');
    }
    final first = (core.session ?? '').compareTo(target.core.session ?? '') < 0;
    final a = first ? core : target.core, b = first ? target.core : core;
    return a.transaction(
      (firstCall) => b.transaction((secondCall) async {
        for (final model in [this, target]) {
          if (model._disposed ||
              model._closedRecovery ||
              model.recoveryBlocked ||
              model._documentSaveError != null) {
            throw StateError(
              'Save both workbooks and review the transfer again.',
            );
          }
        }
        final call = first ? firstCall : secondCall;
        final sourceVersion = preview?['source'] ?? _transferVersion;
        final targetVersion = preview?['target'] ?? target._transferVersion;
        final result = await call({
          ...request,
          'op': 'transferSheet',
          'targetSession': target.core.session,
          'source': sourceVersion,
          'target': targetVersion,
          'preview': preview == null,
          if (preview != null) 'approved': preview['plan'],
          if (preview != null) 'targetRecovery': target.recoveryPath,
        });
        if (preview == null) {
          return {
            'plan': result['plan'],
            'source': sourceVersion,
            'target': targetVersion,
          };
        }
        // Publish both snapshots before notifying either screen. Moving a
        // sheet never edits the linked document, so retain its selection.
        target._adopt(
          Map<String, dynamic>.from(result['target']),
          statesCurrent: true,
        );
        if (result['source'] case final Map source) {
          _adopt(Map<String, dynamic>.from(source), statesCurrent: true);
        }
        // The engine wrote the destination recovery before publishing the
        // move, so even a crash during source autosave keeps a complete copy.
        target._saveTimer?.cancel();
        target.saveStatus = 'Saved on this Mac';
        target._changed();
        if (result['source'] != null) _scheduleSave();
        return result;
      }),
    );
  }

  /// Makes [next] the current snapshot. Full snapshots carry current
  /// file-state digests; after a delta the next `flush` refreshes them.
  void _adopt(Map<String, dynamic> next, {required bool statesCurrent}) {
    snapshot = next;
    if (statesCurrent) _fileStatesEpoch = next['epoch'];
  }

  /// File-state digests for the current snapshot, fetched if a delta left
  /// them stale. Decisions about saving or leaving files must use these.
  Future<Map> currentFileStates() async {
    await refreshFileStates();
    return snapshot['fileStates'] as Map? ?? {};
  }

  Future<void> refreshFileStates() async {
    if (_fileStatesEpoch == snapshot['epoch']) return;
    final result = await core.call({'op': 'fileStates'});
    if (_disposed || result['epoch'] != snapshot['epoch']) return;
    snapshot = {...snapshot, 'fileStates': result['fileStates']};
    _fileStatesEpoch = result['epoch'];
    _changed();
  }

  /// Publish fresh calculations without a save timer, document replacement or
  /// Undo entry. Queue behind complete edits and ignore a superseded snapshot.
  Future<void> refreshCalculations({bool force = false}) async {
    final id = workspace['id'], epoch = documentEpoch;
    final next = await core.transaction((dispatch) async {
      // A calendar check is a no-op unless the local day or offset changed.
      // Keep NOW fixed within an unchanged calendar until explicitly calculated.
      if (!force) {
        final current = await dispatch({'op': 'get'});
        final now = DateTime.now();
        final utcDay = DateTime.utc(now.year, now.month, now.day);
        final day = utcDay.difference(DateTime.utc(1)).inDays + 1;
        if (current['localCalendarDay'] == day &&
            current['localUtcOffset'] == now.timeZoneOffset.inSeconds) {
          return current;
        }
      }
      final prepared = await dispatch({
        'op': 'prepareLayoutEdit',
        'edit': {'op': force ? 'recalculate' : 'refreshCalendar'},
      });
      final token = prepared['layoutToken'];
      try {
        final sizes =
            await (rowMeasurer?.call(prepared) ??
                measureAutomaticRows(
                  prepared,
                  scaler: rowTextScaler,
                  direction: rowTextDirection,
                ));
        if (_disposed) {
          throw StateError('The workspace closed during calculation.');
        }
        final result = await dispatch({
          'op': 'commitLayoutEdit',
          'token': token,
          'sizes': sizes,
        });
        if (!_closedRecovery &&
            !recoveryBlocked &&
            jsonEncode(result['workspace']) != jsonEncode(workspace)) {
          await dispatch({'op': 'save', 'path': recoveryPath});
        }
        return result;
      } catch (_) {
        await dispatch({'op': 'cancelLayoutEdit', 'token': token});
        rethrow;
      }
    });
    if (_disposed ||
        epoch != documentEpoch ||
        id != workspace['id'] ||
        next['workspace']['id'] != id ||
        (next['workspace']['revision'] as int) < revision ||
        (next['evaluatedCells'] as int) <
            (snapshot['evaluatedCells'] as int? ?? 0)) {
      return;
    }
    if (next['evaluatedCells'] == snapshot['evaluatedCells']) return;
    snapshot = next;
    _changed();
  }

  void recordDocumentSaveFailure(Object failure) {
    _documentSaveError = failure.toString();
    error = _documentSaveError;
    saveStatus = 'Document changes not saved';
    _saveTimer?.cancel();
    _changed();
  }

  /// User explicitly discarded the uncommitted editor draft. The serialized
  /// read drains preceding writes without adding a history entry.
  Future<void> restoreCommittedDocument() async {
    snapshot = await core.transaction((dispatch) => dispatch({'op': 'get'}));
    if (_disposed) return;
    if (error == _documentSaveError) error = null;
    _documentSaveError = null;
    documentEpoch++;
    _changed();
    await flush();
  }

  Future<void> flush() async {
    _saveTimer?.cancel();
    if (_closedRecovery) return;
    if (_documentSaveError != null) throw StateError(_documentSaveError!);
    if (recoveryBlocked) {
      throw StateError(
        'Save a copy before closing: the recovery file cannot be overwritten safely.',
      );
    }
    final (saved, states) = await core.transaction((dispatch) async {
      // A flush can already be queued when Don't Save closes persistence.
      // Recheck inside the same engine queue as the blank recovery write.
      if (_closedRecovery) return (false, null);
      await dispatch({'op': 'save', 'path': recoveryPath});
      // Digests a delta left stale, fetched in the same engine turn.
      final states = _fileStatesEpoch == snapshot['epoch']
          ? null
          : await dispatch({'op': 'fileStates'});
      return (true, states);
    });
    if (!saved) return;
    if (states != null && states['epoch'] == snapshot['epoch']) {
      snapshot = {...snapshot, 'fileStates': states['fileStates']};
      _fileStatesEpoch = states['epoch'];
    }
    saveStatus = 'Saved on this Mac';
    _changed();
  }

  /// Keep the live model/history intact until the OS actually closes the app.
  /// A failed atomic blank write leaves both edits and recovery available.
  Future<void> discardRecoveryOnClose() async {
    _saveTimer?.cancel();
    await core.transaction((dispatch) async {
      await dispatch({'op': 'saveEmptyWorkspace', 'path': recoveryPath});
      _closedRecovery = true;
    });
    _saveTimer?.cancel();
  }

  /// A later tab failed to close. The live engine still has the user's work.
  Future<void> resumeRecoveryAfterCancelledClose() async {
    if (!_closedRecovery || _disposed) return;
    _closedRecovery = false;
    await flush();
  }

  Future<void> open(String path, {bool recover = false}) async {
    await flush();
    snapshot = await core.call({
      'op': recover ? 'recoverWorkspace' : 'load',
      'path': path,
    });
    recoveryBlocked = false;
    documentSession++;
    documentEpoch++;
    await flush();
    _changed();
  }

  Future<void> newWorkspace() async {
    await mutate({'op': 'new', 'blank': true}, refreshDocument: true);
    recoveryBlocked = false;
    await flush();
  }

  Future<void> saveCopy(String path) async {
    await core.call({'op': 'save', 'path': path});
  }

  /// Only after the tab has committed its close and left the widget tree.
  /// FolioApp holds the first model for the app lifetime, even if the user
  /// closes that tab. Drop its last decoded workbook and document as well.
  Future<void> releaseClosedTab() async {
    dispose();
    try {
      await core.close();
    } finally {
      snapshot = {};
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _saveTimer?.cancel();
    super.dispose();
  }
}
