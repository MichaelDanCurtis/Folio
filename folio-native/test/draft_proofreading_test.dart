import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart' as q;
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_native/src/core.dart';
import 'package:folio_native/src/document_codec.dart';
import 'package:folio_native/src/document_headers.dart';
import 'package:folio_native/src/document_table_view.dart';
import 'package:folio_native/src/proofreading.dart';
import 'package:folio_native/src/proofreading_actions.dart';
import 'package:folio_native/src/workspace_file_commands.dart';
import 'desktop_workflow.dart';

const _sentence = '😀 We recieved a letter.';
const _fixed = '😀 We received a letter.';

class _Draft {
  _Draft(this.tester) : app = DesktopWorkflow(tester);
  final WidgetTester tester;
  final DesktopWorkflow app;
  Finder get scope => find.byType(ProofreadDraft);
  Finder inside(Finder matching) =>
      find.descendant(of: scope, matching: matching);
  q.QuillEditor get editor =>
      tester.widget<q.QuillEditor>(inside(find.byType(q.QuillEditor)));
  q.QuillController get controller => editor.controller;
  ProofreadingController get proof =>
      tester
              .widget<ListenableBuilder>(
                inside(
                  find.byWidgetPredicate(
                    (w) =>
                        w is ListenableBuilder &&
                        w.listenable is ProofreadingController,
                  ),
                ).first,
              )
              .listenable
          as ProofreadingController;
  String get text => controller.document.toPlainText();
  Future<void> open(String filename) async {
    await app.start();
    final file = File(
      'test/fixtures/$filename.docx',
    ).copySync('${app.root.path}/$filename.docx');
    app.picked = file.path;
    await app.command(WorkspaceFileCommand.open);
    expect(app.screen.activeWorkingFile?.path, file.path);
  }

  void exportSample(String name) {
    final directory = Platform.environment['FOLIO_DRAFT_PROOF_OUTPUT'];
    if (directory == null) return;
    final sample = File('$directory/$name.docx')..createSync(exclusive: true);
    sample.writeAsBytesSync(File(app.picked!).readAsBytesSync(), flush: true);
  }

  Future<void> table() async {
    final cell = find.byKey(const ValueKey('table-cell-2-1')).first;
    await tester.ensureVisible(cell);
    await tester.tap(cell);
    await tester.pumpAndSettle();
    expect(find.byType(DocumentTableDialog), findsOneWidget);
  }

