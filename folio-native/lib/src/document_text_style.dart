import 'command_buttons.dart';
import 'document_case.dart';
import 'document_font_controls.dart';
import 'document_highlighter.dart';
import 'document_run_format.dart';
import 'document_fields.dart';
import 'document_line_breaks.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart' as q;
import 'document_lists.dart';

Map<String, dynamic> lineRunProperties(q.Line line) =>
    Map<String, dynamic>.from(
      listMetadata(
                line.style.attributes['token']?.value,
              )['paragraphFormat']?['inheritedRun']
              as Map? ??
          {},
    );
Color? wordTextColor(dynamic value) {
  if (value is! String) return null;
  final hex = value.replaceFirst('#', '');
  if (!RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(hex)) return null;
  return Color(0xff000000 | int.parse(hex, radix: 16));
}

TextStyle inheritedRunStyle(Map run, TextStyle base) {
  final size = run['sz'];
  final font = run['rFonts'] as Map? ?? {};
  final underline = run['u'] != null && run['u'] != 'none';
  return base.copyWith(
    fontFamily: font['ascii'] as String? ?? font['hAnsi'] as String?,
    fontSize: size is num && size > 0 ? size / 2 * 4 / 3 : null,
    fontWeight: run['bold'] is bool
        ? (run['bold'] == true ? FontWeight.bold : FontWeight.normal)
        : null,
    fontStyle: run['italic'] is bool
        ? (run['italic'] == true ? FontStyle.italic : FontStyle.normal)
        : null,
    color: wordTextColor(run['color']?['val']),
    decoration: TextDecoration.combine([
      if (underline) TextDecoration.underline,
      if (run['strike'] == true) TextDecoration.lineThrough,
    ]),
    decorationStyle: switch (run['u']) {
      'double' => TextDecorationStyle.double,
      'wave' || 'wavyHeavy' || 'wavyDouble' => TextDecorationStyle.wavy,
      'dotted' || 'dottedHeavy' => TextDecorationStyle.dotted,
      'dash' ||
      'dashLong' ||
      'dashedHeavy' ||
      'dashLongHeavy' => TextDecorationStyle.dashed,
      _ => TextDecorationStyle.solid,
    },
  );
}

TextStyle directRunStyle(Map run, Map attrs, TextStyle base) {
  final inheritedUnderline = run['u'] != null && run['u'] != 'none';
  final underline = attrs.containsKey('underline')
      ? attrs['underline'] == true
      : attrs['link'] != null ||
            inheritedUnderline ||
            (base.decoration?.contains(TextDecoration.underline) ?? false);
  final strike = attrs.containsKey('strike')
      ? attrs['strike'] == true
      : run['strike'] == true ||
            (base.decoration?.contains(TextDecoration.lineThrough) ?? false);
  final size = directPointSize(attrs['size']);
  return base.copyWith(
    backgroundColor:
        wordTextColor(attrs['background']) ??
        wordTextColor(attrs['wordShading']),
    fontWeight: attrs['bold'] is bool
        ? (attrs['bold'] == true ? FontWeight.bold : FontWeight.normal)
        : null,
    fontStyle: attrs['italic'] is bool
        ? (attrs['italic'] == true ? FontStyle.italic : FontStyle.normal)
        : null,
    fontSize: size != null && size > 0 ? size * 4 / 3 : null,
    decoration: TextDecoration.combine([
      if (underline) TextDecoration.underline,
      if (strike) TextDecoration.lineThrough,
    ]),
  );
}

TextStyle paragraphInlineStyle(
  BuildContext context,
  q.Line line,
  Map<String, dynamic> attrs,
  TextStyle base,
) => directRunStyle(lineRunProperties(line), attrs, base);
TextAlign paragraphAlignment(
  BuildContext context,
  q.Line line,
  TextAlign fallback,
) => switch (listMetadata(
  line.style.attributes['token']?.value,
)['paragraphFormat']?['inheritedAlignment']) {
  'center' => TextAlign.center,
  'right' || 'end' => TextAlign.end,
  'left' || 'start' => TextAlign.start,
  'both' || 'distribute' => TextAlign.justify,
  _ => fallback,
};

/// Shift+F3 cycles the case of the selection (W01.13).
class CycleTextCase extends Intent {
  const CycleTextCase();
}

class ToggleDocumentMark extends Intent {
  final String mark;
  const ToggleDocumentMark(this.mark);
}

const documentMarkShortcuts = <ShortcutActivator, Intent>{
  ...documentLineBreakShortcuts,
  ...fontSizeShortcuts,
  SingleActivator(LogicalKeyboardKey.keyB, meta: true): ToggleDocumentMark(
    'bold',
  ),
  SingleActivator(LogicalKeyboardKey.keyB, control: true): ToggleDocumentMark(
    'bold',
  ),
  SingleActivator(LogicalKeyboardKey.keyI, meta: true): ToggleDocumentMark(
    'italic',
  ),
  SingleActivator(LogicalKeyboardKey.keyI, control: true): ToggleDocumentMark(
    'italic',
  ),
  SingleActivator(LogicalKeyboardKey.keyU, meta: true): ToggleDocumentMark(
    'underline',
  ),
  SingleActivator(LogicalKeyboardKey.keyU, control: true): ToggleDocumentMark(
    'underline',
  ),
  SingleActivator(LogicalKeyboardKey.f3, shift: true): CycleTextCase(),
};
bool documentMarkEnabled(q.QuillController controller, String key) =>
    DocumentRunSummary(controller).enabled.contains(key);

