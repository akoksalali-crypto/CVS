import 'dart:io';

import 'package:flutter/services.dart';

/// Bridges Flutter Dart UI with the native Win32 runner tray window lifecycle.
class WindowTrayBridge {
  static const MethodChannel _channel = MethodChannel('cms/window');

  final VoidCallback? onHiddenToTray;
  final VoidCallback? onRestoredFromTray;

  WindowTrayBridge({
    this.onHiddenToTray,
    this.onRestoredFromTray,
  }) {
    if (Platform.isWindows) {
      _channel.setMethodCallHandler(_handleNativeCall);
    }
  }

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    switch (call.method) {
      case 'onHiddenToTray':
        onHiddenToTray?.call();
        return null;
      case 'onRestoredFromTray':
        onRestoredFromTray?.call();
        return null;
      default:
        return null;
    }
  }

  Future<void> hideToTray() async {
    if (!Platform.isWindows) return;
    try {
      await _channel.invokeMethod('hideToTray');
    } catch (_) {}
  }

  Future<void> showFromTray() async {
    if (!Platform.isWindows) return;
    try {
      await _channel.invokeMethod('showFromTray');
    } catch (_) {}
  }

  Future<void> forceClose() async {
    if (!Platform.isWindows) return;
    try {
      await _channel.invokeMethod('forceClose');
    } catch (_) {}
  }

  void dispose() {
    if (Platform.isWindows) {
      _channel.setMethodCallHandler(null);
    }
  }
}
