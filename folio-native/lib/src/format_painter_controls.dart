import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

enum PainterCommand { capture, apply }

bool get _mac => defaultTargetPlatform == TargetPlatform.macOS;
String get painterModifier => _mac ? '⌘+Option' : 'Ctrl+Alt';

/// Keep Control+Option available to VoiceOver on Mac and AltGr available
/// to international layouts. Neither command reads the system clipboard.
PainterCommand? painterCommand(KeyEvent event) {
  final keys = HardwareKeyboard.instance;
  if (keys.isShiftPressed || !keys.isAltPressed) return null;
  if (_mac) {
    if (!keys.isMetaPressed || keys.isControlPressed) return null;
  } else if (!keys.isControlPressed ||
      keys.isMetaPressed ||
      keys.physicalKeysPressed.contains(PhysicalKeyboardKey.altRight)) {
    return null;
  }
  if (event.logicalKey == LogicalKeyboardKey.keyC) {
    return PainterCommand.capture;
  }
  if (event.logicalKey == LogicalKeyboardKey.keyV) return PainterCommand.apply;
  return null;
}

class PainterBar extends StatelessWidget {
  final bool sticky;
  final bool explicit;
  final String? source;
  final String? preview;
  final Color accent;
  final VoidCallback? onApply;
  final VoidCallback onCancel;
  const PainterBar({
    super.key,
    this.source,
    this.preview,
    required this.sticky,
    required this.explicit,
    required this.onApply,
    required this.onCancel,
    required this.accent,
  });

  @override
  Widget build(BuildContext context) {
    final label = [
      'Format Painter',
      ?source,
      if (sticky) 'Keep on',
      if (preview != null)
        'Paint $preview'
      else if (explicit)
        'Select a target and press $painterModifier+V'
      else if (source == null)
        'Click a word or select text'
      else
        'Click a cell or drag over a range',
    ].join('   ·   ');
    return Material(
      color: Color.alphaBlend(accent.withAlpha(18), Colors.white),
      child: Padding(
        padding: const EdgeInsets.only(left: 14, right: 8),
        child: Row(
          children: [
            Icon(Icons.format_paint_outlined, size: 16, color: accent),
            const SizedBox(width: 8),
            Expanded(
              child: Semantics(
                liveRegion: preview == null,
                child: Tooltip(
                  message: label,
                  excludeFromSemantics: true,
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, color: accent),
                  ),
                ),
              ),
            ),
            TextButton(
              key: const Key('apply-format-painter'),
              onPressed: onApply,
              child: const Text('Apply to selection'),
            ),
            TextButton(
              key: const Key('stop-format-painter'),
              onPressed: onCancel,
              child: const Text('Done (Esc)'),
            ),
          ],
        ),
      ),
    );
  }
}
