// What the current screen can do, for the menu bar. Each screen registers its
// commands by id while it is on top; the menu bar enables the items whose id
// is registered and greys out the rest (HIG, The menu bar: every command is
// reachable from a menu, and unavailable ones are dimmed, not hidden).

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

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

  // Routes that sit over a screen (dialogs, menus, the lightbox) and the page
  // that is still sliding away: while either is there, the screen underneath
  // must not be commanded from the menu bar (a dialog would open on a dialog,
  // Go > Library would pop the dialog instead of the viewer).
  final _overlays = <Route<dynamic>>{};
  Route<dynamic>? _leaving;

  /// Whether a modal route is up or a screen is still leaving.
  bool get blocked => _overlays.isNotEmpty || _leaving != null;

  /// Whether the screen on top has command [id] and can do it now.
  bool has(String id) => !blocked && _scopes.isNotEmpty && _scopes.values.last.containsKey(id);

  /// Runs command [id] of the screen on top, found at the moment of the click
  /// (so it is never an older registration's closure).
  void invoke(String id) {
    if (has(id)) _scopes.values.last[id]!();
  }

  /// The command [id] of the screen on top, or null when it can't do it now.
  VoidCallback? action(String id) => has(id) ? _scopes.values.last[id] : null;

  bool flag(String id) => _flags.isEmpty ? false : (_flags.values.last[id] ?? false);

  void _setOverlay(Route<dynamic> route, bool on) {
    final changed = on ? _overlays.add(route) : _overlays.remove(route);
    if (changed) _notify();
  }

  // The popped page is still on screen, animating away, until its animation is
  // dismissed; then its screen is disposed and has unregistered.
  void _leave(TransitionRoute<dynamic> route) {
    final a = route.animation;
    if (a == null || a.status == AnimationStatus.dismissed) return;
    _leaving = route;
    void done(AnimationStatus st) {
      if (st != AnimationStatus.dismissed) return;
      a.removeStatusListener(done);
      if (identical(_leaving, route)) _leaving = null;
      _notify();
    }

    a.addStatusListener(done);
    _notify();
  }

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

/// Tells [AppCommands] which routes are over a screen. Give it to
/// MaterialApp.navigatorObservers.
class CommandsObserver extends NavigatorObserver {
  static bool _overlay(Route<dynamic> r) => r is PopupRoute || (r is PageRoute && !r.opaque);

  final _c = AppCommands.instance;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (_overlay(route)) _c._setOverlay(route, true);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _gone(route);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => _gone(route);

  void _gone(Route<dynamic> route) {
    if (_overlay(route)) {
      _c._setOverlay(route, false);
    } else if (route is TransitionRoute) {
      _c._leave(route);
    }
  }
}
