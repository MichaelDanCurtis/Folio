import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as q;
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_native/src/core.dart';
import 'package:folio_native/src/document_headers.dart';
import 'package:folio_native/src/document_codec.dart';
import 'package:folio_native/src/document_page_layout.dart';
import 'package:folio_native/src/document_pdf.dart';
import 'package:folio_native/src/document_pictures.dart';
import 'package:folio_native/src/document_table_view.dart';
import 'document_page_layout_test.dart' as f;
import 'document_headers_test.dart' as h;

const src = 'word/media/image1.png';
const image = {
  'type': 'image',
  'attrs': {'src': src, 'width': 48, 'height': 24, 'alt': 'Ferry schedule'},
};
const paragraph = {
  'type': 'paragraph',
  'content': [image],
};
const table = {
  'type': 'table',
  'attrs': {
    'columnWidths': [2600],
  },
  'content': [
    {
      'type': 'tableRow',
      'content': [
        {
          'type': 'tableCell',
          'attrs': {'rowspan': 1, 'colspan': 1},
          'content': [paragraph],
        },
      ],
    },
  ],
};

Future<Uint8List> sample(Color color) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawColor(color, BlendMode.src);
  final picture = recorder.endRecording();
  final frame = await picture.toImage(4, 2);
  try {
    return (await frame.toByteData(
      format: ui.ImageByteFormat.png,
    ))!.buffer.asUint8List();
  } finally {
    picture.dispose();
    frame.dispose();
  }
}

class PictureBridge extends CoreBridge {
  Uint8List? bytes;
  int reads = 0;
  PictureBridge(this.bytes);
  @override
  Future<Map<String, dynamic>> call(Map<String, dynamic> request) async {
    expect(request['op'], 'documentImage');
    expect(request['workspaceId'], 'shared');
    expect(request['packageId'], 'original');
    expect(request['src'], src);
    reads++;
    if (bytes == null) throw StateError('Unknown format');
    return {'base64': base64Encode(bytes!)};
  }
}

WorkspaceModel tab(PictureBridge bridge) {
  final model = WorkspaceModel(bridge, '');
  model.snapshot = {
    'workspace': {
      'id': 'shared',
      'revision': 5,
      'officeDocument': {'packageId': 'original'},
    },
  };
  addTearDown(model.dispose);
  return model;
}

Map snapshot() => {
  ...f.snapshot(
    [paragraph, table],
    [f.section(0, 1, page: f.geometry(height: 13000, width: 9000))],
  ),
  'workspaceId': 'shared',
  'packageId': 'original',
  'baseRevision': 5,
};

