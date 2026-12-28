// Hyperlinks in documents (W01.14): insert and edit with Ctrl/Cmd+K, remove,
// and follow with Ctrl/Cmd+click. Internal links are `#bookmark`, as in DOCX.
import 'package:dart_quill_delta/dart_quill_delta.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'document_bookmarks.dart';
import 'draft_text_field.dart';

class EditLinkIntent extends Intent {
  const EditLinkIntent();
}

class FollowLinkIntent extends Intent {
  const FollowLinkIntent();
}

const linkShortcuts = <ShortcutActivator, Intent>{
  SingleActivator(LogicalKeyboardKey.enter, alt: true, includeRepeats: false):
      FollowLinkIntent(),
  SingleActivator(
    LogicalKeyboardKey.numpadEnter,
    alt: true,
    includeRepeats: false,
  ): FollowLinkIntent(),
  SingleActivator(LogicalKeyboardKey.keyK, meta: true, includeRepeats: false):
      EditLinkIntent(),
  SingleActivator(
    LogicalKeyboardKey.keyK,
    control: true,
    includeRepeats: false,
  ): EditLinkIntent(),
};

/// Opens a web or mail link in the platform's handler; replaced in tests.
Future<void> Function(Uri) openExternalLink = (uri) async {
  if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
    throw const FormatException('No application could open this link.');
  }
};

enum LinkKind { web, mail, internal, blocked }

final _unsafeLinkText = RegExp(r'[\x00-\x1f\x7F\u202A-\u202E\u2066-\u2069]');
bool validLinkTip(String value) =>
    value.length <= 255 && !_unsafeLinkText.hasMatch(value);

/// Only web, mail and in-document links are followed. Never display or
/// forward embedded credentials or control sequences to a platform handler.
LinkKind linkKind(String href) {
  if (href.isEmpty ||
      href.length > 4096 ||
      _unsafeLinkText.hasMatch(href) ||
      RegExp(r'[\s\\]').hasMatch(href)) {
    return LinkKind.blocked;
  }
  if (href.startsWith('#')) {
    return href.length > 1 ? LinkKind.internal : LinkKind.blocked;
  }
  try {
    final uri = Uri.tryParse(href);
    if (uri == null || uri.userInfo.isNotEmpty) return LinkKind.blocked;
    if (uri.scheme == 'http' || uri.scheme == 'https') {
      return uri.host.isNotEmpty && uri.port <= 65535
          ? LinkKind.web
          : LinkKind.blocked;
    }
    if (uri.scheme == 'mailto' &&
        !uri.hasAuthority &&
        RegExp(r'^[^@/?#\s]+@[^@/?#\s]+$').hasMatch(uri.path) &&
        !RegExp(r'%(00|0a|0d)', caseSensitive: false).hasMatch(href)) {
      return LinkKind.mail;
    }
  } on FormatException {
    return LinkKind.blocked;
  }
  return LinkKind.blocked;
}

String? normalizeLinkAddress(String input) {
  final value = input.trim();
  if (value.isEmpty || value.startsWith('/') || value.contains(RegExp(r'\s'))) {
    return null;
  }
  final String full;
  if (value.startsWith('#')) {
    full = value;
  } else if (RegExp(r'^[^@/:]+@[^@/]+\.[^@/]+$').hasMatch(value)) {
    full = 'mailto:$value';
  } else {
    full = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*:').hasMatch(value)
        ? value
        : 'https://$value';
  }
  return linkKind(full) == LinkKind.blocked ? null : full;
}

Future<void> openDocumentAddress(BuildContext context, String href) async {
  String? message;
  switch (linkKind(href)) {
    case LinkKind.web || LinkKind.mail:
      try {
        await openExternalLink(Uri.parse(href));
      } catch (_) {
        message =
            'Could not open this link. Check the address or the default application.';
      }
    case LinkKind.internal:
      message = 'Close the draft to navigate within the document.';
    case LinkKind.blocked:
      message = 'Folio only follows web, email and in-document links.';
  }
  if (message != null && context.mounted) {
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(message)));
  }
}

/// Prefer the run at the caret, with an end-of-link fallback for editing
/// after its final character. Adjacent links can have the same URL but
/// different ScreenTips. Never merge those into a single edit.
TextRange? linkRangeAt(Delta document, int offset) {
  if (offset < 0) return null;
  final ops = document.toList();
  var at = 0;
  TextRange? previous;
  for (var i = 0; i < ops.length; i++) {
    final end = at + ops[i].length!;
    final href = ops[i].attributes?['link'];
    final tip = ops[i].attributes?['wordLinkTip'];
    if (offset < at) break;
    bool same(int j) =>
        ops[j].attributes?['link'] == href &&
        ops[j].attributes?['wordLinkTip'] == tip;
    if (href is String && offset <= end) {
      var start = at, stop = end;
      for (var j = i - 1; j >= 0 && same(j); j--) {
        start -= ops[j].length!;
      }
      for (var j = i + 1; j < ops.length && same(j); j++) {
        stop += ops[j].length!;
      }
      final range = TextRange(start: start, end: stop);
      if (offset < end) return range;
      previous = range;
    } else if (offset < end) {
      return previous;
    }
    at = end;
  }
  return previous;
}

