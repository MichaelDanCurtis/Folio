import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_native/main.dart';
import 'package:folio_native/src/document_clipboard.dart';
import 'package:folio_native/src/proofreading.dart';
import 'package:folio_native/src/working_files.dart';
import 'package:folio_native/src/workspace_file_commands.dart';
import 'package:folio_native/src/workspace_tabs.dart';

/// An isolated data folder with the real Flutter shell, disk and Rust engines.
/// Only system panels and sandbox grants are substituted. Each test file that
/// uses this harness initializes the native library once in setUpAll.
class DesktopWorkflow {
  DesktopWorkflow(this.tester, {this.documentClipboard, this.desktopHost});
  final DesktopHost? desktopHost;
  final DocumentClipboard? documentClipboard;
  final WidgetTester tester;
  late final Directory root;
  String? picked;
  static const selector = MethodChannel('plugins.flutter.io/file_selector');
  WorkspaceTabsState get host => tester.state(find.byType(WorkspaceTabs));
  WorkspaceScreenState get screen =>
      host.current.key.currentState! as WorkspaceScreenState;

  Future<void> start() async {
    tester.view.physicalSize = const Size(1440, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(fileMenuChannel, (_) async => null);
    messenger.setMockMethodCallHandler(
      selector,
      (call) async => call.method == 'openFile'
          ? (picked == null ? null : [picked])
          : picked,
    );
    messenger.setMockMethodCallHandler(fileAccessChannel, (call) async {
      if (call.method == 'release') return null;
      final args = call.arguments as Map;
      if (call.method == 'capture') return args['path'];
      return {
        'path': args['bookmark'],
        'bookmark': args['bookmark'],
        'lease': 'test',
      };
    });
    addTearDown(() {
      for (final channel in [fileMenuChannel, selector, fileAccessChannel]) {
        messenger.setMockMethodCallHandler(channel, null);
      }
    });
    root = Directory.systemTemp.createTempSync('folio-daily-');
    addTearDown(() async {
      if (find.byType(WorkspaceTabs).evaluate().isNotEmpty) await stop();
      root.deleteSync(recursive: true);
    });
    await launch();
  }

  Future<void> launch() async {
    final model = await drive(() => openWorkspaceTab(root.path, 'main'));
    await tester.pumpWidget(
      FolioApp(
        desktopHost: desktopHost,
        model: model,
        agentDirectory: '${root.path}/agent',
        documentClipboard: documentClipboard,
      ),
    );
    final expected = readOpenTabs(root.path);
    await until(
      () =>
          host.tabs.length == expected.ids.length &&
          host.current.id == expected.ids[expected.active],
    );
    for (final tab in host.tabs) {
      await drive(
        () => (tab.key.currentState! as WorkspaceScreenState).filesReady,
      );
    }
  }

  Future<void> stop() async {
    final models = host.tabs.map((tab) => tab.model).toList();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    for (final model in models) {
      model.dispose();
      await drive(model.core.close);
    }
  }

  Future<void> until(
    bool Function() ready, {
    Duration timeout = const Duration(seconds: 10),
  }) async {
    // Native engine calls run in real time, independently of the widget clock.
    final elapsed = Stopwatch()..start();
    while (!ready() && elapsed.elapsed < timeout) {
      await tester.pump(const Duration(milliseconds: 20));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 4)),
      );
    }
    expect(
      ready(),
      isTrue,
      reason: 'The desktop operation did not complete within $timeout',
    );
    await tester.pumpAndSettle();
  }

  Future<T> drive<T>(
    Future<T> Function() operation, {
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final done = Completer<void>();
    late T result;
    Object? error;
    StackTrace? trace;
    unawaited(
      Future.sync(operation)
          .then(
            (value) {
              result = value;
            },
            onError: (Object e, StackTrace st) {
              error = e;
              trace = st;
            },
          )
          .whenComplete(done.complete),
    );
    await until(() => done.isCompleted, timeout: timeout);
    if (error != null) Error.throwWithStackTrace(error!, trace!);
    return result;
  }

  /// A cold Harper check builds the native dictionary. Its first response
  /// can take longer than ordinary editor actions on shared debug runners.
  Future<void> checkWriting(ProofreadingController proof) async {
    await drive(proof.checkNow, timeout: const Duration(seconds: 30));
    await until(() => !proof.busy);
    expect(proof.error, isNull);
  }

  /// Quit serially stages, renders and saves each tab before releasing any
  /// of them. Give each tab the same deadline as a single file operation.
  Future<bool> prepareQuit() => drive(
    host.prepareCloseAll,
    timeout: Duration(seconds: 10 * host.tabs.length),
  );

  Future<void> command(WorkspaceFileCommand command) =>
      drive(() => screen.fileCommand(command));

  Future<void> select(int index) async {
    host.select(index);
    await tester.pumpAndSettle();
  }

  Future<void> cell(String address, String value) => drive(
    () => screen.model.mutate({
      'op': 'cells',
      'cells': [
        {'sheetId': screen.sheetId, 'address': address, 'value': value},
      ],
    }),
  );

  void type(String text, {int at = 0}) => screen.editor.replaceText(
    at,
    0,
    text,
    TextSelection.collapsed(offset: at + text.length),
  );
}
