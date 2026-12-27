// ignore_for_file: experimental_member_use
import 'package:flutter/services.dart';
import 'package:flutter_quill/src/editor_toolbar_controller_shared/clipboard/clipboard_service.dart';

class TestDocumentClipboard extends ClipboardService {
  String? html;
  @override
  Future<String?> getHtmlText() async => html;
  @override
  Future<String?> getHtmlFile() async => null;
  @override
  Future<String?> getMarkdownFile() async => null;
  @override
  Future<Uint8List?> getImageFile() async => null;
  @override
  Future<Uint8List?> getGifFile() async => null;
  @override
  Future<void> copyImage(Uint8List bytes) async {}
}