String? linkAt(Delta document, int offset) {
  final range = linkRangeAt(document, offset);
  if (range == null) return null;
  return document.slice(range.start, range.end).first.attributes?['link'];
}

/// Sets [start]..[end] to [text] linked to [href]. Text that is unchanged
/// keeps its runs; replaced text takes the first run's formatting.
Delta setLinkDelta(
  Delta document,
  int start,
  int end,
  String text,
  String href, {
  String? tooltip,
}) {
  final slice = document.slice(start, end).toList();
  final current = slice.map((op) => op.data is String ? op.data : '').join();
  final change = Delta()..retain(start);
  if (end > start &&
      current == text &&
      slice.every((op) => op.data is String) &&
      !current.contains('\n')) {
    return change
      ..retain(end - start, {'link': href, 'wordLinkTip': tooltip})
      ..trim();
  }
  final attrs = {...?slice.firstOrNull?.attributes, 'link': href}
    ..remove('wordLinkTip');
  if (tooltip != null) attrs['wordLinkTip'] = tooltip;
  if (end > start) change.delete(end - start);
  return change..insert(text, attrs);
}

Delta removeLinkDelta(TextRange range) => Delta()
  ..retain(range.start)
  ..retain(range.end - range.start, {'link': null, 'wordLinkTip': null});

/// A place in this document a link can go to.
class LinkPlace {
  final String label;

  /// An existing bookmark's name, or null for a heading that gets a hidden
  /// bookmark when it is first linked to.
  final String? bookmark;
  final int start, end;
  final bool heading;
  final int? block;
  const LinkPlace(
    this.label,
    this.bookmark,
    this.start,
    this.end, {
    this.heading = false,
    this.block,
  });
}

List<LinkPlace> linkPlaces(Map document) {
  final bookmarks = documentBookmarks(document);
  final index = DocumentBookmarkIndex(document);
  final content = document['content'] as List? ?? [];
  return [
    for (final p in index.paragraphs)
      if (p.path.length == 1 &&
          content[p.path.first]['type'] == 'heading' &&
          p.text.trim().isNotEmpty)
        LinkPlace(
          p.text.trim(),
          bookmarks
              .where((b) => b['start'] == p.start && b['end'] == p.end)
              .map((b) => b['name'] as String)
              .firstOrNull,
          p.start,
          p.end,
          heading: true,
          block: p.path.first,
        ),
    for (final b in bookmarks)
      if (!(b['name'] as String).startsWith('_'))
        LinkPlace(
          b['name'] as String,
          b['name'] as String,
          b['start'] as int,
          b['end'] as int,
        ),
  ];
}

/// Word's hidden bookmark for a heading: `_` and the heading's words.
String headingBookmarkName(String heading, Iterable<String> taken) {
  final used = {for (final t in taken) t.toLowerCase()};
  var base =
      '_${heading.trim().replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '_')}';
  base = base.replaceAll(RegExp(r'_+$'), '');
  if (base.length < 2) base = '_Heading';
  base = String.fromCharCodes(base.runes.take(36));
  var name = base;
  for (var n = 2; used.contains(name.toLowerCase()); n++) {
    final stem = String.fromCharCodes(
      base.runes.take(40 - n.toString().length),
    );
    name = '$stem$n';
  }
  return name;
}

class LinkResult {
  final String text, href;
  final String? tooltip;
  final LinkPlace? place;
  final bool remove;
  const LinkResult(this.text, this.href, {this.place, this.tooltip})
    : remove = false;
  const LinkResult.remove()
    : text = '',
      href = '',
      place = null,
      tooltip = null,
      remove = true;
}

class DocumentLinkDialog extends StatefulWidget {
  final String text, address;
  final String? tooltip;
  final bool existing, textEditable;
  final List<LinkPlace> places;
  final Future<void> Function(LinkResult)? onApply;
  const DocumentLinkDialog({
    required this.text,
    required this.address,
    required this.places,
    this.onApply,
    this.tooltip,
    this.existing = false,
    this.textEditable = true,
    super.key,
  });
  @override
  State<DocumentLinkDialog> createState() => _DocumentLinkDialogState();
}

class _DocumentLinkDialogState extends State<DocumentLinkDialog> {
  late final text = TextEditingController(text: widget.text);
  late final tip = TextEditingController(text: widget.tooltip);
  late final address = TextEditingController(
    text: widget.address.startsWith('#') ? '' : widget.address,
  );
  late bool inDocument = widget.address.startsWith('#');
  late LinkPlace? place = widget.places
      .where((p) => p.bookmark != null && '#${p.bookmark}' == widget.address)
      .firstOrNull;
  String? error, tipError, commitError;
  bool saving = false;

