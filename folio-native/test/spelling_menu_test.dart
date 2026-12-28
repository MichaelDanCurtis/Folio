import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as q;
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_native/main.dart';
import 'package:folio_native/src/core.dart';
import 'package:folio_native/src/document_codec.dart';
import 'desktop_workflow.dart';

void main() {
  var bridgeReady = false;
  for (final (tabbed, leaders) in [
    (false, false),
    (true, false),
    (true, true),
  ]) {
    final prefix = tabbed ? '😀\tWe\t' : '😀 We ';
    testWidgets(
      'mouse can correct spelling and undo after ${leaders
          ? 'tabs with leaders'
          : tabbed
          ? 'tabs'
          : 'spaces'}',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 960);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        late Directory dir;
        late WorkspaceModel model;
        await tester.runAsync(() async {
          if (!bridgeReady) {
            await CoreBridge.initialize();
            bridgeReady = true;
          }
          dir = await Directory.systemTemp.createTemp('folio-spelling-menu-');
          final core = CoreBridge();
          await core.call({'op': 'new'});
          await core.call({
            'op': 'document',
            'document': {
              'type': 'doc',
              'content': [
                {
                  'type': 'paragraph',
                  if (leaders)
                    'attrs': {
                      'tabs': {
                        'inherited': [],
                        'direct': [
                          {
                            'position': 2160,
                            'alignment': 'left',
                            'leader': 'dot',
                          },
                          {
                            'position': 4320,
                            'alignment': 'left',
                            'leader': 'dot',
                          },
                        ],
                      },
                    },
                  'content': [
                    {'type': 'text', 'text': prefix},
                    {
                      'type': 'text',
                      'text': 'recieved',
                      'marks': [
                        {'type': 'bold'},
                      ],
                    },
                    {'type': 'text', 'text': ' a letter.'},
                  ],
                },
              ],
            },
          });
          model = WorkspaceModel(core, '${dir.path}/workspace.folio');
          await model.initialize();
        });
        final app = DesktopWorkflow(tester);
        await tester.pumpWidget(
          FolioApp(model: model, agentDirectory: '${dir.path}/agent'),
        );
        await tester.pumpAndSettle();
        final screen = tester.state<WorkspaceScreenState>(
          find.byType(WorkspaceScreen),
        );
        await app.checkWriting(screen.proofreading);
        expect(
          screen.proofreading.issues.any((i) => i.text == 'recieved'),
          isTrue,
        );
        final before = model.workspace['document'];
        final raw = tester.state<q.QuillRawEditorState>(
          find.byType(q.QuillRawEditor),
        );
        final rect = raw.renderEditor.getLocalRectForCaret(
          const TextPosition(offset: 9),
        );
        final point = raw.renderEditor.localToGlobal(rect.center);
        await tester.tapAt(
          point,
          buttons: kSecondaryMouseButton,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
        expect(find.text('received'), findsOneWidget);
        final divider = find.byKey(const Key('proofreading-menu-divider'));
        expect(divider, findsOneWidget);
        expect(
          tester.getRect(divider).top,
          greaterThan(tester.getRect(find.text('received')).bottom),
        );
        expect(screen.editor.selection.isCollapsed, isTrue);
        expect(find.text('Cut'), findsNothing);
        expect(find.text('Copy'), findsNothing);
        expect(
          tester.getRect(divider).bottom,
          lessThanOrEqualTo(tester.getRect(find.text('Select All')).top),
        );
        final menuIssue = screen.proofreading.issues.firstWhere(
          (i) => i.text == 'recieved',
        );
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.down(tester.getCenter(find.text('received')));
        await tester.pump();
        // A real mouse waits between press and release. The editor must not dismiss
        // its menu on pointer-down and discard the pending button activation.
        expect(find.text('received'), findsOneWidget);
        // Hold the engine queue across mouse-up. A following save must
        // observe the correction even if an earlier operation is still busy.
        final release = Completer<void>();
        final held = model.core.transaction((_) => release.future);
        await mouse.up();
        final save = screen.flush();
        try {
          expect(
            screen.editor.document.toPlainText(),
            '${prefix}received a letter.\n',
          );
          expect(screen.editor.selection.extentOffset, prefix.length + 8);
          expect(model.workspace['document'], before);
        } finally {
          release.complete();
        }
        await app.drive(() => held);
        await app.drive(() => save);
        await tester.pumpAndSettle();
        expect(
          nodeText(model.workspace['document']),
          '${prefix}received a letter.',
        );
        expect(
          screen.editor.document.toDelta().toJson().any(
            (op) =>
                op['insert'] == 'received' && op['attributes']?['bold'] == true,
          ),
          isTrue,
        );
        final saved =
            jsonDecode(File(model.recoveryPath).readAsStringSync()) as Map;
        expect(nodeText(saved['document']), '${prefix}received a letter.');
        expect(find.text('received'), findsNothing);
        await app.drive(() => screen.history(false));
        expect(model.workspace['document'], before);
        await app.checkWriting(screen.proofreading);
        // Rechecking creates new diagnostic objects. An unchanged correction from
        // an already-open menu remains valid; validation compares content, not identity.
        expect(screen.proofreading.issues.contains(menuIssue), isFalse);
        final fixed = screen.fixWriting(menuIssue, 'received');
        expect(
          screen.editor.document.toPlainText(),
          '${prefix}received a letter.\n',
        );
        if (tabbed) {
          final end = screen.editor.selection.extentOffset;
          screen.editor.replaceText(
            end,
            0,
            ' safely',
            TextSelection.collapsed(offset: end + 7),
          );
          await app.drive(screen.flush);
          expect(
            nodeText(model.workspace['document']),
            '${prefix}received safely a letter.',
          );
          await app.drive(() => screen.history(false));
          expect(
            nodeText(model.workspace['document']),
            '${prefix}received a letter.',
          );
        }
        // On the first variant, Undo starts in the very same turn.
        final undo = screen.history(false);
        await app.drive(() => fixed);
        await app.drive(() => undo);
        expect(model.workspace['document'], before);
        await tester.pumpAndSettle();
        final ordinaryPoint = raw.renderEditor.localToGlobal(
          raw.renderEditor
              .getLocalRectForCaret(const TextPosition(offset: 20))
              .center,
        );
        await tester.tapAt(
          ordinaryPoint,
          buttons: kSecondaryMouseButton,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('proofreading-menu-divider')),
          findsNothing,
        );
        expect(find.text('Select All'), findsOneWidget);
        await mouse.down(tester.getCenter(find.text('Select All')));
        await tester.pump();
        expect(find.text('Select All'), findsOneWidget);
        await mouse.up();
        await tester.pumpAndSettle();
        expect(screen.editor.selection.start, 0);
        expect(screen.editor.selection.end, screen.editor.document.length - 1);
        expect(tester.takeException(), isNull);
        await app.drive(screen.flush);
        await tester.pumpWidget(const SizedBox());
        model.dispose();
        await tester.runAsync(() => dir.delete(recursive: true));
      },
      variant: TargetPlatformVariant({TargetPlatform.macOS}),
    );
  }
}
