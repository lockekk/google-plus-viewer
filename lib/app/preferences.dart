// The Preferences dialog: app-wide settings, open from any screen (the gear
// button, or ⌘, / Ctrl+,). Laid out like MyTube's settings: small coloured
// section headers, segmented choices, compact switches, an About footer.

import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../l10n/l10n.dart';
import 'import_screen.dart' show revealInFiles;
import 'keys.dart';
import '../viewer/media_tiles.dart' show openUrl;
import 'settings.dart';

const _repo = 'https://github.com/lockekk/google-plus-viewer';

/// Where the library is and how to move it, given by the library screen.
class LibraryPlace {
  static String? root;

  /// Moves the library; null while an archive is open (it would be read
  /// from the old place).
  static Future<void> Function()? change;
}

bool _showing = false;

Future<void> showPreferences(BuildContext context) async {
  if (_showing) return;
  _showing = true;
  try {
    await showDialog<void>(context: context, builder: (_) => const PreferencesDialog());
  } finally {
    _showing = false;
  }
}

/// The gear button that opens Preferences, for every screen's toolbar.
class PreferencesButton extends StatelessWidget {
  const PreferencesButton({super.key});
  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: withKey(tr.prefsTitle, cmdLabel(',')),
        onPressed: () => showPreferences(context),
        icon: const Icon(Icons.settings_outlined),
      );
}

class PreferencesDialog extends StatefulWidget {
  const PreferencesDialog({super.key});
  @override
  State<PreferencesDialog> createState() => _PreferencesDialogState();
}

class _PreferencesDialogState extends State<PreferencesDialog> {
  final settings = AppSettings.instance;
  String? _version;

  @override
  void initState() {
    super.initState();
    settings.addListener(_changed);
    PackageInfo.fromPlatform().then((i) {
      if (mounted) setState(() => _version = i.version);
    }, onError: (_) {});
  }

  @override
  void dispose() {
    settings.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  static const _segStyle = ButtonStyle(visualDensity: VisualDensity.compact);

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final root = LibraryPlace.root;
    final change = LibraryPlace.change;
    return Dialog(
      insetPadding: const EdgeInsets.all(32),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 860),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 18, 12, 4),
            child: Row(children: [
              Expanded(child: Text(tr.prefsTitle, style: t.titleLarge)),
              IconButton(tooltip: tr.closeEsc, onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close)),
            ]),
          ),
          Flexible(
            child: ListView(shrinkWrap: true, padding: const EdgeInsets.only(bottom: 16), children: [
              _Section(tr.secAppearance),
              _Label(tr.theme),
              _Pad(SegmentedButton<ThemeMode>(
                showSelectedIcon: false,
                style: _segStyle,
                segments: [
                  ButtonSegment(value: ThemeMode.system, icon: const Icon(Icons.brightness_auto_outlined, size: 16), label: Text(tr.themeSystem)),
                  ButtonSegment(value: ThemeMode.light, icon: const Icon(Icons.light_mode_outlined, size: 16), label: Text(tr.themeLight)),
                  ButtonSegment(value: ThemeMode.dark, icon: const Icon(Icons.dark_mode_outlined, size: 16), label: Text(tr.themeDark)),
                ],
                selected: {settings.themeMode},
                onSelectionChanged: (v) => settings.setThemeMode(v.first),
              )),
              _Note(tr.pagesStayWhite),
              _Label(tr.language),
              _Pad(SegmentedButton<String>(
                showSelectedIcon: false,
                style: _segStyle,
                // Each language in its own words, so it can be found by
                // someone who can't read the one showing.
                segments: [for (final e in languages.entries) ButtonSegment(value: e.key, label: Text(e.value))],
                selected: {languageCode},
                onSelectionChanged: (v) => settings.setLanguage(v.first),
              )),
              _Section(tr.secReading),
              _Label(tr.foldOverLabel),
              _Pad(SegmentedButton<int>(
                showSelectedIcon: false,
                style: _segStyle,
                segments: [for (final n in AppSettings.foldChoices) ButtonSegment(value: n, label: Text(tr.nLines(n)))],
                selected: {settings.foldOver},
                onSelectionChanged: (v) => settings.setFoldOver(v.first),
              )),
              _Note(tr.foldNote(cmdLabel('L', shift: true))),
              _Switch(value: settings.openLast, onChanged: settings.setOpenLast, title: tr.openLast),
              _Section(tr.secStorage),
              ListTile(
                leading: const Icon(Icons.storage_outlined, size: 20),
                title: Text(tr.libraryFolder),
                subtitle: Text(root ?? '', maxLines: 2, overflow: TextOverflow.ellipsis),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  TextButton(onPressed: root == null ? null : () => revealInFiles(root), child: Text(tr.show)),
                  Tooltip(
                    message: change == null ? tr.changeWhenClosed : tr.homeChangeTip,
                    child: TextButton(
                      onPressed: change == null
                          ? null
                          : () async {
                              await change();
                              if (mounted) setState(() {});
                            },
                      child: Text(tr.homeChange),
                    ),
                  ),
                ]),
              ),
              _Section(tr.secAbout),
              ListTile(
                leading: const Icon(Icons.info_outline, size: 20),
                title: Text(tr.appTitle),
                subtitle: Text(_version == null ? '—' : tr.versionLabel(_version!)),
              ),
              ListTile(
                leading: const Icon(Icons.code, size: 20),
                title: Text(tr.sourceCode),
                subtitle: const Text(_repo),
                trailing: const Icon(Icons.open_in_new, size: 16),
                onTap: () => openUrl(_repo),
              ),
              ListTile(
                leading: const Icon(Icons.keyboard_outlined, size: 20),
                title: Text(tr.shortcutsHint(cmdLabel('/'))),
                textColor: cs.onSurfaceVariant,
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section(this.title);
  final String title;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 18, 24, 4),
        child: Text(
          title.toUpperCase(),
          style: Theme.of(context).textTheme.labelSmall?.copyWith(letterSpacing: 1.0, fontWeight: FontWeight.w700, color: Theme.of(context).colorScheme.primary),
        ),
      );
}

class _Label extends StatelessWidget {
  const _Label(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 6),
        child: Text(text, style: Theme.of(context).textTheme.bodyLarge),
      );
}

class _Note extends StatelessWidget {
  const _Note(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 2, 24, 4),
        child: Text(text, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
      );
}

class _Pad extends StatelessWidget {
  const _Pad(this.child);
  final Widget child;
  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.fromLTRB(24, 0, 24, 4), child: Align(alignment: Alignment.centerLeft, child: child));
}

/// A settings row with a switch; the whole row toggles. Scaled down like
/// MyTube's, so a list of them doesn't look heavy.
class _Switch extends StatelessWidget {
  const _Switch({required this.value, required this.onChanged, required this.title});
  final bool value;
  final ValueChanged<bool> onChanged;
  final String title;
  @override
  Widget build(BuildContext context) => ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 24),
        title: Text(title),
        onTap: () => onChanged(!value),
        trailing: Transform.scale(scale: 0.8, child: Switch(value: value, onChanged: onChanged, materialTapTargetSize: MaterialTapTargetSize.shrinkWrap)),
      );
}
