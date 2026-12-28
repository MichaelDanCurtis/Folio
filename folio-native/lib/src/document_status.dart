import 'command_buttons.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart' as q;

import 'document_codec.dart';
import 'document_page_index.dart';
import 'document_word_count.dart';
import 'draft_text_field.dart';
import 'proofreading_settings.dart';

class GoToPageIntent extends Intent {
  const GoToPageIntent();
}

/// Recalculate print pages only after typing stops. Page information never
/// enters the workspace, Undo stack or save queue.
class DocumentStatus extends StatefulWidget {
  final q.QuillController editor;
  final Object version;
  final bool active, draft;
  final int words, revision;
  final String language;
  final Future<DocumentPageIndex?> Function(Locale? locale) readPages;
  final ValueChanged<String> onLanguage;
  final ValueChanged<bool> onDraft;
  final ValueChanged<int> onPreview, onJump;
  final VoidCallback onCount;
  final Widget zoom;

  const DocumentStatus({
    super.key,
    required this.editor,
    required this.version,
    required this.active,
    required this.draft,
    required this.words,
    required this.revision,
    required this.language,
    required this.readPages,
    required this.onLanguage,
    required this.onDraft,
    required this.onPreview,
    required this.onJump,
    required this.onCount,
    required this.zoom,
  });

  @override
  State<DocumentStatus> createState() => DocumentStatusState();
}

