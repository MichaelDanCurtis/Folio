import 'package:flutter/services.dart';

const defaultFontFamilies = [
  'Aptos',
  'Arial',
  'Calibri',
  'Cambria',
  'Courier New',
  'Georgia',
  'Helvetica',
  'Menlo',
  'Times New Roman',
  'Verdana',
];

/// Read on demand. No installed-font claims on hosts without this channel.
Future<List<String>?> installedFontFamilies() async {
  try {
    final list = await const MethodChannel(
      'folio/fonts',
    ).invokeListMethod<String>('families');
    return list == null || list.isEmpty ? null : list;
  } on MissingPluginException {
    return null;
  } on PlatformException {
    return null;
  }
}
