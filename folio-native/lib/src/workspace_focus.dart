import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'format_painter_controls.dart' show painterModifier;

/// F6 stops, in reading order. The ribbon's commands are reached with
/// Down from a tab, and count as part of that stop when leaving with F6.
enum WorkspacePane {
  editor('Document body'),
  ribbon('Ribbon tabs'),
  commands('Ribbon commands'),
  formula('Name box and formula bar'),
  sheets('Worksheet tabs'),
  status('Status bar'),
  task('Task pane'),
  quick('Quick access'),
  navigation('Workspace navigation');

  const WorkspacePane(this.label);
  final String label;
}

/// A marker instead of a nested FocusScope. The editor, its floating menus
/// and the fields keep their normal traversal, history and IME handling.
class WorkspaceRegion extends StatelessWidget {
  final WorkspacePane pane;
  final Widget child;
  const WorkspaceRegion(this.pane, {super.key, required this.child});

  static WorkspacePane? of(FocusNode? node) =>
      node?.context?.findAncestorWidgetOfExactType<WorkspaceRegion>()?.pane;

  static FocusNode? first(FocusScopeNode scope, WorkspacePane pane) {
    // New tabs, changed ranges and inserted contextual commands attach their
    // nodes last. Enter at the start of the visual region even after a rebuild.
    final candidates = scope.traversalDescendants.where(
      (node) => of(node) == pane,
    );
    return _PaneOrder().first(candidates, scope);
  }

  static bool focus(FocusNode? node) {
    if (node?.context == null || !node!.canRequestFocus) return false;
    FocusTraversalPolicy.defaultTraversalRequestFocusCallback(
      node,
      alignment: 0.5,
    );
    return true;
  }

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    explicitChildNodes: true,
    label: pane.label,
    child: FocusTraversalGroup(policy: _PaneOrder(), child: child),
  );
}

class _PaneOrder extends ReadingOrderTraversalPolicy {
  FocusNode? first(Iterable<FocusNode> nodes, FocusNode current) =>
      nodes.isEmpty ? null : sortDescendants(nodes, current).firstOrNull;
}

/// The page and grid provide their own caret or active-cell outline.
class EditorSurfaceFocus extends FocusNode {}

