// Inline pictures in documents (W08.01–W08.02): the editor embed that shows
// a picture from the document's package, and inserting one from a file.
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as q;
import 'core.dart';

/// Pictures larger than this are refused, as the engine does.
const maxPictureBytes = 10 * 1024 * 1024;

/// Chooses a picture file; replaced in tests.
Future<({String name, Uint8List bytes})?> Function() choosePictureFile =
    () async {
      final file = await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(
            label: 'Pictures',
            extensions: ['png', 'jpg', 'jpeg', 'gif'],
            uniformTypeIdentifiers: [
              'public.png',
              'public.jpeg',
              'com.compuserve.gif',
            ],
          ),
        ],
      );
      if (file == null) return null;
      final size = await file.length();
      if (size > maxPictureBytes) {
        throw const FormatException('Pictures are limited to 10 MB.');
      }
      return (name: file.name, bytes: await file.readAsBytes());
    };

/// A new picture's node, filled in by the engine when it is stored.
Map<String, dynamic> pendingPicture({String alt = ''}) => {
  'type': 'image',
  'attrs': {'src': 'pending', 'alt': alt},
};

/// A saved workspace can have the same package ID in several tabs.
/// Share in-flight reads only within a single model and document session.
final _caches = Expando<_PictureCache>();
typedef _PictureScope = (int, Object?, Object?);

_PictureScope _scope(WorkspaceModel model) => (
  model.documentSession,
  model.workspace['id'],
  model.workspace['officeDocument']?['packageId'],
);

class _PictureCache {
  final _PictureScope scope;
  final _loaded = <String, Uint8List>{};
  final _pending = <String, Future<Uint8List>>{};
  int _size = 0;
  _PictureCache(this.scope);

  Future<Uint8List> read(WorkspaceModel model, String src) {
    final bytes = _loaded.remove(src);
    if (bytes != null) {
      _loaded[src] = bytes;
      return Future.value(bytes);
    }
    return _pending.putIfAbsent(src, () async {
      try {
        final data = await model.core.call({
          'op': 'documentImage',
          'src': src,
          'workspaceId': scope.$2,
          'packageId': scope.$3,
        });
        if (_scope(model) != scope) {
          throw const FormatException('The picture changed.');
        }
        final bytes = base64Decode(data['base64'] as String);
        _loaded[src] = bytes;
        _size += bytes.length;
        while (_size > 24 * 1024 * 1024 || _loaded.length > 96) {
          _size -= _loaded.remove(_loaded.keys.first)!.length;
        }
        return bytes;
      } finally {
        _pending.remove(src);
      }
    });
  }
}

Future<Uint8List> pictureBytes(WorkspaceModel model, String src) {
  final scope = _scope(model);
  if (_caches[model]?.scope != scope) _caches[model] = _PictureCache(scope);
  return _caches[model]!.read(model, src);
}

/// Shows an inline picture at its size, scaled down to the line's width.
class DocumentPictureBuilder extends q.EmbedBuilder {
  final WorkspaceModel? model;
  const DocumentPictureBuilder({this.model});
  @override
  String get key => 'folioImage';
  @override
  bool get expanded => false;

  @override
  Widget build(BuildContext context, q.EmbedContext embedContext) {
    final node = jsonDecode(embedContext.node.value.data) as Map;
    return DocumentPicture(node: node, model: model);
  }
}

class DocumentPicture extends StatefulWidget {
  final Map node;
  final WorkspaceModel? model;
  const DocumentPicture({required this.node, this.model, super.key});

  @override
  State<DocumentPicture> createState() => _DocumentPictureState();
}

class _DocumentPictureState extends State<DocumentPicture> {
  (WorkspaceModel?, _PictureScope?, String?)? _key;
  Future<Uint8List>? _bytes;

