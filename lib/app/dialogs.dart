// Shared pieces for the app's alerts and sheets, so each follows the same
// rules (HIG: Alerts, Sheets): a short column of text, specific button verbs,
// Cancel on the leading side and the default action on the trailing side,
// Return for the default and Esc to cancel.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';

/// The text column of an alert: narrow like a Mac alert, not a wide dialog.
const alertWidth = 400.0;

/// A question with [confirm] (a specific verb, never "OK") and Cancel.
/// Returns whether the person confirmed.
///
/// The confirm button is not tinted red: people chose the command
/// ("Remove from library…") themselves, and the destructive style is for an
/// action they didn't deliberately choose (alerts.md › Buttons). No button is
/// the default either (Return does nothing until one is chosen): these
/// questions are about data that can't be brought back, and alerts.md says to
/// leave out the default "to encourage people to read an alert and not just
/// automatically press Return". Esc and Cancel dismiss it.
Future<bool> confirmAlert(BuildContext context, {required String title, required String body, required String confirm}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: ConstrainedBox(constraints: const BoxConstraints(maxWidth: alertWidth), child: Text(body)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr.cancel)),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(confirm)),
      ],
    ),
  );
  return ok == true;
}

/// Says what went wrong, with the system's own message underneath (selectable,
/// so it can be copied into a bug report). The only button is OK: it is
/// purely informational.
Future<void> errorAlert(BuildContext context, {required String title, String? body, Object? detail}) => showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: alertWidth),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (body != null) Text(body),
            if (body != null && detail != null) const SizedBox(height: 10),
            if (detail != null)
              SelectableText('$detail', style: Theme.of(c).textTheme.bodySmall?.copyWith(color: Theme.of(c).colorScheme.onSurfaceVariant)),
          ]),
        ),
        actions: [FilledButton(autofocus: true, onPressed: () => Navigator.pop(c), child: Text(tr.ok))],
      ),
    );

/// The size for a sheet's content that fits the window: [width] × [height] at
/// most, and never taller than the window leaves room for (the window can be
/// as small as 900 × 600).
Size sheetSize(BuildContext context, {required double width, required double height}) {
  final s = MediaQuery.sizeOf(context);
  // 96 / 220: the dialog's own padding, title and button row.
  return Size(math.min(width, s.width - 96), math.min(height, s.height - 220));
}
