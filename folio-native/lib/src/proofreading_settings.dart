import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';

const proofreadingLanguages = {
  'en-US': 'English (US)',
  'en-GB': 'English (UK)',
  'en-CA': 'English (Canada)',
  'en-AU': 'English (Australia)',
  'en-IN': 'English (India)',
};

/// One writer per application. A word learned in any tab is visible in all
/// the others. A failed write leaves the last committed dictionary intact.
class ProofreadingSettings extends ChangeNotifier {
  ProofreadingSettings([this.path]) {
    if (path == null) {
      _loaded = true;
    } else {
      _pending = _load();
    }
  }
  final String? path;
  String language = 'en-US';
  bool enabled = true, grammar = true, style = false;
  Set<String> words = const {};
  String? error;
  bool _disposed = false, _loaded = false;
  Future<void> _pending = Future.value();
  bool get loaded => _loaded;
  Future<void> flush() => _pending;

  Future<void> _load() async {
    try {
      final file = File(path!);
      if (await file.exists()) {
        final data = jsonDecode(await file.readAsString()) as Map;
        final storedWords = List<String>.from(data['words'] ?? const []);
        if ([
              'grammar',
              'enabled',
              'style',
            ].any((key) => data.containsKey(key) && data[key] is! bool) ||
            (data.containsKey('language') && data['language'] is! String) ||
            storedWords.length > 10000 ||
            storedWords.any((w) => w.length > 100 || w.trim().isEmpty)) {
          throw const FormatException('Invalid dictionary');
        }
        words = Set.unmodifiable(storedWords.map((w) => w.toLowerCase()));
        language = proofreadingLanguages.containsKey(data['language'])
            ? data['language']
            : 'en-US';
        enabled = data['enabled'] != false;
        grammar = data['grammar'] != false;
        style = data['style'] == true;
      }
    } catch (_) {
      error =
          'Your saved dictionary could not be read. It has been left intact.';
    } finally {
      _loaded = true;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> update({
    String? language,
    bool? enabled,
    bool? grammar,
    bool? style,
    String? learn,
    String? forget,
  }) {
    final next = _pending.then((_) async {
      if (error != null) throw StateError(error!);
      final word = learn?.trim().toLowerCase();
      if (word != null &&
          (word.isEmpty ||
              word.length > 100 ||
              (words.length >= 10000 && !words.contains(word)))) {
        throw StateError(
          'Enter a word of up to 100 characters. The dictionary holds 10,000 words.',
        );
      }
      final updated = {...words, ?word};
      if (forget != null) updated.remove(forget.trim().toLowerCase());
      final dialect = proofreadingLanguages.containsKey(language)
          ? language!
          : this.language;
      final checking = enabled ?? this.enabled;
      final grammarCheck = grammar ?? this.grammar;
      final styleCheck = style ?? this.style;
      if (path != null) {
        final temp = File('$path.tmp');
        await temp.parent.create(recursive: true);
        await temp.writeAsString(
          jsonEncode({
            'language': dialect,
            'enabled': checking,
            'grammar': grammarCheck,
            'style': styleCheck,
            'words': updated.toList()..sort(),
          }),
          flush: true,
        );
        await temp.rename(path!);
      }
      this.language = dialect;
      this.enabled = checking;
      this.grammar = grammarCheck;
      this.style = styleCheck;
      words = Set.unmodifiable(updated);
      if (!_disposed) notifyListeners();
    });
    // A rejected edit reports to its caller without poisoning later writes.
    _pending = next.catchError((Object _) {});
    return next;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