  @override
  Widget build(BuildContext context) {
    final model = widget.model;
    final attrs = widget.node['attrs'] as Map? ?? {};
    final width = (attrs['width'] as num?)?.toDouble() ?? 96;
    final height = (attrs['height'] as num?)?.toDouble() ?? 96;
    final alt = (attrs['alt'] as String?) ?? '';
    final src = attrs['src'] as String?;
    final key = (model, model == null ? null : _scope(model), src);
    if (key != _key) {
      _key = key;
      _bytes = model == null || src == null ? null : pictureBytes(model, src);
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale =
            constraints.maxWidth.isFinite && width > constraints.maxWidth
            ? constraints.maxWidth / width
            : 1.0;
        final size = Size(width * scale, height * scale);
        Widget placeholder([IconData icon = Icons.image_outlined]) {
          final failed = icon == Icons.broken_image_outlined;
          final message = alt.isEmpty
              ? 'Picture unavailable. Original kept in Word file.'
              : '$alt · Picture unavailable. Original kept in Word file.';
          final body = Container(
            color: const Color(0xfff1f3f5),
            alignment: Alignment.center,
            child: ClipRect(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 18, color: const Color(0xff647385)),
                    if (failed && size.width > 135 && size.height > 49)
                      const Padding(
                        padding: EdgeInsets.only(top: 4),
                        child: Text(
                          'Picture unavailable',
                          style: TextStyle(
                            fontSize: 12,
                            color: Color(0xff46566c),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
          return failed ? Tooltip(message: message, child: body) : body;
        }

        final image = _bytes == null
            ? placeholder()
            : FutureBuilder<Uint8List>(
                key: ValueKey(key),
                future: _bytes,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return placeholder(Icons.broken_image_outlined);
                  }
                  if (!snapshot.hasData) return placeholder();
                  return Image.memory(
                    snapshot.data!,
                    fit: BoxFit.fill,
                    cacheWidth:
                        (size.width * MediaQuery.devicePixelRatioOf(context))
                            .ceil()
                            .clamp(1, 4096),
                    cacheHeight:
                        (size.height * MediaQuery.devicePixelRatioOf(context))
                            .ceil()
                            .clamp(1, 4096),
                    errorBuilder: (_, _, _) =>
                        placeholder(Icons.broken_image_outlined),
                  );
                },
              );
        return Semantics(
          key: ValueKey('document-picture-$src'),
          image: true,
          label: alt.isEmpty ? 'Picture' : alt,
          child: SizedBox.fromSize(
            size: size,
            child: ExcludeSemantics(child: image),
          ),
        );
      },
    );
  }
}

/// A preview and a PDF may coexist for different tabs, even when their
/// pictures have identical part names. Each caller owns its own frames.
class PreviewPictures {
  final _images = <String, ui.Image>{};
  ui.Image? operator [](String name) => _images[name];
  void dispose() {
    for (final frame in _images.values) {
      frame.dispose();
    }
    _images.clear();
  }
}

void checkPictureSnapshot(WorkspaceModel model, Map snapshot) {
  if ((snapshot.containsKey('workspaceId') &&
          snapshot['workspaceId'] != model.workspace['id']) ||
      (snapshot.containsKey('packageId') &&
          snapshot['packageId'] !=
              model.workspace['officeDocument']?['packageId']) ||
      (snapshot.containsKey('baseRevision') &&
          snapshot['baseRevision'] != model.revision)) {
    throw const FormatException(
      'The document changed. Open the preview again.',
    );
  }
}

Future<ui.Image> _decodeFrame(Uint8List bytes, int remaining) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  try {
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    try {
      final w = descriptor.width, h = descriptor.height;
      // Cap each frame at 8 megapixels or its share of the preview budget.
      final limit = math.min(remaining, 8 * 1024 * 1024);
      final ratio = math.min(1.0, math.sqrt(limit / (w * h)));
      final codec = await descriptor.instantiateCodec(
        targetWidth: math.max(1, (w * ratio).floor()),
        targetHeight: math.max(1, (h * ratio).floor()),
      );
      try {
        return (await codec.getNextFrame()).image;
      } finally {
        codec.dispose();
      }
    } finally {
      descriptor.dispose();
    }
  } finally {
    buffer.dispose();
  }
}

Future<PreviewPictures> preloadPictures(
  WorkspaceModel model,
  Map snapshot,
) async {
  final sources = <String>{};
  void walk(Object? n) {
    if (n is Map) {
      if (n['type'] == 'image' && n['attrs']?['src'] is String) {
        sources.add(n['attrs']['src'] as String);
      }
      n.values.forEach(walk);
    } else if (n is List) {
      n.forEach(walk);
    }
  }

  checkPictureSnapshot(model, snapshot);
  final scope = _scope(model);
  walk(snapshot);
  final pictures = PreviewPictures();
  var remaining = 32 * 1024 * 1024;
  var pending = sources.length;
  try {
    for (final src in sources) {
      try {
        final bytes = await pictureBytes(model, src);
        final frame = await _decodeFrame(bytes, remaining ~/ pending);
        pictures._images[src] = frame;
        remaining -= frame.width * frame.height;
      } on StateError {
        // The engine preserved the source but could not decode the media.
      } on Exception {
        // Page layout shows a placeholder. A visible missing picture blocks PDF.
      }
      pending--;
      checkPictureSnapshot(model, snapshot);
      if (scope != _scope(model)) {
        throw const FormatException('The document changed.');
      }
    }
    return pictures;
  } catch (_) {
    pictures.dispose();
    rethrow;
  }
}
