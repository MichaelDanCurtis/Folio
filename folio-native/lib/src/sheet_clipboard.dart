import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'clipboard_table.dart';

/// Native cell data is an opaque, process-local token. Only the selected text
/// goes on the public clipboard; an attached source workbook never does.
class SheetClipboard {
  static const channel = MethodChannel('folio/clipboard');
  static Future<void> write(
    Map<String, dynamic> copied, {
    bool requireToken = false,
  }) async {
    try {
      await channel.invokeMethod<void>('write', {
        'text': copied['text'],
        'token': copied['token'],
        'html': ?copied['html'],
      });
    } on MissingPluginException {
      if (requireToken) {
        throw UnsupportedError(
          'Cut needs the desktop cell clipboard. Use Copy to transfer values.',
        );
      }
      await Clipboard.setData(ClipboardData(text: copied['text'] as String));
    }
  }

  static Future<Map<String, dynamic>?> read({bool textOnly = false}) async {
    try {
      final value = await channel.invokeMapMethod<String, dynamic>('read');
      if (value == null) return null;
      final markup = value['html'];
      if (value['rtfText'] case final String rich) {
        // Displayed RTF values are never formulas. Quote each cell so
        // embedded double quotes stay literal in the core TSV decoder.
        if (textOnly) return {'text': value['text'] ?? rich};
        final lines = rich
            .replaceAll('\r\n', '\n')
            .replaceAll('\r', '\n')
            .split('\n');
        if (lines.length > 1 && lines.last.isEmpty) lines.removeLast();
        String literal(String cell) {
          if (cell.trimLeft().startsWith('=') || cell.startsWith("'")) {
            cell = "'$cell";
          }
          return '"${cell.replaceAll('"', '""')}"';
        }

        return {
          'text': lines
              .map((line) => line.split('\t').map(literal).join('\t'))
              .join('\r\n'),
        };
      }
      if (!textOnly && value['token'] == null && markup is String) {
        final table = markup.length > 32000
            ? await compute(clipboardTableToTsv, markup)
            : clipboardTableToTsv(markup);
        if (table != null) return {'text': table};
      }
      if (value['text'] == null) {
        throw const FormatException('No plain text is available to paste.');
      }
      return {'text': value['text'], if (!textOnly) 'token': ?value['token']};
    } on MissingPluginException {
      final data = await Clipboard.getData('text/plain');
      return data?.text == null ? null : {'text': data!.text};
    }
  }
}
