import 'package:flutter/material.dart';

/// AppKit does not expose a Material icon's tooltip as the button's name.
/// Keep one source of text for the hover tooltip and the actionable node.
IconButton commandButton({
  Key? key,
  required String tooltip,
  required Widget icon,
  required VoidCallback? onPressed,
  bool? isSelected,
  Widget? selectedIcon,
  EdgeInsetsGeometry? padding,
  VisualDensity? visualDensity,
  BoxConstraints? constraints,
  double? iconSize,
  ButtonStyle? style,
}) => IconButton(
  key: key,
  tooltip: tooltip,
  onPressed: onPressed,
  isSelected: isSelected,
  icon: Semantics(label: tooltip, child: icon),
  selectedIcon: selectedIcon == null
      ? null
      : Semantics(label: tooltip, child: selectedIcon),
  padding: padding,
  visualDensity: visualDensity,
  constraints: constraints,
  iconSize: iconSize,
  style: style,
);

PopupMenuButton<T> commandMenu<T>({
  Key? key,
  required String tooltip,
  required PopupMenuItemBuilder<T> itemBuilder,
  required PopupMenuItemSelected<T>? onSelected,
  Widget? icon,
  Widget? child,
  bool enabled = true,
  T? initialValue,
  EdgeInsetsGeometry padding = const EdgeInsets.all(8),
  ButtonStyle? style,
  BoxConstraints? constraints,
}) {
  assert((child == null) != (icon == null));
  return PopupMenuButton<T>(
    key: key,
    tooltip: tooltip,
    enabled: enabled,
    itemBuilder: itemBuilder,
    onSelected: onSelected,
    initialValue: initialValue,
    padding: padding,
    style: style,
    constraints: constraints,
    icon: icon == null ? null : Semantics(label: tooltip, child: icon),
    child: child == null ? null : Semantics(button: true, child: child),
  );
}
