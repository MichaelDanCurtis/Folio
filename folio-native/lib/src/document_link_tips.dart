import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as q;

import 'document_links.dart';

/// TextSpan hit testing keeps the popup on actual linked glyphs, including
/// wrapped lines and proofing spans. Blank space in the margin has no link.
class DocumentLinkTips {
  Timer? _timer;
  OverlayEntry? _entry;
  bool _disposed = false;
  Object? _hover;

  void dismiss() {
    _hover = null;
    _timer?.cancel();
    _timer = null;
    _entry?.remove();
    _entry?.dispose();
    _entry = null;
  }

  void dispose() {
    _disposed = true;
    dismiss();
  }

  q.TextSpanBuilder decorate([q.TextSpanBuilder? base]) =>
      (context, node, offset, text, style, recognizer) {
        final span = (base ?? q.defaultSpanBuilder)(
          context,
          node,
          offset,
          text,
          style,
          recognizer,
        );
        final href = node.style.attributes['link']?.value;
        if (span is! TextSpan || href is! String || href.isEmpty) return span;
        final tip = node.style.attributes['wordLinkTip']?.value;
        return decorateLink(context, span, href, tip);
      };

  TextSpan decorateLink(
    BuildContext context,
    TextSpan span,
    String href,
    Object? tip,
  ) {
    final label = tip is String && validLinkTip(tip) ? tip : '';
    final token = Object();
    TextSpan linked(TextSpan source) => DocumentLinkSpan(
      identity: (this, context, href, label),
      source: source,
      text: source.text,
      style: source.style,
      children: source.children
          ?.map((s) => s is TextSpan ? linked(s) : s)
          .toList(),
      onEnter: (event) {
        if (_disposed || event.buttons != 0) return;
        dismiss();
        _hover = token;
        _timer = Timer(const Duration(milliseconds: 420), () {
          if (_disposed ||
              !context.mounted ||
              _hover != token ||
              ModalRoute.of(context)?.isCurrent == false ||
              context
                      .findAncestorStateOfType<q.QuillRawEditorState>()
                      ?.selectionOverlay
                      ?.toolbar !=
                  null) {
            return;
          }
          final overlay = Overlay.maybeOf(context);
          final box = overlay?.context.findRenderObject();
          if (overlay == null || box is! RenderBox || !box.attached) return;
          final point = box.globalToLocal(event.position);
          final modifier = Theme.of(context).platform == TargetPlatform.macOS
              ? 'Command'
              : 'Ctrl';
          final kind = linkKind(href);
          final destination = switch (kind) {
            LinkKind.internal => 'This document • ${href.substring(1)}',
            LinkKind.web || LinkKind.mail => href,
            LinkKind.blocked => 'Unsupported address',
          };
          final hint = kind == LinkKind.blocked
              ? 'This link cannot be opened'
              : '$modifier+click to follow';
          _entry = OverlayEntry(
            builder: (_) => IgnorePointer(
              child: CustomSingleChildLayout(
                delegate: _TipPosition(point),
                child: Material(
                  key: const Key('document-link-tip'),
                  color: const Color(0xff202934),
                  borderRadius: BorderRadius.circular(6),
                  elevation: 4,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: 10,
                      horizontal: 13,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (label.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 5),
                            child: Text(
                              label,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        Text(
                          destination,
                          textDirection: TextDirection.ltr,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            color: Color(0xffd3e7ff),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          hint,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xffbdc6d5),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
          overlay.insert(_entry!);
        });
      },
      onExit: (_) {
        if (_hover == token) dismiss();
      },
    );
    return linked(span);
  }
}

/// Flutter's TextSpan.compareTo skips onEnter and onExit. Without this
/// metadata check a URL or tip edit can leave the previous link's hover
/// callback installed until a later layout or formatting change.
class DocumentLinkSpan extends TextSpan {
  final (DocumentLinkTips, BuildContext, String, String) identity;
  DocumentLinkSpan({
    required this.identity,
    required TextSpan source,
    required super.text,
    required super.style,
    required super.children,
    required super.onEnter,
    required super.onExit,
  }) : super(
         recognizer: source.recognizer,
         mouseCursor: source.mouseCursor,
         locale: source.locale,
         spellOut: source.spellOut,
         semanticsIdentifier: source.semanticsIdentifier,
         semanticsLabel: source.semanticsLabel,
       );

  @override
  RenderComparison compareTo(InlineSpan other) {
    final base = super.compareTo(other);
    return base == RenderComparison.identical &&
            other is DocumentLinkSpan &&
            identity != other.identity
        ? RenderComparison.metadata
        : base;
  }

  DocumentLinkSpan slice(
    String? content,
    TextStyle? style,
    List<InlineSpan>? children,
  ) => DocumentLinkSpan(
    identity: identity,
    source: this,
    text: content,
    style: style,
    children: children,
    onEnter: onEnter,
    onExit: onExit,
  );
}

class _TipPosition extends SingleChildLayoutDelegate {
  final Offset point;
  const _TipPosition(this.point);

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(
        maxWidth: math.min(368, math.max(0, constraints.maxWidth - 24)),
      );

  @override
  Offset getPositionForChild(Size size, Size childSize) => positionDependentBox(
    size: size,
    childSize: childSize,
    target: point,
    preferBelow: true,
    verticalOffset: 24,
    margin: 12,
  );

  @override
  bool shouldRelayout(_TipPosition oldDelegate) => point != oldDelegate.point;
}
