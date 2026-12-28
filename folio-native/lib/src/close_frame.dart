import 'dart:async';
import 'package:flutter/widgets.dart';

/// Give the input lock and outstanding text changes a frame to settle. A
/// window on another desktop can stop drawing even after requesting a frame.
/// Callers must still drain edits, check for dirty files and persist recovery
/// without assuming that a new widget snapshot was installed.
Future<void> waitForCloseFrame() async {
  final binding = WidgetsBinding.instance;
  if (!binding.framesEnabled) return;
  final suspended = Completer<void>();
  final listener = AppLifecycleListener(
    onStateChange: (_) {
      if (!binding.framesEnabled && !suspended.isCompleted) {
        suspended.complete();
      }
    },
  );
  try {
    await Future.any([binding.endOfFrame, suspended.future]);
  } finally {
    listener.dispose();
  }
}