  Future<void> header(String kind) async {
    unawaited(app.screen.showHeaders());
    await app.until(() => scope.evaluate().isNotEmpty);
    if (kind == 'footer') {
      await tester.tap(find.byKey(const Key('header-kind-header')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Footer').last);
      await app.until(
        () =>
            find.byKey(const Key('header-kind-footer')).evaluate().isNotEmpty &&
            find.byType(LinearProgressIndicator).evaluate().isEmpty,
      );
    }
    expect(find.byType(DocumentHeadersDialog), findsOneWidget);
  }

  Future<void> setText([String value = _sentence]) async {
    final c = controller;
    c.replaceText(
      0,
      text.length - 1,
      value,
      const TextSelection.collapsed(offset: 0),
    );
    final start = value.indexOf('recieved');
    if (start >= 0) c.formatText(start, 8, q.Attribute.bold);
    c.updateSelection(
      TextSelection.collapsed(offset: start < 0 ? 0 : start + 3),
      q.ChangeSource.local,
    );
    editor.focusNode.requestFocus();
    await tester.pumpAndSettle();
    await app.checkWriting(proof);
  }

  Future<void> mouse() async {
    final raw = tester.state<q.QuillRawEditorState>(
      inside(find.byType(q.QuillRawEditor)),
    );
    final rect = raw.renderEditor.getLocalRectForCaret(
      TextPosition(offset: text.indexOf('recieved') + 3),
    );
    await tester.tapAt(
      raw.renderEditor.localToGlobal(rect.center),
      buttons: kSecondaryMouseButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(find.text('received'), findsOneWidget);
    final line = find.byKey(const Key('proofreading-menu-divider'));
    expect(
      tester.getRect(line).top,
      greaterThan(tester.getRect(find.text('received')).bottom),
    );
    expect(
      tester.getRect(line).bottom,
      lessThanOrEqualTo(tester.getRect(find.text('Select All')).top),
    );
    final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await pointer.down(tester.getCenter(find.text('received')));
    await tester.pump();
    expect(find.text('received'), findsOneWidget);
    await pointer.up();
    expect(text, '$_fixed\n');
    await tester.pumpAndSettle();
    expect(
      controller.document
          .collectStyle(text.indexOf('received'), 8)
          .attributes['bold']
          ?.value,
      isTrue,
    );
  }

  Future<void> keyboard() async {
    await tester.sendKeyEvent(LogicalKeyboardKey.f7);
    await tester.pumpAndSettle();
    expect(find.text('received'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(text, '$_sentence\n');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.f10);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    final index = proof.issues
        .firstWhere((v) => v.text == 'recieved')
        .suggestions
        .indexOf('received');
    expect(index, greaterThanOrEqualTo(0));
    for (var i = 0; i <= index; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(text, '$_fixed\n');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(CoreBridge.initialize);
  testWidgets(
    'Table corrections stay local, respect cell switches, Cancel, Undo and restart',
    (tester) async {
      final d = _Draft(tester);
      await d.open('word-tables');
      final app = d.app, screen = app.screen;
      final before = screen.model.workspace['document'];
      final revision = screen.model.revision;
      await d.table();
      await d.setText();
      final old = d.proof,
          stale = old.issues.firstWhere((v) => v.text == 'recieved');
      expect(old.settings, same(screen.proofreading.settings));
      await d.mouse();
      d.controller.undo();
      expect(d.text, '$_sentence\n');
      d.controller.redo();
      expect(d.text, '$_fixed\n');
      final second = find.descendant(
        of: find.byType(DocumentTableDialog),
        matching: find.byKey(const ValueKey('table-cell-2-0')),
      );
      await tester.ensureVisible(second);
      await tester.pumpAndSettle();
      await tester.tap(second);
      await tester.pumpAndSettle();
      expect(d.proof, isNot(same(old)));
      final untouched = d.text;
      expect(
        () => applyLocalCorrection(old, stale, 'received'),
        throwsStateError,
      );
      expect(d.text, untouched);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(screen.model.revision, revision);
      expect(screen.model.workspace['document'], before);
      await d.table();
      await d.setText();
      await d.keyboard();
      expect(screen.model.revision, revision);
      await tester.tap(find.byKey(const Key('table-apply')));
      await tester.pumpAndSettle();
      await app.drive(screen.flush);
      expect(screen.model.revision, revision + 1);
      expect(nodeText(screen.model.workspace['document']), contains(_fixed));
      await app.drive(() => screen.history(false));
      expect(screen.model.workspace['document'], before);
      await app.drive(() => screen.history(true));
      await app.command(WorkspaceFileCommand.save);
      expect(app.host.current.hasChanges, isFalse);
      d.exportSample('table');
      await app.stop();
      await app.launch();
      await d.table();
      expect(d.text, '$_fixed\n');
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    },
    variant: TargetPlatformVariant({TargetPlatform.macOS}),
  );

  testWidgets(
    'Draft F7 advances, Ignore stays local, dictionary Undo stays visible',
    (tester) async {
      final d = _Draft(tester);
      await d.open('word-tables');
      final app = d.app, screen = app.screen;
      final before = screen.model.revision;
      await d.table();
      await d.setText();
      final proof = d.proof;
      final issue = proof.issues.firstWhere((i) => i.text == 'recieved');
      d.controller.updateSelection(
        const TextSelection.collapsed(offset: 0),
        q.ChangeSource.local,
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.f7);
      await tester.pumpAndSettle();
      expect(d.controller.selection.textInside(d.text), 'recieved');
      await tester.tap(find.text('Ignore once'));
      await tester.pumpAndSettle();
      expect(proof.includes(issue), isFalse);
      expect(d.text, '$_sentence\n');
      expect(proof.words, isNot(contains('recieved')));
      expect(
        () => applyLocalCorrection(proof, issue, 'received'),
        throwsStateError,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await d.table();
      await d.setText();
      final active = d.proof;

      expect(active.includes(issue), isTrue);
      await tester.tap(find.byKey(const Key('draft-next-issue')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add to dictionary'));
      await app.until(
        () => find.byKey(const Key('draft-word-undo')).evaluate().isNotEmpty,
      );
      expect(active.words, contains('recieved'));
      expect(screen.proofreading.words, contains('recieved'));
      await app.checkWriting(active);
      expect(active.includes(issue), isFalse);
      final undo = find.byKey(const Key('draft-word-undo')).hitTestable();
      expect(undo, findsOneWidget);
      await tester.tap(undo);
      await app.until(() => !active.words.contains('recieved'));
      await app.checkWriting(active);
      expect(screen.proofreading.words, isNot(contains('recieved')));
      expect(active.includes(issue), isTrue);
      expect(d.text, '$_sentence\n');
      expect(screen.model.revision, before);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    },
    variant: TargetPlatformVariant({TargetPlatform.macOS}),
  );

  testWidgets(
    'Draft grammar corrects the marked article and respects settings',
    (tester) async {
      final d = _Draft(tester);
      await d.open('headers-sections');
      final app = d.app, screen = app.screen;
      final before = screen.model.revision;
      await d.header('header');
      await d.setText('This is an test.');
      final proof = d.proof;
      final issue = proof.issues.firstWhere((i) => i.category == 'grammar');
      final correct = issue.suggestions.firstWhere(
        (s) =>
            d.text.replaceRange(issue.start, issue.end, s) ==
            'This is a test.\n',
      );
      await tester.tap(find.byKey(const Key('draft-next-issue')));
      await tester.pumpAndSettle();
      expect(find.text('Add to dictionary'), findsNothing);
      await tester.tap(find.text(correct));
      await tester.pumpAndSettle();
      expect(d.text, 'This is a test.\n');
      d.controller.undo();
      await app.checkWriting(proof);
      expect(d.text, 'This is an test.\n');
      await app.drive(() => screen.proofreading.configure(grammar: false));
      await app.checkWriting(proof);
      expect(proof.issues.where((v) => v.category == 'grammar'), isEmpty);
      expect(
        () => applyLocalCorrection(proof, issue, correct),
        throwsStateError,
      );
      await app.drive(() => screen.proofreading.configure(enabled: false));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('draft-next-issue')), findsNothing);
      expect(find.text('Spelling is off'), findsOneWidget);
      expect(screen.model.revision, before);
      await tester.tap(find.byKey(const Key('header-cancel')));
      await tester.pumpAndSettle();
    },
    variant: TargetPlatformVariant({TargetPlatform.macOS}),
  );

  testWidgets(
    'A clean Word table saves the correction without changing neighboring cells',
    (tester) async {
      final d = _Draft(tester);
      await d.open('table-headers');
      final app = d.app, screen = app.screen;
      await d.table();
      expect(d.text, '0\n');
      await d.setText();
      await d.mouse();
      await tester.tap(find.byKey(const Key('table-apply')));
      await tester.pumpAndSettle();
      await app.drive(screen.flush);
      await app.command(WorkspaceFileCommand.save);
      expect(app.host.current.hasChanges, isFalse);
      d.exportSample('clean-table');
      final saved = File(app.picked!).copySync('${app.root.path}/Copy.docx');
      app.picked = saved.path;
      await app.command(WorkspaceFileCommand.open);
      expect(app.screen.activeWorkingFile?.path, saved.path);
      await d.table();
      expect(d.text, '$_fixed\n');
      final next = find.descendant(
        of: find.byType(DocumentTableDialog),
        matching: find.byKey(const ValueKey('table-cell-3-1')),
      );
      await tester.ensureVisible(next);
      await tester.pumpAndSettle();
      await tester.tap(next);
      await tester.pumpAndSettle();
      expect(d.text, '100\n');
      final last = find.descendant(
        of: find.byType(DocumentTableDialog),
        matching: find.byKey(const ValueKey('table-cell-46-1')),
      );
      await tester.ensureVisible(last);
      await tester.pumpAndSettle();
      final top = tester.getTopLeft(last);
      await tester.tap(last);
      await tester.pumpAndSettle();
      expect(d.text, '4400\n');
      await d.setText();
      expect(tester.getTopLeft(last), top);
      expect(last.hitTestable(), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    },
    variant: TargetPlatformVariant({TargetPlatform.macOS}),
  );

  for (final kind in ['header', 'footer']) {
    testWidgets(
      '$kind draft proofreading keeps the body and linked sections intact',
      (tester) async {
        final d = _Draft(tester);
        await d.open('headers-sections');
        final app = d.app, screen = app.screen;
        final body = screen.editor.document.toPlainText();
        final revision = screen.model.revision;
        Future<String> read(String which) async {
          final result = await app.drive(
            () => screen.model.core.call({
              'op': 'documentHeaders',
              'section': 0,
              'kind': which,
              'variant': 'default',
            }),
          );
          return nodeText(result['document']);
        }

        final before = await read(kind);
        final other = kind == 'header' ? 'footer' : 'header';
        final untouched = await read(other);
        await d.header(kind);
        await d.setText();
        await d.mouse();
        d.controller.undo();
        expect(d.text, '$_sentence\n');
        await tester.tap(find.byKey(const Key('header-cancel')));
        await tester.pumpAndSettle();
        expect(screen.model.revision, revision);
        expect(await read(kind), before);

        await d.header(kind);
        await d.setText();
        await d.keyboard();
        await tester.tap(find.byKey(const Key('header-apply')));
        await app.until(() => d.scope.evaluate().isEmpty);
        expect(await read(kind), _fixed);
        expect(screen.editor.document.toPlainText(), body);
        expect(screen.model.revision, revision + 1);
        expect(await read(other), untouched);
        await app.drive(() => screen.history(false));
        expect(await read(kind), before);
        await app.drive(() => screen.history(true));
        expect(await read(kind), _fixed);
        await app.command(WorkspaceFileCommand.save);
        expect(app.host.current.hasChanges, isFalse);
        d.exportSample(kind);
        await app.stop();
        await app.launch();
        await d.header(kind);
        expect(d.text, '$_fixed\n');
        await tester.tap(find.byKey(const Key('header-cancel')));
        await tester.pumpAndSettle();
      },
      variant: TargetPlatformVariant({TargetPlatform.macOS}),
    );
  }
}