Future<void> waitForFrames(
  WidgetTester t,
  int expected, {
  int unsupported = 0,
}) async {
  final frames = find.descendant(
    of: find.byType(DocumentPicture),
    matching: find.byType(RawImage),
  );
  for (var i = 0; i < 200; i++) {
    await t.pump(const Duration(milliseconds: 15));
    if (find.byIcon(Icons.broken_image_outlined).evaluate().length ==
            unsupported &&
        frames.evaluate().length == expected &&
        t.widgetList<RawImage>(frames).every((w) => w.image != null)) {
      return;
    }
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
  }
  fail(
    'Expected $expected painted pictures, got ${frames.evaluate().length} frames',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'independent tabs and previews keep frames, alpha and source ownership',
    () async {
      final first = PictureBridge(await sample(const Color(0x80ff0000)));
      final second = PictureBridge(await sample(const Color(0xff0000ff)));
      final left = tab(first), right = tab(second);
      final view = snapshot();
      final a = await preloadPictures(left, view);
      final b = await preloadPictures(right, view);
      addTearDown(a.dispose);
      addTearDown(b.dispose);
      expect(a[src], isNotNull);
      expect(b[src], isNotNull);
      expect(first.reads, 1);
      expect(second.reads, 1);
      await pictureBytes(right, src);
      expect(second.reads, 1);
      final layout = DocumentPageLayout.build(view, images: a);
      addTearDown(layout.dispose);
      final req = await documentPdfRequest(view, layout, title: 'Left');
      final pixel = base64Decode(req['images'][src]['rgba']);
      expect(pixel.take(4), [255, 0, 0, 128]);
      final ops = (req['pages'] as List).expand((p) => p['ops'] as List);
      expect(ops.where((op) => op['op'] == 'image').length, 2);
      expect(
        ops.any((op) => op['tag'] == 'Figure' && op['alt'] == 'Ferry schedule'),
        true,
      );
      a.dispose();
      expect(a[src], isNull);
      final other = (await b[src]!.toByteData())!;
      expect(other.getUint8(0), 0);
      expect(other.getUint8(2), 255);
      second.bytes = first.bytes;
      right.documentSession++;
      expect(await pictureBytes(right, src), first.bytes);
      expect(second.reads, 2);
      await expectLater(
        preloadPictures(right, {...view, 'baseRevision': 4}),
        throwsFormatException,
      );
      await expectLater(
        preloadPictures(right, {...view, 'packageId': 'other'}),
        throwsFormatException,
      );
    },
  );

  test(
    'a visible undecodable picture is reported and blocks PDF output',
    () async {
      final model = tab(PictureBridge(null));
      final view = snapshot();
      final images = await preloadPictures(model, view);
      addTearDown(images.dispose);
      final layout = DocumentPageLayout.build(view, images: images);
      addTearDown(layout.dispose);
      expect(
        layout.notices.any((n) => n.contains('cannot be displayed')),
        true,
      );
      await expectLater(
        documentPdfRequest(view, layout, title: 'Missing'),
        throwsFormatException,
      );
    },
  );

  testWidgets(
    'a table and a header draft show decoded image frames and descriptions',
    (t) async {
      t.view.physicalSize = const Size(1200, 1000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final model = tab(
        PictureBridge(await t.runAsync(() => sample(Colors.green))),
      );
      Future<void> render(Widget body) async {
        await t.pumpWidget(
          MaterialApp(
            localizationsDelegates: const [
              q.FlutterQuillLocalizations.delegate,
            ],
            home: Scaffold(body: body),
          ),
        );
        await waitForFrames(t, 1);
        final found = find.byKey(const ValueKey('document-picture-$src'));
        expect(t.getSize(found), const Size(48, 24));
        expect(t.widget<Semantics>(found).properties.label, 'Ferry schedule');
      }

      await render(DocumentTableView(node: table, pictureModel: model));
      await render(
        DocumentHeadersDialog(
          initialSection: 1,
          model: model,
          read: (r) async => {
            ...h.data(r),
            'document': {
              'type': 'doc',
              'content': [paragraph],
            },
          },
          apply: (_) async => fail('No changes requested'),
        ),
      );
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  test('a preserved rendition keeps its source text and word count', () {
    final block = {
      'type': 'officeBlock',
      'attrs': {
        'previewPictures': [
          {...image, 'offset': 3},
        ],
      },
      'content': [
        {
          'type': 'paragraph',
          'content': [
            {'type': 'text', 'text': '📈 Costs'},
          ],
        },
      ],
    };
    expect(preservedInlines(block).map((n) => n['text'] ?? n['type']), [
      '📈 ',
      'image',
      'Costs',
    ]);
    expect(nodeText(block), '📈 Costs');
    expect(
      documentWordCount({
        'type': 'doc',
        'content': [block],
      }),
      2,
    );
  });
  final folder = Platform.environment['FOLIO_PICTURE_SAMPLES'];
  testWidgets(
    'Office raster pictures paint in body, table cells and header stories',
    (t) async {
      await t.runAsync(CoreBridge.initialize);
      t.view.physicalSize = const Size(1600, 1800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final bridge = CoreBridge();
      final model = WorkspaceModel(bridge, '');
      addTearDown(model.dispose);
      for (final name in [
        'bug59058.docx',
        'bug57031.docx',
        'drawing.docx',
        'chartex.docx',
        'Bug51170.docx',
        'form_footnotes.docx',
        'issue_51265_1.docx',
        'headerPic.docx',
        '60329.docx',
        'issue_51265_2.docx',
        'issue_51265_3.docx',
        'VariousPictures.docx',
      ]) {
        final view = (await t.runAsync(() async {
          model.snapshot = await bridge.call({
            'op': 'importOffice',
            'path': '$folder/$name',
          });
          return bridge.call({'op': 'documentPagePreview'});
        }))!;
        final frames = (await t.runAsync(() => preloadPictures(model, view)))!;
        final layout = DocumentPageLayout.build(view, images: frames);
        try {
          var pictures = 0;
          final mixed = name == 'VariousPictures.docx';
          if (mixed) {
            expect(
              layout.notices.any((n) => n.contains('cannot be displayed')),
              isTrue,
            );
            final blocked = await t.runAsync(() async {
              try {
                await documentPdfRequest(view, layout, title: name);
                return false;
              } on FormatException catch (e) {
                return e.message.contains('missing a picture');
              }
            });
            expect(blocked, isTrue);
          } else {
            final req = (await t.runAsync(
              () => documentPdfRequest(view, layout, title: name),
            ))!;
            pictures = (req['pages'] as List)
                .expand((p) => p['ops'] as List)
                .where((op) => op['op'] == 'image')
                .length;
          }
          if (name == 'bug59058.docx') {
            expect(
              pictures,
              18,
              reason:
                  'All seven spacer GIFs and eleven photographs should be placed',
            );
          }
          if (name == 'drawing.docx') expect(pictures, 14);
          if (name == 'chartex.docx') expect(pictures, 2);
          final body = view['document'] as Map;
          final stories = <Map>[
            body,
            for (final section in view['sections'] as List)
              for (final area in ['header', 'footer'])
                for (final story in (section[area] as Map).values) story as Map,
          ];
          var displayed = 0;
          for (final story in stories) {
            final expected = RegExp(
              r'"type":"image"',
            ).allMatches(jsonEncode(story)).length;
            if (expected == 0) continue;
            await t.pumpWidget(
              MaterialApp(
                home: Scaffold(
                  body: SingleChildScrollView(
                    child: DocumentBlockContent(story, pictureModel: model),
                  ),
                ),
              ),
            );
            final decoded = mixed ? expected - 3 : expected;
            await waitForFrames(t, decoded, unsupported: mixed ? 3 : 0);
            if (mixed) {
              expect(
                find.byIcon(Icons.broken_image_outlined),
                findsNWidgets(3),
              );
              expect(decoded, 2);
            }
            expect(t.takeException(), isNull);
            displayed += decoded;
          }
          const expectedFrames = {
            'bug59058.docx': 18,
            'bug57031.docx': 2,
            'drawing.docx': 14,
            'chartex.docx': 2,
            'Bug51170.docx': 1,
            'form_footnotes.docx': 1,
            'issue_51265_1.docx': 1,
            'headerPic.docx': 1,
            '60329.docx': 1,
            'issue_51265_2.docx': 2,
            'issue_51265_3.docx': 11,
            'VariousPictures.docx': 2,
          };
          expect(displayed, expectedFrames[name], reason: name);
          debugPrint(
            '$name • $displayed decoded editor frames, $pictures page picture operations',
          );
        } finally {
          layout.dispose();
          frames.dispose();
        }
      }
      await t.pumpWidget(const SizedBox.shrink());
    },
    skip: folder == null,
  );
}