void toggleDocumentMark(q.QuillController controller, String key) {
  controller.formatSelection(
    q.Attribute.fromKeyValue(key, !documentMarkEnabled(controller, key))!,
  );
}

Map<Type, Action<Intent>> documentMarkActions(
  q.QuillController controller,
  FocusNode focus,
) => {
  ...documentLineBreakActions(controller),
  StepFontSize: CallbackAction<StepFontSize>(
    onInvoke: (intent) {
      adjustFontSize(controller, grow: intent.grow, single: intent.single);
      focus.requestFocus();
      return null;
    },
  ),
  ToggleDocumentMark: CallbackAction<ToggleDocumentMark>(
    onInvoke: (intent) {
      toggleDocumentMark(controller, intent.mark);
      focus.requestFocus();
      return null;
    },
  ),
  CycleTextCase: CallbackAction<CycleTextCase>(
    onInvoke: (_) {
      applyTextCase(controller);
      focus.requestFocus();
      return null;
    },
  ),
};

class DocumentTextToolbar extends StatelessWidget {
  final q.QuillController controller;
  final FocusNode focus;

  /// The document's style catalog, for Clear All Formatting's Normal style.
  final Map? Function()? styles;
  final String? activeInk;
  final VoidCallback? onLink;
  final ValueChanged<String?>? onInk;
  const DocumentTextToolbar({
    required this.controller,
    required this.focus,
    this.styles,
    this.activeInk,
    this.onLink,
    this.onInk,
    super.key,
  });
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final compact = box.maxWidth < 880;
      // Draft editors add a link button to the trailing commands.
      final tight = box.maxWidth < (onLink == null ? 695 : 754);
      final runTools = AnimatedBuilder(
        animation: controller,
        builder: (context, _) {
          final summary = DocumentRunSummary(controller);
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final item in const [
                ('bold', 'Bold', Icons.format_bold),
                ('italic', 'Italic', Icons.format_italic),
                ('underline', 'Underline', Icons.format_underline),
                ('strike', 'Strikethrough', Icons.format_strikethrough),
              ])
                commandButton(
                  key: ValueKey('document-mark-${item.$1}'),
                  tooltip: item.$2,
                  isSelected: summary.enabled.contains(item.$1),
                  icon: Icon(item.$3, size: 19),
                  visualDensity: VisualDensity.compact,
                  onPressed: () {
                    toggleDocumentMark(controller, item.$1);
                    focus.requestFocus();
                  },
                ),
              const SizedBox(width: 4),
              DocumentFontControls(
                controller: controller,
                focus: focus,
                compact: compact,
                summary: summary,
              ),
              const SizedBox(width: 4),
              DocumentHighlighter(
                controller: controller,
                focus: focus,
                activeInk: activeInk,
                onInk: onInk,
              ),
              commandMenu<TextCase>(
                key: const Key('document-change-case'),
                tooltip: 'Change case (Shift+F3)',
                icon: const Icon(Icons.text_fields, size: 19),
                onSelected: (mode) {
                  applyTextCase(controller, mode);
                  focus.requestFocus();
                },
                itemBuilder: (_) => [
                  for (final entry in textCaseLabels.entries)
                    PopupMenuItem(
                      key: ValueKey('change-case-${entry.key.name}'),
                      value: entry.key,
                      child: Text(entry.value),
                    ),
                ],
              ),
              commandButton(
                key: const Key('document-clear-formatting'),
                tooltip: 'Clear all formatting',
                icon: const Icon(Icons.format_clear, size: 19),
                visualDensity: VisualDensity.compact,
                onPressed: () {
                  applyClearFormatting(controller, styles: styles?.call());
                  focus.requestFocus();
                },
              ),
            ],
          );
        },
      );
      final paragraphTools = q.QuillSimpleToolbar(
        controller: controller,
        config: const q.QuillSimpleToolbarConfig(
          multiRowsDisplay: false,
          showFontFamily: false,
          showFontSize: false,
          showBackgroundColorButton: false,
          showUndo: false,
          showRedo: false,
          showBoldButton: false,
          showItalicButton: false,
          showUnderLineButton: false,
          showStrikeThrough: false,
          showHeaderStyle: false,
          showAlignmentButtons: true,
          showInlineCode: false,
          showCodeBlock: false,
          showListCheck: false,
          showQuote: false,
          showSubscript: false,
          showSuperscript: false,
          showClearFormat: false,
          showLink: false,
        ),
      );
      final endTools = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (onLink != null)
            commandButton(
              key: const Key('draft-link'),
              icon: const Icon(Icons.link, size: 19),
              tooltip: 'Insert or edit hyperlink',
              onPressed: onLink,
            ),
          commandButton(
            key: const Key('document-line-break'),
            tooltip: 'Line break (Shift+Enter)',
            icon: const Icon(Icons.keyboard_return, size: 19),
            onPressed: () {
              insertDocumentLineBreak(controller);
              focus.requestFocus();
            },
          ),
          commandMenu<String>(
            key: const Key('insert-page-field'),
            tooltip: 'Insert page field',
            icon: const Icon(Icons.numbers, size: 19),
            onSelected: (kind) {
              insertPageField(controller, kind);
              focus.requestFocus();
            },
            itemBuilder: (_) => [
              for (final entry in pageFieldLabels.entries)
                PopupMenuItem(value: entry.key, child: Text(entry.value)),
            ],
          ),
        ],
      );
      if (tight) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: runTools,
            ),
            Row(
              children: [
                Expanded(child: paragraphTools),
                endTools,
              ],
            ),
          ],
        );
      }
      return Row(
        children: [
          runTools,
          Expanded(child: paragraphTools),
          endTools,
        ],
      );
    },
  );
}