  Future<void> finish(LinkResult result) async {
    if (saving) return;
    final commit = widget.onApply;
    if (commit != null) {
      setState(() {
        saving = true;
        commitError = null;
      });
      try {
        await commit(result);
      } catch (e) {
        if (mounted) {
          setState(() {
            saving = false;
            commitError = e is FormatException
                ? e.message
                : 'Could not apply the link. Check whether the document can be edited.';
          });
        }
        return;
      }
    }
    if (mounted) Navigator.pop(context, commit == null ? result : null);
  }

  @override
  void dispose() {
    text.dispose();
    tip.dispose();
    address.dispose();
    super.dispose();
  }

  void apply() {
    final entered = tip.text.trim();
    if (!validLinkTip(entered) && entered != widget.tooltip) {
      setState(() => tipError = 'Use a single line of up to 255 characters.');
      return;
    }
    final String href;
    if (inDocument) {
      if (place == null) {
        setState(() => error = 'Choose a place in this document.');
        return;
      }
      href = place!.bookmark == null ? '' : '#${place!.bookmark}';
    } else {
      final normalized = normalizeLinkAddress(address.text);
      if (normalized == null) {
        setState(
          () => error =
              'Enter a web address (http or https) or an email address.',
        );
        return;
      }
      if (normalized.startsWith('#') &&
          !widget.places.any(
            (p) =>
                p.bookmark != null &&
                '#${p.bookmark}'.toLowerCase() == normalized.toLowerCase(),
          )) {
        setState(
          () => error =
              'Choose a heading or bookmark under Place in this document.',
        );
        return;
      }
      href = normalized;
    }
    final shown = text.text.isEmpty
        ? (inDocument ? place!.label : address.text.trim())
        : text.text;
    finish(
      LinkResult(
        shown,
        href,
        place: inDocument ? place : null,
        tooltip: entered.isEmpty ? null : entered,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !saving,
    child: CallbackShortcuts(
      bindings: {
        const SingleActivator(
          LogicalKeyboardKey.escape,
          includeRepeats: false,
        ): () {
          if (!saving) Navigator.of(context).pop();
        },
      },
      child: AlertDialog(
        scrollable: true,
        title: Text(widget.existing ? 'Edit hyperlink' : 'Insert hyperlink'),
        content: AbsorbPointer(
          absorbing: saving,
          child: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                draftTextField(
                  key: const Key('link-text'),
                  controller: text,
                  enabled: widget.textEditable,
                  decoration: const InputDecoration(
                    labelText: 'Text to display',
                  ),
                ),
                const SizedBox(height: 12),
                SegmentedButton<bool>(
                  key: const Key('link-kind'),
                  segments: const [
                    ButtonSegment(value: false, label: Text('Web or email')),
                    ButtonSegment(
                      value: true,
                      label: Text('Place in this document'),
                    ),
                  ],
                  selected: {inDocument},
                  onSelectionChanged: (v) => setState(() {
                    inDocument = v.first;
                    error = null;
                  }),
                ),
                const SizedBox(height: 12),
                if (!inDocument)
                  draftTextField(
                    key: const Key('link-address'),
                    controller: address,
                    autofocus: true,
                    decoration: InputDecoration(
                      labelText: 'Address',
                      hintText: 'https://example.com or name@example.com',
                      errorText: error,
                    ),
                    onSubmitted: (_) => apply(),
                  )
                else ...[
                  if (widget.places.isEmpty)
                    const Text(
                      'Add a bookmark in the document before linking to it.',
                    )
                  else
                    SizedBox(
                      height: (MediaQuery.sizeOf(context).height * .22).clamp(
                        105.0,
                        220.0,
                      ),
                      child: ListView(
                        children: [
                          for (final (i, p) in widget.places.indexed)
                            ListTile(
                              key: ValueKey('link-place-$i'),
                              dense: true,
                              leading: Icon(
                                p.heading ? Icons.title : Icons.bookmark_border,
                                size: 18,
                              ),
                              title: Text(
                                p.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              selected: identical(place, p),
                              onTap: () => setState(() {
                                place = p;
                                error = null;
                              }),
                            ),
                        ],
                      ),
                    ),
                  if (error != null)
                    Text(
                      error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                ],
                const SizedBox(height: 14),
                draftTextField(
                  key: const Key('link-tooltip'),
                  controller: tip,
                  decoration: InputDecoration(
                    labelText: 'ScreenTip (optional)',
                    hintText: 'Describe what opens when you follow the link',
                    errorText: tipError,
                  ),
                  onChanged: (_) {
                    if (tipError != null) setState(() => tipError = null);
                  },
                  onSubmitted: (_) => apply(),
                ),
                if (saving) const LinearProgressIndicator(),
                if (commitError != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      commitError!,
                      key: const Key('link-error'),
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          if (widget.existing)
            TextButton(
              key: const Key('link-remove'),
              onPressed: saving
                  ? null
                  : () => finish(const LinkResult.remove()),
              child: const Text('Remove link'),
            ),
          TextButton(
            onPressed: saving ? null : () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('link-apply'),
            onPressed: saving ? null : apply,
            child: const Text('OK'),
          ),
        ],
      ),
    ),
  );
}
