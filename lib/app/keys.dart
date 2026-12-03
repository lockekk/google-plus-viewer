// Keyboard shortcuts shared by every screen: ⌘ on macOS, Ctrl elsewhere,
// shown in tooltips and in the shortcuts help (⌘/).

import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../l10n/l10n.dart';

final bool _mac = Platform.isMacOS;

/// A shortcut with the platform's command key (⌘ or Ctrl).
SingleActivator cmd(LogicalKeyboardKey key, {bool shift = false, bool alt = false}) =>
    SingleActivator(key, meta: _mac, control: !_mac, shift: shift, alt: alt);

/// Back: ⌘[ on macOS; Ctrl+[ and Alt+← (the usual one) on Linux and Windows.
Map<ShortcutActivator, VoidCallback> backKeys(VoidCallback f) => {
      cmd(LogicalKeyboardKey.bracketLeft): f,
      if (!_mac) const SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true): f,
    };

/// Forward: ⌘] on macOS; Ctrl+] and Alt+→ on Linux and Windows.
Map<ShortcutActivator, VoidCallback> forwardKeys(VoidCallback f) => {
      cmd(LogicalKeyboardKey.bracketRight): f,
      if (!_mac) const SingleActivator(LogicalKeyboardKey.arrowRight, alt: true): f,
    };

/// "⌘[" or "Alt+←".
String get backLabel => _mac ? '⌘[' : 'Alt+←';

/// "⌘]" or "Alt+→".
String get forwardLabel => _mac ? '⌘]' : 'Alt+→';

/// Calls [back] / [forward] for the mouse's back and forward side buttons.
class MouseNavButtons extends StatelessWidget {
  const MouseNavButtons({super.key, required this.back, required this.forward, required this.child});
  final VoidCallback back;
  final VoidCallback forward;
  final Widget child;
  @override
  Widget build(BuildContext context) => Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (e) {
          if (e.buttons & kBackMouseButton != 0) back();
          if (e.buttons & kForwardMouseButton != 0) forward();
        },
        child: child,
      );
}

/// Zoom in and out: the = / + key (with or without Shift) and the keypad.
Map<ShortcutActivator, VoidCallback> zoomKeys(VoidCallback zoomIn, VoidCallback zoomOut) => {
      cmd(LogicalKeyboardKey.equal): zoomIn,
      cmd(LogicalKeyboardKey.equal, shift: true): zoomIn,
      cmd(LogicalKeyboardKey.add): zoomIn,
      cmd(LogicalKeyboardKey.add, shift: true): zoomIn,
      cmd(LogicalKeyboardKey.numpadAdd): zoomIn,
      cmd(LogicalKeyboardKey.minus): zoomOut,
      cmd(LogicalKeyboardKey.numpadSubtract): zoomOut,
    };

/// How a [cmd] shortcut is written: "⌥⇧⌘P" or "Ctrl+Alt+Shift+P".
String cmdLabel(String key, {bool shift = false, bool alt = false}) =>
    _mac ? '${alt ? '⌥' : ''}${shift ? '⇧' : ''}⌘$key' : 'Ctrl+${alt ? 'Alt+' : ''}${shift ? 'Shift+' : ''}$key';

/// "Print (⌘P)".
String withKey(String text, String key) => '$text ($key)';

/// One line of the shortcuts help.
typedef KeyHelp = (String keys, String what);

/// Shows every shortcut of the current screen.
Future<void> showShortcutHelp(BuildContext context, String title, List<KeyHelp> keys) => showDialog<void>(
      context: context,
      builder: (c) {
        final t = Theme.of(c).textTheme;
        return AlertDialog(
          title: Text(tr.keyboardShortcuts(title)),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Table(
                columnWidths: const {0: IntrinsicColumnWidth(), 1: FlexColumnWidth()},
                defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                children: [
                  for (final (k, w) in keys)
                    TableRow(children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(0, 4, 18, 4),
                        // One cap per key, so "Home  End" reads as two keys.
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          for (final (i, key) in k.split(RegExp(r'\s{2,}')).indexed) ...[
                            if (i > 0) const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: Theme.of(c).colorScheme.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: Text(key, style: t.bodyMedium!.copyWith(fontWeight: FontWeight.w600)),
                            ),
                          ],
                        ]),
                      ),
                      Text(w, style: t.bodyMedium),
                    ]),
                ],
              ),
            ),
          ),
          actions: [FilledButton(autofocus: true, onPressed: () => Navigator.pop(c), child: Text(tr.done))],
        );
      },
    );

/// An on/off toolbar button: the icon stays the same and is highlighted
/// while the option is on, so it never reads as the opposite.
class ToggleIconButton extends StatelessWidget {
  const ToggleIconButton({super.key, required this.on, required this.icon, required this.tooltip, required this.onPressed});
  final bool on;
  final IconData icon;

  /// What the option is, e.g. "Show comments (⇧⌘C)"; "on"/"off" is added.
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: '$tooltip — ${on ? tr.on : tr.off}',
      isSelected: on,
      onPressed: onPressed,
      style: IconButton.styleFrom(backgroundColor: on ? cs.secondaryContainer : null, foregroundColor: on ? cs.onSecondaryContainer : null),
      icon: Icon(icon),
    );
  }
}
