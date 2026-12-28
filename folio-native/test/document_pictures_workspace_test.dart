import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'dart:typed_data';
import 'package:flutter_quill/flutter_quill.dart' as q;
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_native/main.dart';
import 'package:folio_native/src/core.dart';
import 'package:folio_native/src/document_codec.dart';
import 'package:folio_native/src/document_pictures.dart';
import 'package:folio_native/src/document_pdf.dart';
import 'package:folio_native/src/document_page_preview.dart';

class _SuspendedPictureCore extends CoreBridge {
  final started = Completer<void>();
  final release = Completer<void>();
  bool delay = false;
  @override
  Future<T> transaction<T>(Future<T> Function(CoreCall dispatch) action) =>
      super.transaction(
        (dispatch) => action((request) async {
          if (delay && request['op'] == 'documentImageAdd') {
            started.complete();
            await release.future;
            delay = false;
          }
          return dispatch(request);
        }),
      );
}

void main() {
  testWidgets(
    'Insert Picture stores the file, shows it, undoes in one step and exports',
    (t) async {
      t.view.physicalSize = const Size(1440, 1100);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      late WorkspaceModel model;
      late Directory folder;
      await t.runAsync(() async {
        await CoreBridge.initialize();
        folder = await Directory.systemTemp.createTemp('folio-pictures-ui-');
        final core = _SuspendedPictureCore();
        await core.call({'op': 'new', 'blank': true});
        await core.call({
          'op': 'document',
          'document': {
            'type': 'doc',
            'content': [
              {
                'type': 'heading',
                'attrs': {'level': 1},
                'content': [
                  {'type': 'text', 'text': 'Intro'},
                ],
              },
              {
                'type': 'paragraph',
                'content': [
                  {'type': 'text', 'text': 'Back to top'},
                ],
              },
            ],
          },
        });
        await core.call({
          'op': 'exportOffice',
          'format': 'docx',
          'path': '${folder.path}/source.docx',
        });
        await core.call({
          'op': 'importOffice',
          'path': '${folder.path}/source.docx',
        });
        model = WorkspaceModel(core, '${folder.path}/workspace.folio');
        await model.initialize();
        await model.flush();
      });
      Future<void> until(bool Function() ready) async {
        for (var i = 0; i < 500 && !ready(); i++) {
          await t.pump(const Duration(milliseconds: 20));
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 6)),
          );
        }
        expect(ready(), true);
      }

      await t.pumpWidget(
        FolioApp(model: model, agentDirectory: '${folder.path}/agent'),
      );
      await t.pumpAndSettle();
      final screen = t.state<WorkspaceScreenState>(
        find.byType(WorkspaceScreen),
      );
      addTearDown(() async {
        await t.pumpWidget(const SizedBox());
        model.dispose();
      });
      final png = (await t.runAsync(() async {
        final recorder = ui.PictureRecorder();
        Canvas(recorder).drawColor(Colors.blue, BlendMode.src);
        final drawing = recorder.endRecording();
        final image = await drawing.toImage(2000, 1000);
        try {
          return (await image.toByteData(
            format: ui.ImageByteFormat.png,
          ))!.buffer.asUint8List();
        } finally {
          image.dispose();
          drawing.dispose();
        }
      }))!;
      final previous = choosePictureFile;
      choosePictureFile = () async => (name: 'wide.png', bytes: png);
      addTearDown(() => choosePictureFile = previous);
      Future<void> drive(Future<void> Function() action) async {
        var done = false;
        Object? error;
        unawaited(
          Future.sync(action).then(
            (_) => done = true,
            onError: (Object e) {
              error = e;
              done = true;
            },
          ),
        );
        await until(
          () => done && find.byType(LinearProgressIndicator).evaluate().isEmpty,
        );
        if (error != null) throw error!;
        await t.pumpAndSettle();
      }

      List<Map> pictures() {
        final out = <Map>[];
        void walk(Map n) {
          if (n['type'] == 'image') out.add(n['attrs'] as Map);
          for (final c in n['content'] as List? ?? []) {
            walk(c as Map);
          }
        }

        walk(model.workspace['document'] as Map);
        return out;
      }

      screen.editor.updateSelection(
        const TextSelection.collapsed(offset: 4),
        q.ChangeSource.local,
      );
      await t.pump();
      final revision = model.revision;
      final view = screen.documentKey.currentState!;
      final dialog = Completer<({String name, Uint8List bytes})?>();
      var calls = 0;
      choosePictureFile = () {
        calls++;
        return dialog.future;
      };
      final first = view.insertPicture();
      await until(() => calls == 1);
      await view.insertPicture();
      expect(calls, 1);
      screen.editor.updateSelection(
        const TextSelection.collapsed(offset: 2),
        q.ChangeSource.local,
      );
      dialog.complete((name: 'wrong-place.png', bytes: png));
      await drive(() => first);
      expect(pictures(), isEmpty);
      expect(model.revision, revision);
      expect(screen.editor.selection.baseOffset, 2);
      choosePictureFile = () async => null;
      await drive(view.insertPicture);
      expect(pictures(), isEmpty);
      expect(model.revision, revision);
      screen.editor.updateSelection(
        const TextSelection.collapsed(offset: 4),
        q.ChangeSource.local,
      );
      choosePictureFile = () async => (name: 'wide.png', bytes: png);
      await t.tap(find.byKey(const Key('insert-picture')));
      await until(() => pictures().isNotEmpty);
      await drive(screen.flush);
      final picture = pictures().single;
      // Scaled to the 6.5-inch text width: 624 × 312.
      expect(picture['width'], 624);
      expect(picture['height'], 312);
      expect(model.revision, revision + 1);
      final shown = find.byKey(ValueKey('document-picture-${picture['src']}'));
      expect(shown, findsOneWidget);
      expect(t.widget<Semantics>(shown).properties.label, 'Picture');
      final rendered = find.descendant(
        of: shown,
        matching: find.byType(RawImage),
      );
      await until(
        () =>
            rendered.evaluate().isNotEmpty &&
            t.widget<RawImage>(rendered).image != null,
      );
      expect(t.getSize(rendered), const Size(624, 312));
      expect(screen.editor.selection.baseOffset, 5);
      final preview = screen.showPagePreview();
      await until(
        () =>
            find.byType(DocumentPagePreview).evaluate().isNotEmpty &&
            find.byType(CircularProgressIndicator).evaluate().isEmpty,
      );
      expect(find.textContaining('cannot be displayed'), findsNothing);
      Navigator.of(t.element(find.byType(DocumentPagePreview))).pop();
      await drive(() => preview);
      await t.runAsync(() async {
        final path = '${folder.path}/picture.pdf';
        await exportDocumentPdf(model, path);
        final pdf = await File(path).readAsBytes();
        expect(String.fromCharCodes(pdf), contains('/Subtype /Image'));
      });
      expect(nodeText(model.workspace['document']['content'][0]), 'Intro');

      await drive(() => screen.history(false));
      expect(pictures(), isEmpty);
      await drive(() => screen.history(true));
      expect(pictures().single['src'], picture['src']);

      await t.runAsync(() async {
        await model.core.call({
          'op': 'exportOffice',
          'format': 'docx',
          'path': '${folder.path}/pictured.docx',
        });
      });
      await drive(screen.flush);
      await t.runAsync(() async {
        final reopened = CoreBridge(session: 'independent-picture-check');
        final imported = await reopened.call({
          'op': 'importOffice',
          'path': '${folder.path}/pictured.docx',
        });
        final para = imported['workspace']['document']['content'][0] as Map;
        final image = (para['content'] as List).firstWhere(
          (n) => n['type'] == 'image',
        );
        expect(image['attrs']['src'], picture['src']);
        expect(image['attrs']['width'], 624);
        await reopened.close();
      });
      // Simulate a large decode that completes after the user continues
      // typing. The engine queue must merge and undo both changes in order.
      final gate = model.core as _SuspendedPictureCore;
      gate.delay = true;
      screen.editor.updateSelection(
        const TextSelection.collapsed(offset: 0),
        q.ChangeSource.local,
      );
      final inserting = view.pastePicture(png);
      await until(() => gate.started.isCompleted);
      final caret = screen.editor.document.length - 1;
      screen.editor.replaceText(
        caret,
        0,
        ' now',
        TextSelection.collapsed(offset: caret + 4),
      );
      gate.release.complete();
      var ok = false;
      await drive(() async {
        ok = await inserting;
        await screen.flush();
      });
      expect(ok, isTrue);
      expect(pictures(), hasLength(2));
      expect(
        screen.editor.document.toPlainText(),
        endsWith('Back to top now\n'),
      );
      expect(
        screen.editor.selection.baseOffset,
        screen.editor.document.length - 1,
      );
      await drive(() => screen.history(false));
      expect(pictures(), hasLength(2));
      expect(screen.editor.document.toPlainText(), endsWith('Back to top\n'));
      await drive(() => screen.history(false));
      expect(pictures(), hasLength(1));
      await drive(screen.flush);
      await t.pump(const Duration(seconds: 5));
    },
  );
}
