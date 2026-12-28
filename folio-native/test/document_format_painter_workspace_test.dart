// ignore_for_file: experimental_member_use
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as q;
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_native/src/core.dart';
import 'package:folio_native/src/workspace_file_commands.dart';

import 'desktop_workflow.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(CoreBridge.initialize);
  testWidgets('A released paint precedes immediate Undo and Save As', (
    t,
  ) async {
    final app = DesktopWorkflow(t);
    await app.start();
    final screen = app.screen;
    final model = screen.model;
    await app.drive(
      () => model.mutate({
        'op': 'document',
        'document': {
          'type': 'doc',
          'content': [
            {
              'type': 'paragraph',
              'content': [
                {
                  'type': 'text',
                  'text': 'Loud',
                  'marks': [
                    {'type': 'bold'},
                  ],
                },
                {'type': 'text', 'text': ' then plain words here.'},
              ],
            },
          ],
        },
      }, refreshDocument: true),
    );
    await app.drive(screen.flush);
    final initial = jsonDecode(jsonEncode(model.workspace['document']));
    final original = screen.editor.document.toPlainText();
    expect(original, 'Loud then plain words here.\n');

    Future<void> paint() async {
      final view = screen.documentKey.currentState!;
      view.requestEditorFocus();
      screen.editor.updateSelection(
        const TextSelection.collapsed(offset: 2),
        q.ChangeSource.local,
      );
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('document-format-painter')));
      await t.pump(kDoubleTapTimeout);
      await t.pumpAndSettle();
      expect(view.painter, isNotNull);
      final raw = t.state<q.QuillRawEditorState>(find.byType(q.QuillRawEditor));
      final box = t.renderObject<RenderBox>(find.byType(q.QuillRawEditor));
      final point = raw.renderEditor
          .getLocalRectForCaret(const TextPosition(offset: 12))
          .center;
      await t.tapAt(box.localToGlobal(point), kind: PointerDeviceKind.mouse);
      // No pump or flush between mouse-up and the platform command.
    }

    void checkPainted() {
      expect(screen.editor.document.toPlainText(), original);
      expect(
        screen.editor.document.collectStyle(10, 5).attributes['bold']?.value,
        true,
      );
      expect(
        screen.editor.document.collectStyle(16, 5).attributes['bold'],
        isNull,
      );
    }

    await paint();
    await app.drive(() => screen.history(false));
    expect(jsonDecode(jsonEncode(model.workspace['document'])), initial);
    await app.drive(() => screen.history(true));
    checkPainted();
    await app.drive(() => screen.history(false));

    app.picked = '${app.root.path}/Painted.docx';
    await paint();
    await app.command(WorkspaceFileCommand.saveAs);
    checkPainted();
    expect(File(app.picked!).existsSync(), isTrue);
    final readback = CoreBridge();
    try {
      final imported = await app.drive(
        () => readback.call({'op': 'importOffice', 'path': app.picked}),
      );
      final runs =
          imported['workspace']['document']['content'][0]['content'] as List;
      expect(runs.map((r) => r['text']).join(), original.trimRight());
      expect(
        [
          for (final run in runs)
            if ((run['marks'] as List? ?? []).any((m) => m['type'] == 'bold'))
              run['text'],
        ],
        ['Loud', 'plain'],
      );
    } finally {
      await app.drive(readback.close);
    }
  });
}
