import 'dart:async';
import 'package:dart_quill_delta/dart_quill_delta.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart' as q;
import 'document_bookmarks.dart';
import 'document_codec.dart';
import 'document_edit_tracking.dart';
import 'document_link_tips.dart';
import 'proofreading.dart';

/// Apply one checked edit synchronously, so the next keystroke or Apply
/// observes the corrected rich text. The outer editor owns its history.
void applyLocalCorrection(
  ProofreadingController proof,
  WritingIssue issue,
  String replacement,
) {
  final editor = proof.editor;
  if (editor.readOnly || !proof.includes(issue, replacement: replacement)) {
    throw StateError('The passage changed. Wait for the new writing check.');
  }
  final before = deltaToDocument(editor.document.toDelta());
  final document = applyWritingEdits(editor, [
    {
      'start': issue.start,
      'end': issue.end,
      'expectedText': issue.text,
      'replacement': replacement,
    },
  ]);
  final journal = checkedTextEdits(
    before,
    document,
    bookmarkEditorEdits(before, [
      {'start': issue.start, 'end': issue.end, 'text': replacement},
    ]),
  );
  if (journal == null) {
    throw StateError('The document changed. Review the passage and try again.');
  }
  final end = issue.start + replacement.length;
  final fragment = documentToDelta(document).slice(issue.start, end);
  final edit = (Delta()..retain(issue.start)).concat(fragment)
    ..delete(issue.end - issue.start);
  final caret = TextSelection.collapsed(offset: end);
  // A rapid correction must not merge with adjacent typing in draft Undo.
  editor.document.history.lastRecorded = 0;
  try {
    DocumentEditCapture.apply(editor, journal, () {
      editor.compose(edit, caret, q.ChangeSource.local);
      editor.updateSelection(caret, q.ChangeSource.local);
    });
  } finally {
    editor.document.history.lastRecorded = 0;
  }
}

class ShowCorrections extends Intent {
  const ShowCorrections({this.findNext = false});
  final bool findNext;
}

const correctionShortcuts = <ShortcutActivator, Intent>{
  SingleActivator(LogicalKeyboardKey.f7, includeRepeats: false):
      ShowCorrections(findNext: true),
  SingleActivator(LogicalKeyboardKey.f10, shift: true, includeRepeats: false):
      ShowCorrections(),
};

