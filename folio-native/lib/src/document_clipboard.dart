import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:dart_quill_delta/dart_quill_delta.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart' as q;

import 'document_clipboard_format.dart';

/// One channel, one pasteboard item, no serialized document data. The native
/// change count also distinguishes a fresh copy of exactly the same words.
class DocumentClipboard {
  static const channel = MethodChannel('folio/clipboard');

  Future<int> write(Map<String, dynamic> public, String token) async {
    final generation = await channel.invokeMethod<int>('writeDocument', {
      ...public,
      'token': token,
    });
    if (generation == null) {
      throw const FormatException('The clipboard did not confirm the copy.');
    }
    return generation;
  }

  Future<Map<String, dynamic>?> read({required bool plain}) => channel
      .invokeMapMethod<String, dynamic>('readDocument', {'plain': plain});
}

class _Selection {
  final q.Document document;
  final TextSelection range;
  final int session;
  final int changes;
  _Selection(FolioDocumentController c)
    : document = c.document,
      range = c.selection,
      session = c.session(),
      changes = c._changes;
  bool current(FolioDocumentController c) =>
      !c._disposed &&
      c.active() &&
      !c.readOnly &&
      c.session() == session &&
      identical(c.document, document) &&
      c._changes == changes &&
      range == c.selection;
}

class _Copied {
  final String token;
  final int generation;
  final int session;
  final Delta selection;
  final String text;
  final Map<String, dynamic>? finalParagraph;
  final String? sourcePackage;
  final bool containsPictures;
  final String alt;
  _Copied(
    this.token,
    this.generation,
    this.session,
    this.selection,
    this.text,
    this.finalParagraph,
    this.sourcePackage,
    this.containsPictures,
    this.alt,
  );
}

/// Keyboard, native menus and the Quill context menu all call these same two
/// methods. Quill's default synchronous Cut cannot wait for a native write.
class FolioDocumentController extends q.QuillController {
  final DocumentClipboard clipboard;
  final bool Function() active;
  final int Function() session;
  final void Function(String) notice;
  final String Function(Map attrs)? displayWorkbook;
  final String? Function()? currentPackage;
  final Future<Uint8List> Function(String src)? pictureReader;
  final Future<bool> Function(Uint8List bytes, String alt)? pastePicture;
  _Copied? _copy;
  bool _disposed = false;
  Future<bool>? _pasting;
  int _changes = 0;
  Future<void>? _writing;
  StreamSubscription? _monitor;
  FolioDocumentController({
    required super.document,
    required super.selection,
    super.readOnly,
    required this.clipboard,
    required this.active,
    required this.session,
    required this.notice,
    this.displayWorkbook,
    this.currentPackage,
    this.pictureReader,
    this.pastePicture,
  }) {
    _watch();
  }

  void _watch() {
    _monitor?.cancel();
    _monitor = document.synchronousChanges.listen((_) => _changes++);
  }

  @override
  set document(q.Document next) {
    _changes++;
    super.document = next;
    _watch();
  }

  Future<void> get clipboardReady async {
    if (_writing != null) await _writing;
    if (_pasting != null) await _pasting;
  }

  void _report(Object error) {
    if (_disposed || !active()) return;
    notice(switch (error) {
      FormatException e => e.message,
      PlatformException e => e.message ?? 'The clipboard is unavailable.',
      _ => 'The clipboard is unavailable. Try again.',
    });
  }

  @override
  bool clipboardSelection(bool copy) {
    if (_disposed ||
        !active() ||
        !selection.isValid ||
        selection.isCollapsed ||
        (!copy && readOnly)) {
      return false;
    }
    if (_writing != null || _pasting != null) {
      notice('Wait for the current clipboard operation to finish.');
      return false;
    }
    final captured = _Selection(this);
    final source = document.toDelta();
    final part = source.slice(selection.start, selection.end);
    _writing = _write(
      captured,
      part,
      finalParagraph: _finalParagraph(source, part, captured.range),
      cut: !copy,
    ).whenComplete(() => _writing = null);
    return true;
  }

