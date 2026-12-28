import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart' as q;

import 'command_buttons.dart';
import 'document_run_format.dart';
import 'draft_text_field.dart';
import 'editor_font_catalog.dart';

class StepFontSize extends Intent {
  const StepFontSize({required this.grow, this.single = false});
  final bool grow;
  final bool single;
}

const fontSizeShortcuts = <ShortcutActivator, Intent>{
  // A host can report shifted punctuation as its printed character.
  // Handle both logical key representations on international layouts.
  SingleActivator(LogicalKeyboardKey.greater, control: true, shift: true):
      StepFontSize(grow: true),
  SingleActivator(LogicalKeyboardKey.less, control: true, shift: true):
      StepFontSize(grow: false),
  SingleActivator(LogicalKeyboardKey.greater, meta: true, shift: true):
      StepFontSize(grow: true),
  SingleActivator(LogicalKeyboardKey.less, meta: true, shift: true):
      StepFontSize(grow: false),
  SingleActivator(LogicalKeyboardKey.period, control: true, shift: true):
      StepFontSize(grow: true),
  SingleActivator(LogicalKeyboardKey.comma, control: true, shift: true):
      StepFontSize(grow: false),
  SingleActivator(LogicalKeyboardKey.period, meta: true, shift: true):
      StepFontSize(grow: true),
  SingleActivator(LogicalKeyboardKey.comma, meta: true, shift: true):
      StepFontSize(grow: false),
  SingleActivator(LogicalKeyboardKey.bracketRight, control: true): StepFontSize(
    grow: true,
    single: true,
  ),
  SingleActivator(LogicalKeyboardKey.bracketLeft, control: true): StepFontSize(
    grow: false,
    single: true,
  ),
  SingleActivator(LogicalKeyboardKey.bracketRight, meta: true): StepFontSize(
    grow: true,
    single: true,
  ),
  SingleActivator(LogicalKeyboardKey.bracketLeft, meta: true): StepFontSize(
    grow: false,
    single: true,
  ),
};

class DocumentFontControls extends StatelessWidget {
  const DocumentFontControls({
    super.key,
    required this.controller,
    required this.focus,
    required this.summary,
    required this.compact,
  });
  final q.QuillController controller;
  final FocusNode focus;
  final DocumentRunSummary summary;
  final bool compact;

  void _apply(String key, Object? value) {
    applyRunProperty(controller, key, value);
    focus.requestFocus();
  }

  Future<void> _choose(BuildContext context, {required bool family}) async {
    final doc = controller.document;
    final selection = controller.selection;
    final snapshot = doc.toDelta();
    final chosen = await showDialog<String>(
      context: context,
      builder: (_) => _FontDialog(
        family: family,
        selected: family
            ? summary.family
            : summary.points == null
            ? null
            : displayPoints(summary.points!),
      ),
    );
    if (!context.mounted ||
        (context.widget as DocumentFontControls).controller != controller) {
      return;
    }
    if (chosen == null) {
      focus.requestFocus();
      return;
    }
    if (doc != controller.document ||
        controller.selection != selection ||
        doc.toDelta() != snapshot) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Text changed. Select it again before formatting.'),
        ),
      );
      return;
    }
    _apply(
      family ? 'font' : 'size',
      chosen.isEmpty
          ? null
          : family
          ? chosen
          : parsePointSize(chosen),
    );
  }

  @override
  Widget build(BuildContext context) {
    final modifier = Theme.of(context).platform == TargetPlatform.macOS
        ? '⌘'
        : 'Ctrl';
    final pointLabel = summary.points == null
        ? '—'
        : displayPoints(summary.points!);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Tooltip(
          message: 'Font family',
          child: OutlinedButton(
            key: const Key('document-font-family'),
            style: OutlinedButton.styleFrom(
              fixedSize: Size(compact ? 84 : 126, 32),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              foregroundColor: const Color(0xff252b32),
              side: const BorderSide(color: Color(0xffd1d6de)),
              backgroundColor: Colors.white,
              padding: const EdgeInsets.only(left: 8, right: 2),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            onPressed: () => _choose(context, family: true),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    summary.family ?? 'Mixed',
                    semanticsLabel: 'Font family, ${summary.family ?? "mixed"}',
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.normal,
                    ),
                  ),
                ),
                const Icon(Icons.arrow_drop_down, size: 17),
              ],
            ),
          ),
        ),
        const SizedBox(width: 5),
        commandMenu<String>(
          key: const Key('document-font-size'),
          tooltip: 'Font size in points',
          onSelected: (v) {
            if (v == 'custom') {
              _choose(context, family: false);
            } else {
              _apply('size', double.tryParse(v));
            }
          },
          itemBuilder: (_) => [
            const PopupMenuItem(
              value: 'custom',
              key: Key('document-custom-size'),
              child: Text('Enter size…'),
            ),
            const PopupMenuItem(value: 'reset', child: Text('Use style size')),
            const PopupMenuDivider(),
            for (final p in fontPointSteps)
              PopupMenuItem(
                value: p.toString(),
                height: 35,
                key: ValueKey('document-size-${displayPoints(p)}'),
                child: Row(
                  children: [
                    SizedBox(
                      width: 23,
                      child: summary.points == p
                          ? const Icon(Icons.check, size: 16)
                          : null,
                    ),
                    Text('${displayPoints(p)} pt'),
                  ],
                ),
              ),
          ],
          child: Container(
            width: 64,
            height: 32,
            padding: const EdgeInsets.only(left: 7, right: 1),
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border.all(color: const Color(0xffd1d6de)),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Row(
              children: [
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      pointLabel,
                      key: const Key('document-size-label'),
                      semanticsLabel: summary.points == null
                          ? 'Mixed font sizes'
                          : '$pointLabel points',
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
                ),
                const Icon(Icons.arrow_drop_down, size: 17),
              ],
            ),
          ),
        ),
        for (final grow in [true, false])
          commandButton(
            key: Key('document-${grow ? "grow" : "shrink"}-font'),
            tooltip:
                '${grow ? "Grow" : "Shrink"} font ($modifier+Shift+${grow ? "." : ","})',
            icon: Icon(
              grow ? Icons.text_increase : Icons.text_decrease,
              size: 19,
            ),
            visualDensity: VisualDensity.compact,
            onPressed: () {
              adjustFontSize(controller, grow: grow);
              focus.requestFocus();
            },
          ),
      ],
    );
  }
}