class DocumentStatusState extends State<DocumentStatus> {
  Timer? _timer;
  int _generation = 0;
  DocumentPageIndex? _pages;
  Future<DocumentPageIndex?>? _inFlight;
  Locale? _locale;
  bool _failed = false, _opening = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final locale = Localizations.maybeLocaleOf(context);
    if (_generation == 0 || _locale != locale) {
      _locale = locale;
      _schedule();
    }
  }

  @override
  void didUpdateWidget(DocumentStatus oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active ||
        oldWidget.version != widget.version ||
        oldWidget.editor != widget.editor) {
      _schedule();
    }
  }

  @override
  void dispose() {
    _generation++;
    _timer?.cancel();
    super.dispose();
  }

  void _schedule() {
    _generation++;
    _timer?.cancel();
    _pages = null;
    _inFlight = null;
    _failed = false;
    if (widget.active && !_onDemand) {
      _timer = Timer(
        const Duration(milliseconds: 600),
        () => unawaited(_load()),
      );
    }
  }

  // Avoid stopping a large continuous editor to paginate it in the background.
  bool get _onDemand =>
      widget.editor.document.length > 60000 || widget.words > 10000;

  Future<DocumentPageIndex?> _load() {
    _timer?.cancel();
    if (_pages != null) return Future.value(_pages);
    return _inFlight ??= _read(_generation);
  }

  Future<DocumentPageIndex?> _read(int generation) async {
    DocumentPageIndex? result;
    try {
      result = await widget.readPages(_locale);
    } catch (_) {
      // Explicit preview can explain an unsupported layout or retry the read.
    }
    if (!mounted || generation != _generation || !widget.active) return null;
    setState(() {
      _inFlight = null;
      _pages = result;
      _failed = result == null;
    });
    return result;
  }

  int? get currentPage => _pages?.pageAt(widget.editor.selection.extentOffset);

  Future<void> goToPage() async {
    if (_opening || !widget.active) return;
    _opening = true;
    try {
      final generation = _generation;
      final index = await _load();
      if (!mounted ||
          generation != _generation ||
          !widget.active ||
          ModalRoute.of(context)?.isCurrent == false) {
        return;
      }
      if (index == null || index.length == 0) {
        widget.onPreview(1);
        return;
      }
      final request = await showDialog<({int page, bool preview})>(
        context: context,
        builder: (_) => _PageDialog(index: index, current: currentPage ?? 1),
      );
      if (!mounted || !widget.active || request == null) return;
      if (generation != _generation) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('The document changed. Choose a page again.'),
          ),
        );
        return;
      }
      final offset = index.starts[request.page - 1];
      if (request.preview || offset == null) {
        widget.onPreview(request.page);
      } else {
        widget.onJump(offset);
      }
    } finally {
      _opening = false;
    }
  }

  static const _label = TextStyle(color: Color(0xff465362), fontSize: 11);
  static const _blue = Color(0xff185abd);

  Widget _button(String key, String hint, Widget child, VoidCallback action) =>
      Tooltip(
        message: hint,
        child: Semantics(
          button: true,
          child: InkWell(
            key: Key(key),
            onTap: action,
            focusColor: const Color(0xffc5ddff),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 7),
              child: Center(child: child),
            ),
          ),
        ),
      );

  Widget _view(
    String key,
    String label,
    IconData icon,
    bool selected,
    VoidCallback tap,
  ) => Semantics(
    button: true,
    label: label,
    selected: selected,
    child: Tooltip(
      message: label,
      child: InkWell(
        key: Key(key),
        onTap: tap,
        focusColor: const Color(0xffbad7ff),
        child: Ink(
          width: 32,
          height: 28,
          color: selected ? const Color(0x19185abd) : null,
          child: Icon(icon, size: 17, color: selected ? _blue : _label.color),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, size) => Row(
      children: [
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                ListenableBuilder(
                  listenable: widget.editor,
                  builder: (context, _) {
                    final index = _pages;
                    final page = currentPage;
                    final text = index == null
                        ? (_failed
                              ? 'Retry pages'
                              : _onDemand
                              ? 'Count pages'
                              : 'Page …')
                        : page == null
                        ? '${index.length} pages'
                        : 'Page $page of ${index.length}';
                    final selected = widget.editor.selection;
                    final count = !selected.isValid || selected.isCollapsed
                        ? null
                        : selectedParagraphs(
                            widget.editor.document.toDelta(),
                            selected,
                          );
                    final prefix = count == null
                        ? ''
                        : '${formatCount(countParagraphWords(count))} of ';
                    final label =
                        '$prefix${formatCount(widget.words)} ${widget.words == 1 ? "word" : "words"}';
                    return Row(
                      children: [
                        _button(
                          'status-page',
                          'Go to print page (Ctrl+Alt+G)',
                          Text(
                            index?.converged == false ? '≈ $text' : text,
                            style: _label,
                          ),
                          goToPage,
                        ),
                        _button(
                          'status-word-count',
                          'Body words · Open Word Count for extras (Ctrl+Shift+G)',
                          Text(label, style: _label),
                          widget.onCount,
                        ),
                      ],
                    );
                  },
                ),
                commandMenu<String>(
                  key: const Key('status-language'),
                  tooltip: 'Proofing language for all tabs',
                  initialValue: widget.language,
                  onSelected: widget.onLanguage,
                  itemBuilder: (_) => [
                    const PopupMenuItem<String>(
                      enabled: false,
                      height: 32,
                      child: Text(
                        'Proofing language · All tabs',
                        style: _label,
                      ),
                    ),
                    for (final item in proofreadingLanguages.entries)
                      CheckedPopupMenuItem<String>(
                        key: Key('proofing-${item.key}'),
                        value: item.key,
                        checked: item.key == widget.language,
                        child: Text(item.value),
                      ),
                  ],
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 7),
                    child: Row(
                      children: [
                        const Icon(Icons.spellcheck, size: 15, color: _blue),
                        const SizedBox(width: 4),
                        Text(
                          widget.language,
                          style: _label,
                          semanticsLabel:
                              'Proofing language ${proofreadingLanguages[widget.language]}',
                        ),
                        const Icon(
                          Icons.arrow_drop_down,
                          size: 15,
                          color: Color(0xff465362),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (size.maxWidth >= 770)
          Padding(
            padding: const EdgeInsets.only(right: 18),
            child: Text('Revision ${widget.revision}', style: _label),
          ),
        if (size.maxWidth >= 490) ...[
          _view(
            'status-paper',
            'Continuous page view',
            Icons.description_outlined,
            !widget.draft,
            () => widget.onDraft(false),
          ),
          _view(
            'status-draft',
            'Draft view',
            Icons.subject,
            widget.draft,
            () => widget.onDraft(true),
          ),
          _view(
            'status-preview',
            'Preview print pages',
            Icons.find_in_page_outlined,
            false,
            () => widget.onPreview(currentPage ?? 1),
          ),
          const VerticalDivider(indent: 6, endIndent: 6, width: 22),
        ],
        widget.zoom,
      ],
    ),
  );
}

class _PageDialog extends StatefulWidget {
  final int current;
  final DocumentPageIndex index;
  const _PageDialog({required this.index, required this.current});

  @override
  State<_PageDialog> createState() => _PageDialogState();
}

class _PageDialogState extends State<_PageDialog> {
  late final input = TextEditingController(text: '${widget.current}')
    ..selection = TextSelection(
      baseOffset: 0,
      extentOffset: '${widget.current}'.length,
    );

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final page = int.tryParse(input.text);
    final total = widget.index.length;
    final valid = page != null && page >= 1 && page <= total;
    final previewOnly = valid && widget.index.starts[page - 1] == null;
    void accept(bool preview) {
      if (valid) Navigator.pop(context, (page: page, preview: preview));
    }

    return AlertDialog(
      title: const Text('Go to page'),
      scrollable: true,
      content: SizedBox(
        width: 320,
        child: draftTextField(
          key: const Key('page-number-input'),
          autofocus: true,
          controller: input,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          textInputAction: TextInputAction.go,
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => accept(previewOnly),
          decoration: InputDecoration(
            labelText: 'Print page',
            border: const OutlineInputBorder(),
            errorText: valid ? null : 'Enter a number from 1 to $total.',
            helperMaxLines: 2,
            helperText: previewOnly
                ? 'This page has no separate editing position. Open it in the preview.'
                : 'Page ${widget.current} of $total',
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        if (!previewOnly)
          TextButton(
            key: const Key('page-open-preview'),
            onPressed: valid ? () => accept(true) : null,
            child: const Text('Preview'),
          ),
        FilledButton(
          key: const Key('page-go'),
          onPressed: valid ? () => accept(previewOnly) : null,
          child: Text(previewOnly ? 'Preview' : 'Go to'),
        ),
      ],
    );
  }
}