  // Quill stores headings, alignment and list format on the newline.
  // Select All stops just before the last newline. Preserve the visual
  // format of a fully selected line without copying an extra character,
  // an Office identity or an unselected paragraph's format.
  Map<String, dynamic>? _finalParagraph(
    Delta source,
    Delta part,
    TextSelection range,
  ) {
    if (range.end >= document.length) return null;
    final next = source.slice(range.end, range.end + 1).toList().first;
    if (next.data != '\n' || next.attributes == null) return null;
    final content = part.toList();
    final last = content.last.data;
    if (last is! String || last.endsWith('\n')) return null;
    if (range.start > 0 &&
        source.slice(range.start - 1, range.start).toList().first.data !=
            '\n' &&
        !content.any(
          (op) => op.data is String && (op.data as String).contains('\n'),
        )) {
      return null;
    }
    final style = <String, dynamic>{
      for (final key in ['header', 'align', 'list', 'indent'])
        if (next.attributes![key] != null) key: next.attributes![key],
    };
    return style.isEmpty ? null : style;
  }

  Future<void> _write(
    _Selection captured,
    Delta part, {
    required Map<String, dynamic>? finalParagraph,
    required bool cut,
  }) async {
    try {
      final random = Random.secure();
      final token = base64Url.encode(
        List.generate(24, (_) => random.nextInt(256)),
      );
      final data = encodeDocumentClipboard(
        part,
        finalParagraph: finalParagraph,
        displayWorkbook: displayWorkbook,
      );
      final package = currentPackage?.call();
      final operations = part.toList();
      final hasPictures = operations.any((op) {
        final v = op.data;
        if (v is! Map) return false;
        if (v.containsKey('folioImage')) return true;
        final block = v['folioNode'];
        return block is String && block.contains('"type":"image"');
      });
      String alt = '';
      if (hasPictures && operations.length == 1 && pictureReader != null) {
        final value = operations.single.data;
        if (value is Map && value['folioImage'] is String) {
          final attrs = jsonDecode(value['folioImage'])['attrs'];
          alt = attrs['alt'] as String? ?? '';
          try {
            data['picture'] = await pictureReader!(attrs['src'] as String);
          } catch (_) {
            if (cut) {
              throw const FormatException(
                'The picture could not be copied. The selection is unchanged.',
              );
            }
            // An unsupported Word object can still be copied in this document.
          }
          if (_disposed ||
              session() != captured.session ||
              currentPackage?.call() != package) {
            return;
          }
        }
      }
      final generation = await clipboard.write(data, token);
      if (_disposed) return;
      if (session() == captured.session) {
        _copy = _Copied(
          token,
          generation,
          captured.session,
          part,
          data['text'],
          finalParagraph,
          package,
          hasPictures,
          alt,
        );
      }
      if (!cut) return;
      if (!captured.current(this)) {
        if (active()) {
          notice(
            'The selection changed. Folio copied the original selection and kept it in place.',
          );
        }
        return;
      }
      final r = captured.range;
      replaceText(
        r.start,
        r.end - r.start,
        '',
        TextSelection.collapsed(offset: r.start),
      );
    } catch (error) {
      _report(error);
    }
  }

  @override
  Future<bool> clipboardPaste({void Function()? updateEditor}) =>
      paste(then: updateEditor);

  Future<bool> paste({bool plain = false, void Function()? then}) {
    if (_disposed ||
        !active() ||
        readOnly ||
        _pasting != null ||
        !selection.isValid) {
      return Future.value(false);
    }
    return _pasting = _paste(plain, then).whenComplete(() {
      _pasting = null;
    });
  }

