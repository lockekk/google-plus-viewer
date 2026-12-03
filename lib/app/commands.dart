// What the current screen can do, for the menu bar. Each screen registers its
// commands by id while it is on top; the menu bar enables the items whose id
// is registered and greys out the rest (HIG, The menu bar: every command is
// reachable from a menu, and unavailable ones are dimmed, not hidden).

import 'dart:async';

import 'package:flutter/foundation.dart';

class AppCommands extends ChangeNotifier {
  AppCommands._();
  static final instance = AppCommands._();

  // Insertion order is stacking order: the last is the screen on top. An owner
  // that registers again keeps its place.
  final _scopes = <Object, Map<String, VoidCallback>>{};
  final _flags = <Object, Map<String, bool>>{};
  bool _pending = false;

  /// Sets what [owner] can do. [flags] are on/off states the menu words
  /// differently ("Hide Sidebar" / "Show Sidebar").
  void register(Object owner, Map<String, VoidCallback> actions, {Map<String, bool> flags = const {}}) {
    final changed = !setEquals(_scopes[owner]?.keys.toSet(), actions.keys.toSet()) || !mapEquals(_flags[owner], flags);
    _scopes[owner] = actions;
    _flags[owner] = flags;
    if (changed) _notify();
  }

  void unregister(Object owner) {
    if (_scopes.remove(owner) == null) return;
    _flags.remove(owner);
    _notify();
  }

  /// The command [id] of the screen on top, or null when it can't do it now.
  VoidCallback? action(String id) => _scopes.isEmpty ? null : _scopes.values.last[id];

  bool flag(String id) => _flags.isEmpty ? false : (_flags.values.last[id] ?? false);

  // Screens register while building: tell the menu bar afterwards.
  void _notify() {
    if (_pending) return;
    _pending = true;
    scheduleMicrotask(() {
      _pending = false;
      notifyListeners();
    });
  }
}
