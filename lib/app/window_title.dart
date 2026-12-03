// The window's title on macOS: the app's name, or what is open (the archive
// and document), like a document window. Other platforms keep the title they
// have; their windows show the app name from the platform runner.

import 'dart:io';

import 'package:flutter/services.dart';

import '../l10n/l10n.dart';

class WindowTitle {
  WindowTitle._();

  static const _channel = MethodChannel('gp2p/window');
  static final _stack = <Object>[];
  static final _titles = <Object, String>{};

  /// Shows [title] until [pop] is called with the returned token, or another
  /// screen [push]es its own on top. Calling [update] changes it in place.
  static Object push(String title) {
    final token = Object();
    _stack.add(token);
    _titles[token] = title;
    _apply();
    return token;
  }

  static void update(Object token, String title) {
    // A token that was popped must not come back (nothing would remove it).
    if (!_stack.contains(token) || _titles[token] == title) return;
    _titles[token] = title;
    _apply();
  }

  static void pop(Object token) {
    _stack.remove(token);
    _titles.remove(token);
    _apply();
  }

  static void _apply() {
    if (!Platform.isMacOS) return;
    final title = _stack.isEmpty ? tr.appTitle : _titles[_stack.last]!;
    // Scheduled: this can be called while a widget is being built or torn down.
    Future.microtask(() => _channel.invokeMethod<void>('setTitle', title).catchError((_) {}));
  }

  /// Closes the window (File › Close Window, ⌘W).
  static void close() {
    if (Platform.isMacOS) _channel.invokeMethod<void>('close').catchError((_) {});
  }

  /// Back to the app's name (at launch, and after a language change).
  static void reset() => _apply();
}