  Future<bool> _paste(bool plain, void Function()? then) async {
    try {
      final selected = _Selection(this);
      if (_writing != null) await _writing;
      if (!selected.current(this)) return false;
      final item = await clipboard.read(plain: plain);
      if (!selected.current(this)) return false;
      if (item == null) {
        notice('Copy text, a table or a picture first.');
        return false;
      }
      final copied = _copy;
      final text = item['text'];
      final markup = item['html'];
      Delta? rich;
      Map<String, dynamic>? finalParagraph;
      final local =
          !plain &&
          copied != null &&
          session() == copied.session &&
          item['generation'] == copied.generation &&
          item['token'] == copied.token &&
          text == copied.text;
      final picture = item['picture'];
      if (local &&
          (!copied.containsPictures ||
              copied.sourcePackage == currentPackage?.call())) {
        rich = copied.selection;
        finalParagraph = copied.finalParagraph;
      } else if (!plain && picture is Uint8List && pastePicture != null) {
        final ok = await pastePicture!(picture, local ? copied.alt : '');
        if (ok && !_disposed && active()) then?.call();
        return ok;
      } else if (local && copied.containsPictures) {
        notice('The picture source changed. Copy the selection again.');
        return false;
      } else if (!plain && markup is String) {
        rich = markup.length > 32000
            ? await compute(decodeDocumentHtml, markup)
            : decodeDocumentHtml(markup);
      } else if (!plain && item['runs'] is List) {
        rich = decodeClipboardRuns(item['runs']);
      }
      if (!selected.current(this)) return false;
      final r = selected.range;
      if (rich != null && rich.isNotEmpty) {
        _insert(r, rich, finalParagraph);
      } else if (text is String && (plain || rich == null)) {
        final clean = clipboardText(text);
        if (clean.isEmpty) return false;
        replaceText(
          r.start,
          r.end - r.start,
          clean,
          TextSelection.collapsed(offset: r.start + clean.length),
        );
        if (item['plainFallback'] == true) {
          notice('The formatting could not be read. Pasted as plain text.');
        }
      } else {
        notice('No supported text was found. Try Paste as Plain Text.');
        return false;
      }
      then?.call();
      return true;
    } catch (error) {
      _report(error);
      return false;
    }
  }

  void _insert(
    TextSelection r,
    Delta rich,
    Map<String, dynamic>? finalParagraph,
  ) {
    final ops = rich.toList();
    final first = ops.first.data;
    final source = document.toDelta();
    final before = r.start > 0
        ? source.slice(r.start - 1, r.start).toList().first.data
        : null;
    if (first is Map &&
        first['folioNode'] != null &&
        before != null &&
        before != '\n') {
      rich = (Delta()..insert('\n')).concat(rich);
    }
    var end = r.end;
    final last = ops.last.data;
    if (last is Map && last['folioNode'] != null) {
      rich = rich.concat(Delta()..insert('\n'));
    } else if (finalParagraph != null &&
        (before == null ||
            before == '\n' ||
            ops.any(
              (op) => op.data is String && (op.data as String).contains('\n'),
            )) &&
        end < document.length &&
        source.slice(end, end + 1).toList().first.data == '\n') {
      rich = rich.concat(Delta()..insert('\n', finalParagraph));
    }
    // Consume a selected paragraph's existing terminator when the copied
    // selection supplies one. Never consume a neighbouring empty paragraph.
    final tail = rich.toList().last.data;
    if (tail is String &&
        tail.endsWith('\n') &&
        end < document.length &&
        (r.isCollapsed ||
            source.slice(end - 1, end).toList().last.data != '\n') &&
        source.slice(end, end + 1).toList().first.data == '\n') {
      end++;
    }
    final length = rich.toList().fold(0, (n, op) => n + op.length!);
    replaceText(
      r.start,
      end - r.start,
      rich,
      TextSelection.collapsed(offset: r.start + length),
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _copy = null;
    _monitor?.cancel();
    super.dispose();
  }
}
