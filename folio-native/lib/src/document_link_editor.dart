import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as q;

import 'core.dart';
import 'document_bookmarks.dart';
import 'document_codec.dart';
import 'document_edit_tracking.dart';
import 'document_links.dart';

/// The same commands edit the body and the private draft in a table or
/// header. A draft can reference an existing bookmark but cannot create a
/// bookmark in the body before the user has applied the draft.
Future<void> editDocumentLink({
  required BuildContext context,
  required q.QuillController editor,
  required FocusNode focus,
  required bool Function() current,
  WorkspaceModel? body,
  Map? bookmarkSource,
}) async {
  if (editor.readOnly) return;
  final original = editor.document;
  final startSelection = editor.selection;
  if (!startSelection.isValid) return;
  final before = original.toDelta();
  final session = body?.documentSession;
  final workspace = body?.workspace['id'];
  void verify() {
    if (!context.mounted ||
        !current() ||
        editor.readOnly ||
        original != editor.document ||
        startSelection != editor.selection ||
        body?.documentSession != session ||
        body?.workspace['id'] != workspace ||
        before != editor.document.toDelta()) {
      throw const FormatException(
        'The selection changed. Select the text and try again.',
      );
    }
  }

  try {
    await body?.flush();
    if (!context.mounted) return;
    verify();
    final revision = body?.revision;
    final document = body?.workspace['document'] as Map? ?? bookmarkSource;
    final places = document == null
        ? <LinkPlace>[]
        : linkPlaces(
            document,
          ).where((p) => body != null || p.bookmark != null).toList();
    final whole = linkRangeAt(before, startSelection.start);
    final range = startSelection.isCollapsed && whole != null
        ? TextSelection(baseOffset: whole.start, extentOffset: whole.end)
        : startSelection;
    final slice = before.slice(range.start, range.end).toList();
    if (slice.any(
      (op) => op.data is! String || (op.data as String).contains('\n'),
    )) {
      throw const FormatException(
        'Select text within one paragraph to link it.',
      );
    }
    final text = slice.map((op) => op.data as String).join();
    final existing = whole != null && range.end <= whole.end;
    final first = existing ? slice.firstOrNull?.attributes : null;
    final href = first?['link'] as String? ?? '';
    if (href.startsWith('#') && !places.any((p) => '#${p.bookmark}' == href)) {
      places.add(LinkPlace(href.substring(1), href.substring(1), 0, 0));
    }
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => DocumentLinkDialog(
        text: text,
        address: href,
        existing: existing,
        tooltip: first?['wordLinkTip'] as String?,
        places: places,
        onApply: (result) async {
          verify();
          if (body?.revision != revision) {
            throw const FormatException(
              'The document changed. Select the text and try again.',
            );
          }
          if (result.remove) {
            editor.compose(removeLinkDelta(range), range, q.ChangeSource.local);
            editor.updateSelection(range, q.ChangeSource.local);
            return;
          }
          final place = result.place;
          final name = place != null && place.bookmark == null
              ? headingBookmarkName(
                  place.label,
                  documentBookmarks(document!).map((b) => b['name'] as String),
                )
              : null;
          final address = name == null ? result.href : '#$name';
          final change = setLinkDelta(
            before,
            range.start,
            range.end,
            result.text,
            address,
            tooltip: result.tooltip,
          );
          final after = before.compose(change);
          final end = TextSelection.collapsed(
            offset: range.start + result.text.length,
          );
          if (name != null) {
            // Keep the dialog modal until the engine accepts both changes.
            // Typing into the underlying controller during a refresh would
            // otherwise risk overwriting newer text.
            await body!.mutate({
              'op': 'document',
              'document': deltaToDocument(
                after,
                attributes: document!['attrs'] as Map?,
              ),
              'textEdits': ?bookmarkDeltaEdits(before, change),
              'linkHeading': {'name': name, 'block': place!.block},
              'workspaceId': workspace,
              'baseRevision': revision,
            }, refreshDocument: true);
            if (!context.mounted ||
                !current() ||
                body.documentSession != session ||
                body.workspace['id'] != workspace) {
              return;
            }
          } else if (after != before) {
            editor.compose(change, end, q.ChangeSource.local);
          }
          editor.updateSelection(end, q.ChangeSource.local);
        },
      ),
    );
  } on Object catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            error is FormatException
                ? error.message
                : 'Could not edit the link. Check the current document.',
          ),
        ),
      );
    }
  } finally {
    if (context.mounted && current() && !editor.readOnly) focus.requestFocus();
  }
}

Map<Type, Action<Intent>> documentLinkActions(
  q.QuillController editor,
  VoidCallback edit,
  ValueChanged<String> follow,
) => {
  FollowLinkIntent: CallbackAction<FollowLinkIntent>(
    onInvoke: (_) {
      final selection = editor.selection;
      if (!selection.isValid) return null;
      final delta = editor.document.toDelta();
      final range = linkRangeAt(delta, selection.start);
      if (range != null && selection.end <= range.end) {
        follow(
          delta.slice(range.start, range.end).first.attributes!['link']
              as String,
        );
      }
      return null;
    },
  ),
  EditLinkIntent: CallbackAction<EditLinkIntent>(
    onInvoke: (_) {
      edit();
      return null;
    },
  ),
};