/// A single outline over the route, including menus, dialogs and controls
/// clipped by horizontal scroll views. Never draw over the document or grid.
/// Paint only, so changing focus doesn't rebuild the editor or move its caret.
class WorkspaceFocusRing extends SingleChildRenderObjectWidget {
  const WorkspaceFocusRing({super.key, required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _FocusRing();
}

class _FocusRing extends RenderProxyBox {
  bool _keyboard = false;

  bool _handleKey(KeyEvent event) {
    if (event is KeyDownEvent && !_keyboard) {
      _keyboard = true;
      markNeedsPaint();
    }
    return false;
  }

  @override
  void handleEvent(PointerEvent event, BoxHitTestEntry entry) {
    if (event is PointerDownEvent && _keyboard) {
      _keyboard = false;
      markNeedsPaint();
    }
    super.handleEvent(event, entry);
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    HardwareKeyboard.instance.addHandler(_handleKey);
    FocusManager.instance.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    HardwareKeyboard.instance.removeHandler(_handleKey);
    FocusManager.instance.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    if (!_keyboard) return;
    final node = FocusManager.instance.primaryFocus;
    if (node == null || node is FocusScopeNode || node.skipTraversal) return;
    final element = node.context;
    // A switched tab can detach its primary focus during this frame,
    // before FocusManager publishes the new target. Skip detached renderers.
    if (element is! Element || !element.mounted) return;
    final target = element.renderObject;
    if (target is! RenderBox || !target.attached || !target.hasSize) return;
    if (target.size.isEmpty || node is EditorSurfaceFocus) return;
    final viewports = <RenderBox>[];
    RenderObject? current = target;
    while (current != null && current != this) {
      if (current is RenderBox && current is RenderAbstractViewport) {
        viewports.add(current);
      }
      current = current.parent;
    }
    if (current != this) return;
    Rect bounds(RenderBox box) => MatrixUtils.transformRect(
      box.getTransformTo(this),
      Offset.zero & box.size,
    );
    final rect = bounds(target);
    if (!rect.isFinite || rect.shortestSide < 5) return;
    var clip = Offset.zero & size;
    for (final viewport in viewports) {
      clip = clip.intersect(bounds(viewport));
    }
    if (!clip.overlaps(rect)) return;
    final canvas = context.canvas;
    canvas.save();
    canvas.clipRect(clip.shift(offset));
    final outline = RRect.fromRectAndRadius(
      rect.shift(offset).deflate(1.5),
      const Radius.circular(5),
    );
    final paint = Paint()..style = PaintingStyle.stroke;
    canvas.drawRRect(
      outline,
      paint
        ..color = Colors.white
        ..strokeWidth = 4,
    );
    canvas.drawRRect(
      outline,
      paint
        ..color = const Color(0xff093d87)
        ..strokeWidth = 2,
    );
    canvas.restore();
  }
}

class PaneIntent extends Intent {
  final bool reverse, ribbon;
  const PaneIntent({this.reverse = false, this.ribbon = false});
}

class KeyboardGuideIntent extends Intent {
  const KeyboardGuideIntent();
}

const paneShortcuts = <ShortcutActivator, Intent>{
  SingleActivator(LogicalKeyboardKey.f6, includeRepeats: false): PaneIntent(),
  SingleActivator(LogicalKeyboardKey.f6, shift: true, includeRepeats: false):
      PaneIntent(reverse: true),
  SingleActivator(LogicalKeyboardKey.f10, includeRepeats: false): PaneIntent(
    ribbon: true,
  ),
  SingleActivator(LogicalKeyboardKey.f1, includeRepeats: false):
      KeyboardGuideIntent(),
};

Future<void> showKeyboardGuide(
  BuildContext context, {
  required bool sheet,
}) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    title: const Text('Keyboard shortcuts'),
    scrollable: true,
    content: SizedBox(
      width: 480,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (Theme.of(context).platform == TargetPlatform.macOS)
            const Padding(
              padding: EdgeInsets.only(bottom: 14),
              child: Text(
                'On a Mac, hold Fn if the top row controls sound or brightness.',
              ),
            ),
          for (final (keys, action) in [
            ('F6 / Shift+F6', 'Move to the next or previous area'),
            ('F10', 'Focus the active ribbon tab'),
            ('Left / Right', 'Switch ribbon tabs'),
            ('Down', 'Enter the selected ribbon commands'),
            ('Tab / Shift+Tab', 'Move between controls'),
            ('Enter / Space', 'Activate a button or menu'),
            ('Esc', 'Close a menu or return to the editor'),
            ('Ctrl+F6 / Ctrl+Shift+F6', 'Switch between open files'),
            (
              '$painterModifier+C / V',
              'Copy / apply formatting. Esc finishes.',
            ),
            if (sheet) ...[
              ('Shift+F10', 'Open the selected cell menu'),
              ('F2 / Shift+F2', 'Edit the cell or its note'),
              ('F4', 'Cycle reference locks in a formula'),
              ('F8', 'Toggle extended selection'),
              ('F9', 'Recalculate the workbook'),
            ] else ...[
              ('Shift+F10 / F7', 'Review spelling and grammar'),
              ('Ctrl+Alt+G', 'Go to a print page'),
              ('Ctrl+Shift+G', 'Open Word Count'),
              ('Shift+F3', 'Change text case'),
              (
                Theme.of(context).platform == TargetPlatform.macOS
                    ? '⌘+K / Option+Return'
                    : 'Ctrl+K / Alt+Enter',
                'Edit or follow a hyperlink',
              ),
              (
                Theme.of(context).platform == TargetPlatform.macOS
                    ? '⌘+Shift+. / ,'
                    : 'Ctrl+Shift+. / ,',
                'Grow or shrink text',
              ),
              (
                Theme.of(context).platform == TargetPlatform.macOS
                    ? '⌘+] / ['
                    : 'Ctrl+] / [',
                'Increase or decrease by one point',
              ),
            ],
            ('F1', 'Open this guide'),
          ])
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 3,
                    child: Text(
                      keys,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  Expanded(flex: 5, child: Text(action)),
                ],
              ),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        autofocus: true,
        onPressed: () => Navigator.pop(context),
        child: const Text('Close'),
      ),
    ],
  ),
);

extension WorkspaceArea on Widget {
  WorkspaceRegion inWorkspacePane(WorkspacePane pane) =>
      WorkspaceRegion(pane, child: this);
}
