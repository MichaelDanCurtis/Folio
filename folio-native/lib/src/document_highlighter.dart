import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as q;
import 'command_buttons.dart';
import 'document_ink.dart';
import 'document_run_format.dart';
import 'draft_text_field.dart';
import 'swatch_grid.dart';

Color _color(String hex) =>
    Color(0xff000000 | int.parse(hex.substring(1), radix: 16));

class DocumentHighlighter extends StatefulWidget {
  const DocumentHighlighter({
    super.key,
    required this.controller,
    required this.focus,
    this.activeInk,
    this.onInk,
  });
  final q.QuillController controller;
  final FocusNode focus;
  // In body text a collapsed selection can start a persistent highlighter.
  // Dialogs use ordinary selection and insertion formatting.
  final String? activeInk;
  final ValueChanged<String?>? onInk;
  @override
  State<DocumentHighlighter> createState() => _DocumentHighlighterState();
}

class _DocumentHighlighterState extends State<DocumentHighlighter> {
  String last = '#FFFF00';

  @override
  void didUpdateWidget(DocumentHighlighter oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) last = '#FFFF00';
  }

  void choose(String ink, {bool pen = false}) {
    final editor = widget.controller;
    if (ink.isNotEmpty) setState(() => last = ink);
    if (widget.onInk != null &&
        (pen || widget.activeInk != null || editor.selection.isCollapsed)) {
      widget.onInk!(ink);
    } else {
      widget.onInk?.call(null);
      applyRunProperty(editor, 'background', ink.isEmpty ? null : ink);
    }
    widget.focus.requestFocus();
  }

  Future<void> shading() async {
    final editor = widget.controller,
        doc = editor.document,
        range = editor.selection;
    final initial = editor.getSelectionStyle().attributes['wordShading']?.value;
    final before = doc.toDelta();
    final color = await showDialog<String>(
      context: context,
      builder: (_) =>
          _ShadingDialog(initial: initial is String ? initial : null),
    );
    if (!mounted || editor != widget.controller) return;
    if (color != null) {
      if (doc != editor.document ||
          range != editor.selection ||
          before != doc.toDelta()) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Text changed. Select it again before formatting.'),
          ),
        );
        return;
      }
      widget.onInk?.call(null);
      applyRunProperty(editor, 'wordShading', color.isEmpty ? null : color);
    }
    widget.focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final ink = widget.activeInk ?? last;
    final active = widget.activeInk != null;
    final name = ink.isEmpty
        ? 'No color'
        : documentInks.firstWhere((item) => item.$1 == ink).$2;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        commandButton(
          key: const Key('document-highlight'),
          tooltip: active
              ? 'Stop highlighting (Esc)'
              : 'Text highlight color ($name)',
          isSelected: active,
          visualDensity: VisualDensity.compact,
          icon: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                ink.isEmpty
                    ? Icons.format_color_reset
                    : Icons.border_color_outlined,
                size: 17,
              ),
              const SizedBox(height: 1),
              Container(
                width: 20,
                height: 5,
                decoration: BoxDecoration(
                  color: ink.isEmpty ? Colors.white : _color(ink),
                  border: Border.all(color: Colors.black26, width: .5),
                ),
              ),
            ],
          ),
          onPressed: active ? () => widget.onInk!(null) : () => choose(last),
        ),
        commandMenu<String>(
          key: const Key('document-highlight-menu'),
          tooltip: 'Highlight colors and shading',
          constraints: const BoxConstraints.tightFor(width: 248),
          child: const SizedBox(
            height: 32,
            width: 20,
            child: Icon(
              Icons.arrow_drop_down,
              size: 19,
              semanticLabel: 'Highlight colors and shading',
            ),
          ),
          onSelected: (value) {
            switch (value) {
              case 'shading':
                shading();
              case 'pen':
                choose(last, pen: true);
              case 'none':
                choose('');
              default:
                choose(value.substring('highlighter-'.length));
            }
          },
          itemBuilder: (_) => [
            SwatchGrid(
              colors: documentInks,
              selected: ink,
              valuePrefix: 'highlighter-',
            ),
            const PopupMenuItem(
              value: 'none',
              key: Key('document-highlight-none'),
              height: 36,
              child: Text('No color'),
            ),
            if (widget.onInk != null)
              const PopupMenuItem(
                value: 'pen',
                key: Key('document-highlight-pen'),
                height: 36,
                child: Text('Keep highlighting'),
              ),
            const PopupMenuDivider(),
            const PopupMenuItem(
              value: 'shading',
              key: Key('document-shading'),
              height: 36,
              child: Text('Custom text shading…'),
            ),
          ],
        ),
      ],
    );
  }
}

class _ShadingDialog extends StatefulWidget {
  const _ShadingDialog({this.initial});
  final String? initial;
  @override
  State<_ShadingDialog> createState() => _ShadingDialogState();
}

class _ShadingDialogState extends State<_ShadingDialog> {
  late final entry = TextEditingController(text: widget.initial ?? '#FFF2CC');
  String? get hex {
    final value = entry.text
        .trim()
        .replaceFirst(RegExp('^#'), '')
        .toUpperCase();
    return RegExp(r'^[A-F0-9]{6}$').hasMatch(value) ? '#$value' : null;
  }

  @override
  void dispose() {
    entry.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Text shading'),
    content: SizedBox(
      width: 320,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Shading sits behind the highlight. Remove the highlight to see the fill.',
          ),
          const SizedBox(height: 16),
          draftTextField(
            key: const Key('document-shading-hex'),
            controller: entry,
            autofocus: true,
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) {
              if (hex != null) Navigator.pop(context, hex);
            },
            decoration: InputDecoration(
              labelText: 'Hex color',
              errorText: hex == null
                  ? 'Use six digits, for example #FFF2CC.'
                  : null,
              prefixIcon: Icon(
                Icons.square,
                color: hex == null ? Colors.grey : _color(hex!),
              ),
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, ''),
        child: const Text('No shading'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const Key('document-shading-apply'),
        onPressed: hex == null ? null : () => Navigator.pop(context, hex),
        child: const Text('Apply'),
      ),
    ],
  );
}

class HighlightBar extends StatelessWidget {
  final String ink;
  final VoidCallback onStop;
  const HighlightBar({super.key, required this.ink, required this.onStop});
  @override
  Widget build(BuildContext context) {
    final label = ink.isEmpty
        ? 'Remove highlighting'
        : 'Highlighter   ·   ${documentInks.firstWhere((item) => item.$1 == ink).$2}';
    return Material(
      color: const Color(0xffedf4fc),
      child: Padding(
        padding: const EdgeInsets.only(left: 14, right: 8),
        child: Row(
          children: [
            Icon(
              ink.isEmpty
                  ? Icons.format_color_reset
                  : Icons.border_color_outlined,
              size: 16,
              color: const Color(0xff1656a6),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: Text(
                  '$label   ·   Click a word or select text',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    color: Color(0xff1656a6),
                  ),
                ),
              ),
            ),
            TextButton(onPressed: onStop, child: const Text('Done (Esc)')),
          ],
        ),
      ),
    );
  }
}