class _FontDialog extends StatefulWidget {
  final bool family;
  final String? selected;
  const _FontDialog({required this.family, required this.selected});
  @override
  State<_FontDialog> createState() => _FontDialogState();
}

class _FontDialogState extends State<_FontDialog> {
  late final entry = TextEditingController(text: widget.selected ?? '');
  List<String>? installed;
  bool filtering = false;
  String? error;

  @override
  void initState() {
    super.initState();
    entry.selection = TextSelection(
      baseOffset: 0,
      extentOffset: entry.text.length,
    );
    if (widget.family) {
      installedFontFamilies().then((families) {
        if (mounted && families != null) setState(() => installed = families);
      });
    }
  }

  @override
  void dispose() {
    entry.dispose();
    super.dispose();
  }

  void accept() {
    final value = entry.text.trim();
    if (widget.family) {
      if (value.isEmpty ||
          value.length > 255 ||
          value.contains(RegExp(r'[\x00-\x1F]'))) {
        setState(() => error = 'Enter a font family of 1 to 255 characters.');
        return;
      }
      final canonical = installed
          ?.where((f) => f.toLowerCase() == value.toLowerCase())
          .firstOrNull;
      Navigator.pop(context, canonical ?? value);
    } else {
      if (parsePointSize(value) == null) {
        setState(() => error = 'Use whole or half points from 1 to 1638.');
        return;
      }
      Navigator.pop(context, value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final name = entry.text.trim();
    final search = name.toLowerCase();
    final choices = installed ?? defaultFontFamilies;
    final filtered = filtering
        ? choices.where((f) => f.toLowerCase().contains(search)).toList()
        : choices;
    final missing =
        widget.family &&
        installed != null &&
        search.isNotEmpty &&
        !choices.any((f) => f.toLowerCase() == search);
    return AlertDialog(
      title: Text(widget.family ? 'Font family' : 'Font size'),
      content: SizedBox(
        width: 350,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            draftTextField(
              key: const Key('document-font-entry'),
              controller: entry,
              autofocus: true,
              keyboardType: widget.family
                  ? TextInputType.text
                  : const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: widget.family
                    ? 'Find or enter a font'
                    : 'Size in points',
                helperText: widget.family
                    ? null
                    : 'Whole and half points, from 1 to 1638',
                suffixText: widget.family ? null : 'pt',
                errorText: error,
              ),
              onChanged: (_) => setState(() {
                filtering = true;
                error = null;
              }),
              onSubmitted: (_) => accept(),
            ),
            if (widget.family) ...[
              const SizedBox(height: 10),
              if (missing)
                const Text(
                  'This exact name is not installed. A substitute will appear on this Mac.',
                  style: TextStyle(color: Color(0xff8b4a06), fontSize: 12),
                ),
              const SizedBox(height: 6),
              Text(
                installed == null ? 'Common fonts' : 'Installed fonts',
                style: Theme.of(context).textTheme.labelMedium,
              ),
              Flexible(
                child: SizedBox(
                  height: 255,
                  child: ListView.builder(
                    itemCount: filtered.length,
                    itemBuilder: (context, i) => ListTile(
                      key: ValueKey('document-font-${filtered[i]}'),
                      dense: true,
                      selected: filtered[i].toLowerCase() == search,
                      leading: Text(
                        'Aa',
                        style: TextStyle(fontFamily: filtered[i], fontSize: 19),
                      ),
                      title: Text(filtered[i]),
                      onTap: () => Navigator.pop(context, filtered[i]),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        if (widget.family)
          TextButton(
            onPressed: () => Navigator.pop(context, ''),
            child: const Text('Use style font'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('document-font-apply'),
          onPressed: accept,
          child: const Text('Apply'),
        ),
      ],
    );
  }
}