Future<int?> correctionMenu(
  BuildContext context,
  WritingIssue issue,
  Offset anchor,
  RenderBox overlay, {
  required bool allowLearn,
  required bool allowReview,
}) {
  return showMenu<int>(
    context: context,
    popUpAnimationStyle: AnimationStyle.noAnimation,
    requestFocus: true,
    semanticLabel: 'Corrections for ${issue.text}',
    position: RelativeRect.fromRect(
      anchor & Size.zero,
      Offset.zero & overlay.size,
    ),
    items: [
      PopupMenuItem<int>(
        enabled: false,
        child: Text(
          issue.text,
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
      ),
      for (final (i, suggestion) in issue.suggestions.indexed)
        PopupMenuItem<int>(
          key: Key('keyboard-correction-$i'),
          value: i,
          child: Text(
            suggestion.isEmpty ? 'Remove ${issue.text}' : suggestion,
            semanticsLabel: suggestion.isEmpty
                ? 'Remove ${issue.text}'
                : 'Replace ${issue.text} with $suggestion',
          ),
        ),
      const PopupMenuDivider(),
      const PopupMenuItem<int>(value: -1, child: Text('Ignore once')),
      if (issue.category == 'spelling' && allowLearn)
        const PopupMenuItem<int>(value: -2, child: Text('Add to dictionary')),
      if (allowReview)
        const PopupMenuItem<int>(value: -3, child: Text('Spelling & grammar')),
    ],
  );
}

List<ContextMenuButtonItem> correctionButtons(
  q.QuillRawEditorState raw,
  ProofreadingController proofreading, {
  required void Function(WritingIssue, String) onFix,
  ValueChanged<WritingIssue>? onLearn,
}) {
  final issue = proofreading.editor.readOnly
      ? null
      : proofreading.atSelection(proofreading.editor.selection);
  return <ContextMenuButtonItem>[
    if (issue != null) ...[
      for (final replacement in issue.suggestions.take(4))
        ContextMenuButtonItem(
          label: replacement.isEmpty ? 'Remove ${issue.text}' : replacement,
          onPressed: () {
            raw.hideToolbar();
            onFix(issue, replacement);
          },
        ),
      ContextMenuButtonItem(
        label: 'Ignore once',
        onPressed: () {
          raw.hideToolbar();
          if (proofreading.includes(issue)) {
            proofreading.ignore(issue);
          }
        },
      ),
      if (issue.category == 'spelling' && onLearn != null)
        ContextMenuButtonItem(
          label: 'Add to dictionary',
          onPressed: () {
            raw.hideToolbar();
            onLearn(issue);
          },
        ),
    ],
  ];
}

Widget writingToolbar(
  BuildContext context,
  q.QuillRawEditorState raw,
  List<ContextMenuButtonItem> suggestions,
  List<ContextMenuButtonItem> actions,
) {
  return AdaptiveTextSelectionToolbar(
    anchors: raw.contextMenuAnchors,
    children: [
      // Quill dismisses its overlay on a desktop outside pointer-down.
      // Its menu buttons must belong to the same tap region as the editor
      // so mouse-up can activate the suggestion before the menu is removed.
      for (final button in AdaptiveTextSelectionToolbar.getAdaptiveButtons(
        context,
        suggestions,
      ))
        TextFieldTapRegion(child: button),
      if (suggestions.isNotEmpty)
        const TextFieldTapRegion(
          child: Divider(
            key: Key('proofreading-menu-divider'),
            height: 13,
            thickness: 1,
            indent: 4,
            endIndent: 4,
            color: Color(0xffc5cbd3),
          ),
        ),
      for (final button in AdaptiveTextSelectionToolbar.getAdaptiveButtons(
        context,
        actions,
      ))
        TextFieldTapRegion(child: button),
    ],
  );
}

/// A table cell, header or footer has a temporary Quill controller. Only
/// settings and the local checker are shared. Pending issues, Ignore once,
/// selections and Undo belong to this draft until the outer dialog applies it.
class ProofreadDraft extends StatefulWidget {
  const ProofreadDraft({
    super.key,
    required this.layout,
    required this.editorKey,
    required this.controller,
    required this.focusNode,
    required this.scrollController,
    required this.config,
    required this.tips,
    required this.source,
  });

  final Widget Function(Widget editor, Widget? status) layout;
  final Key editorKey;
  final q.QuillController controller;
  final FocusNode focusNode;
  final ScrollController scrollController;
  final q.QuillEditorConfig config;
  final DocumentLinkTips tips;
  final ProofreadingController? source;

  @override
  State<ProofreadDraft> createState() => _ProofreadDraftState();
}

class _ProofreadDraftState extends State<ProofreadDraft> {
  late GlobalKey<q.EditorState> _key;
  ProofreadingController? _proof;
  bool _opening = false;
  String? _notice;
  String? _learned;

  @override
  void initState() {
    super.initState();
    _attach();
  }

  @override
  void didUpdateWidget(ProofreadDraft oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.source != oldWidget.source ||
        widget.controller != oldWidget.controller) {
      _proof?.dispose();
      _attach();
    }
  }

  void _attach() {
    // Keep the table viewport mounted while changing cells, but retire
    // every check, menu and editor key that belonged to the previous draft.
    _key = GlobalKey<q.EditorState>();
    _opening = false;
    _notice = _learned = null;
    final source = widget.source;
    _proof = source == null
        ? null
        : ProofreadingController(
            widget.controller,
            check: source.check,
            sharedSettings: source.settings,
          );
  }

  @override
  void dispose() {
    _proof?.dispose();
    super.dispose();
  }

  bool _active(ProofreadingController proof) =>
      mounted &&
      _proof == proof &&
      !widget.controller.readOnly &&
      (ModalRoute.of(context)?.isCurrent ?? true);

  void _message(String text, {String? learned}) {
    if (!mounted) return;
    setState(() {
      _notice = text;
      _learned = learned;
    });
  }

  Future<void> _forget(ProofreadingController proof, String word) async {
    if (!_active(proof)) return;
    setState(() => _learned = null);
    try {
      await proof.forget(word);
      if (_active(proof)) {
        setState(() => _notice = null);
        widget.focusNode.requestFocus();
      }
    } catch (error) {
      if (_active(proof)) _message('Could not update your dictionary. $error');
    }
  }

  void _fix(ProofreadingController proof, WritingIssue issue, String value) {
    if (!_active(proof)) return;
    try {
      applyLocalCorrection(proof, issue, value);
      widget.focusNode.requestFocus();
    } on StateError catch (e) {
      _message(e.message);
    }
  }

  Future<void> _learn(ProofreadingController proof, WritingIssue issue) async {
    if (!_active(proof) ||
        !proof.includes(issue) ||
        issue.category != 'spelling') {
      return;
    }
    try {
      await proof.learn(issue.text);
      if (_active(proof)) {
        _message(
          'Added “${issue.text}” to your dictionary.',
          learned: issue.text,
        );
      }
    } catch (e) {
      if (_active(proof)) _message('Could not update your dictionary. $e');
    }
  }

  Future<void> _show({bool findNext = false, bool fromButton = false}) async {
    final proof = _proof;
    if (proof == null || !_active(proof) || _opening) return;
    _opening = true;
    try {
      final editor = proof.editor;
      final selection = editor.selection;
      if (fromButton) {
        widget.focusNode.requestFocus();
        await WidgetsBinding.instance.endOfFrame;
        if (!_active(proof)) return;
      }
      if (!proof.isCurrent() || proof.busy) await proof.checkNow();
      if (!mounted ||
          !_active(proof) ||
          !widget.focusNode.hasFocus ||
          selection != editor.selection) {
        return;
      }
      final here = proof.atSelection(selection, includeEnd: true);
      // F7 can find a marked word anywhere in a draft. Shift+F10 only
      // offers corrections for the selected word or caret.
      final issue =
          (fromButton ? null : here) ??
          (findNext
              ? proof.issues
                        .where((i) => i.start >= selection.end)
                        .firstOrNull ??
                    proof.issues.firstOrNull
              : null);
      final raw = _key.currentState;
      if (raw == null) return;
      if (issue == null) {
        _message(
          proof.error ??
              (!proof.enabled
                  ? 'Turn on spelling in the Writing panel to check this passage.'
                  : proof.partial
                  ? 'Only part of this passage was checked.'
                  : findNext
                  ? 'No suggestions in this draft.'
                  : 'No suggestions at the cursor.'),
        );
        return;
      }
      if (here != issue) {
        final target = TextSelection(
          baseOffset: issue.start,
          extentOffset: issue.end,
        );
        editor.updateSelection(target, q.ChangeSource.local);
        raw.bringIntoView(target.base);
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted ||
            !_active(proof) ||
            !widget.focusNode.hasFocus ||
            !proof.includes(issue) ||
            editor.selection != target ||
            raw != _key.currentState) {
          return;
        }
      }
      final render = raw.renderEditor;
      final rect = render.getLocalRectForCaret(
        TextPosition(offset: issue.start),
      );
      final overlay =
          Overlay.of(context).context.findRenderObject()! as RenderBox;
      final anchor = render.localToGlobal(rect.bottomLeft, ancestor: overlay);
      final index = await correctionMenu(
        context,
        issue,
        anchor,
        overlay,
        allowLearn: true,
        allowReview: false,
      );
      if (!_active(proof)) return;
      if (widget.focusNode.canRequestFocus) widget.focusNode.requestFocus();
      if (index == null || !proof.includes(issue)) return;
      switch (index) {
        case -1:
          proof.ignore(issue);
        case -2:
          await _learn(proof, issue);
        default:
          _fix(proof, issue, issue.suggestions[index]);
      }
    } finally {
      if (_proof == proof) _opening = false;
    }
  }

  Widget _contextMenu(
    BuildContext context,
    q.QuillRawEditorState raw,
    ProofreadingController proof,
  ) {
    if (!_active(proof)) return const SizedBox.shrink();
    final selection = proof.editor.selection;
    final actions = raw.contextMenuButtonItems.where((item) {
      if (selection.isValid && !selection.isCollapsed) return true;
      return item.type != ContextMenuButtonType.copy &&
          item.type != ContextMenuButtonType.cut;
    }).toList();
    return writingToolbar(
      context,
      raw,
      correctionButtons(
        raw,
        proof,
        onFix: (issue, text) => _fix(proof, issue, text),
        onLearn: (issue) => _learn(proof, issue),
      ),
      actions,
    );
  }

  Widget _status(ProofreadingController proof) {
    final learned = _learned;
    final notice = _notice;
    if (notice != null) {
      return Row(
        children: [
          Expanded(
            child: Semantics(
              liveRegion: true,
              child: Tooltip(
                message: notice,
                child: Text(
                  notice,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ),
          if (learned != null)
            TextButton(
              key: const Key('draft-word-undo'),
              onPressed: () => _forget(proof, learned),
              child: const Text('Undo'),
            ),
          IconButton(
            tooltip: 'Dismiss',
            onPressed: () => setState(() => _notice = _learned = null),
            icon: const Icon(Icons.close, size: 16),
          ),
        ],
      );
    }
    final count = proof.issues.length;
    final label =
        proof.error ??
        (!proof.enabled
            ? 'Spelling is off'
            : proof.busy
            ? 'Checking…'
            : proof.partial
            ? 'Partial check · $count'
            : count == 1
            ? '1 suggestion'
            : '$count suggestions');
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 330;
        return Row(
          children: [
            Expanded(
              child: Tooltip(
                message: label,
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            if (proof.enabled && compact)
              IconButton(
                key: const Key('draft-next-issue'),
                tooltip: 'Next suggestion (F7)',
                onPressed: widget.controller.readOnly
                    ? null
                    : () => _show(findNext: true, fromButton: true),
                icon: const Icon(Icons.spellcheck, size: 18),
              ),
            if (proof.enabled && !compact)
              Tooltip(
                message: 'Next suggestion (F7)',
                child: TextButton.icon(
                  key: const Key('draft-next-issue'),
                  onPressed: widget.controller.readOnly
                      ? null
                      : () => _show(findNext: true, fromButton: true),
                  icon: const Icon(Icons.spellcheck, size: 16),
                  label: const Text('Next suggestion'),
                ),
              ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final proof = _proof;
    Widget editor(q.QuillEditorConfig config) => q.QuillEditor.basic(
      key: widget.editorKey,
      controller: widget.controller,
      focusNode: widget.focusNode,
      scrollController: widget.scrollController,
      config: config,
    );
    if (proof == null) return widget.layout(editor(widget.config), null);
    return widget.layout(
      ListenableBuilder(
        listenable: proof,
        builder: (context, _) => editor(
          widget.config.copyWith(
            editorKey: _key,
            textSpanBuilder: widget.tips.decorate(proof.spanBuilder),
            contextMenuBuilder: (context, raw) =>
                _contextMenu(context, raw, proof),
            customShortcuts: {
              ...?widget.config.customShortcuts,
              ...correctionShortcuts,
            },
            customActions: {
              ...?widget.config.customActions,
              ShowCorrections: CallbackAction<ShowCorrections>(
                onInvoke: (intent) {
                  unawaited(_show(findNext: intent.findNext));
                  return null;
                },
              ),
            },
          ),
        ),
      ),
      ListenableBuilder(
        listenable: proof,
        builder: (context, _) => DefaultTextStyle.merge(
          key: const Key('draft-proof-status'),
          style: Theme.of(context).textTheme.bodySmall,
          child: _status(proof),
        ),
      ),
    );
  }
}
