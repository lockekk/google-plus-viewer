import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/library.dart';
import '../core/model.dart';
import '../core/model_json.dart';
import '../viewer/viewer_screen.dart';
import 'background.dart';
import 'commands.dart';
import 'dialogs.dart';
import 'dev_harness.dart';
import 'export_dialog.dart' show formatBytes;
import 'import_screen.dart';
import 'keys.dart';
import 'session.dart';
import '../l10n/l10n.dart';
import '../main.dart' show App;
import 'preferences.dart';
import 'settings.dart';

/// Made at top level so the task carries only these strings to the isolate
/// (a closure made in a widget method would carry the widget's state).
Future<Object?> Function(void Function(Object?)) _reindexJob(String root, String id) =>
    (send) => LibraryStore(root).reindex(id, onProgress: (d, t, _) => send('$d / $t'));

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  LibraryStore? library;
  List<ArchiveMeta> archives = [];
  bool dragging = false;
  bool opening = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    AppCommands.instance.unregister(this);
    super.dispose();
  }

  Future<void> _init() async {
    final prefs = await SharedPreferences.getInstance();
    // Developer aid: GP2P_LIBRARY points at another library (e.g. a copy to test deleting on).
    var root = Platform.environment['GP2P_LIBRARY'] ?? prefs.getString('libraryRoot');
    root ??= p.join((await getApplicationSupportDirectory()).path, 'Library');
    library = LibraryStore(root);
    await library!.cleanUp();
    await _refresh();
    _offerPlace();
    DevHarness.instance.handlers['import'] = (a) => _import(a.split('|'));
    DevHarness.instance.handlers['lang'] = (a) => App.setLanguage(a);
    DevHarness.instance.handlers['theme'] = (a) => AppSettings.instance.setThemeMode(ThemeMode.values.firstWhere((m) => m.name == a, orElse: () => ThemeMode.system));
    DevHarness.instance.handlers['prefs'] = (a) {
      final c = DevHarness.instance.navigator.currentContext!;
      if (a == 'close') return Navigator.of(c).maybePop();
      showPreferences(c);
    };
    // Developer aid: GP2P_OPEN=1 opens the newest archive at launch.
    if (Platform.environment['GP2P_OPEN'] == '1' && archives.isNotEmpty && mounted) {
      await _open(archives.first);
      return;
    }
    // Preference: reopen the archive read last.
    final settings = AppSettings.instance;
    final last = archives.where((a) => a.id == settings.lastArchive).firstOrNull;
    if (settings.openLast && last != null && mounted) await _open(last);
  }

  Future<void> _refresh() async {
    final l = await library!.list();
    if (mounted) setState(() => archives = l);
  }

  /// Tells Preferences where the library is, and lets it move it.
  void _offerPlace() {
    LibraryPlace.root = library?.root;
    LibraryPlace.change = _changeLocation;
  }

  Future<void> _changeLocation() async {
    final d = await getDirectoryPath(confirmButtonText: tr.homeUseFolder);
    if (d == null) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('libraryRoot', d);
    library = LibraryStore(d);
    _offerPlace();
    await _refresh();
  }

  Future<void> _pickZips() async {
    final files = await openFiles(acceptedTypeGroups: const [XTypeGroup(label: 'Google Takeout', extensions: ['zip'])]);
    if (files.isEmpty) return;
    await _import(files.map((f) => f.path).toList());
  }

  Future<void> _pickFolder() async {
    final d = await getDirectoryPath(confirmButtonText: tr.homeImportThisFolder);
    if (d != null) await _import([d]);
  }

  Future<void> _import(List<String> paths) async {
    if (library == null || paths.isEmpty) return;
    final meta = await Navigator.of(context).push<ArchiveMeta>(MaterialPageRoute(builder: (_) => ImportScreen(paths: paths, library: library!)));
    await _refresh();
    if (meta != null) await _open(meta);
  }

  Future<void> _open(ArchiveMeta m) async {
    setState(() => opening = true);
    try {
      ArchiveScan scan;
      try {
        scan = await library!.loadIndex(m.id);
      } on IndexVersionException {
        scan = await _reindex(m);
      }
      final session = ArchiveSession(meta: m, scan: scan, library: library!);
      await session.load();
      if (!mounted) return;
      await AppSettings.instance.setLastArchive(m.id);
      // The library can't move while an archive is open from it.
      LibraryPlace.change = null;
      try {
        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ViewerScreen(session: session)));
      } finally {
        _offerPlace();
      }
      session.dispose();
    } on Object catch (e) {
      // The person asked for this: a snackbar would vanish with the reason.
      if (mounted) await errorAlert(context, title: tr.couldNotOpenArchive(m.title), detail: e);
    } finally {
      if (mounted) setState(() => opening = false);
    }
  }

  /// Rebuilds an index made by an older version, with a progress dialog.
  Future<ArchiveScan> _reindex(ArchiveMeta m) async {
    // (fraction or null while unknown, "12 / 340")
    final progress = ValueNotifier<(double?, String)>((null, ''));
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        title: Text(tr.reindexTitle),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: alertWidth),
          child: ValueListenableBuilder(
            valueListenable: progress,
            builder: (_, v, _) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tr.reindexBody(v.$2)),
              const SizedBox(height: 14),
              LinearProgressIndicator(value: v.$1),
            ]),
          ),
        ),
      ),
    );
    final root = library!.root;
    final id = m.id;
    final job = BackgroundJob.start<Object?>(_reindexJob(root, id), (msg) {
      // "done / total": a bar that fills, not one that only moves.
      final parts = '$msg'.split('/').map((x) => int.tryParse(x.trim())).toList();
      final f = parts.length == 2 && parts[0] != null && parts[1] != null && parts[1]! > 0 ? parts[0]! / parts[1]! : null;
      progress.value = (f, '$msg');
    });
    try {
      return await job.result as ArchiveScan;
    } finally {
      if (mounted) Navigator.of(context).pop();
    }
  }

  Future<void> _delete(ArchiveMeta m) async {
    final ok = await confirmAlert(context, title: tr.removeTitle(m.title), body: tr.removeBody(formatBytes(m.bytes)), confirm: tr.remove);
    if (!ok) return;
    await library!.delete(m.id);
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final keys = <KeyHelp>[
      (cmdLabel('O'), tr.homeImportZips),
      (cmdLabel('O', shift: true), tr.homeImportFolderKey),
      (cmdLabel('1'), tr.homeOpenFirst),
      (cmdLabel(','), tr.prefsTitle),
      (cmdLabel('/'), tr.keysThisList),
    ];
    AppCommands.instance.register(this, {
      'importZips': _pickZips,
      'importFolder': _pickFolder,
      'shortcuts': () => showShortcutHelp(context, tr.library, keys),
    });
    final empty = archives.isEmpty;
    return CallbackShortcuts(
      bindings: {
        cmd(LogicalKeyboardKey.keyO): _pickZips,
        cmd(LogicalKeyboardKey.keyO, shift: true): _pickFolder,
        cmd(LogicalKeyboardKey.digit1): () {
          if (archives.isNotEmpty) _open(archives.first);
        },
        cmd(LogicalKeyboardKey.slash): () => showShortcutHelp(context, tr.library, keys),
      },
      child: Focus(autofocus: true, child: Scaffold(
      body: DropTarget(
        onDragEntered: (_) => setState(() => dragging = true),
        onDragExited: (_) => setState(() => dragging = false),
        onDragDone: (d) {
          setState(() => dragging = false);
          _import(d.files.map((f) => f.path).toList());
        },
        child: Stack(children: [
          // One centred column: it reads the same in a small window and on a
          // large display, instead of clinging to the top-left corner.
          Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: ListView(padding: const EdgeInsets.fromLTRB(32, 44, 32, 32), children: [
                _header(empty),
                const SizedBox(height: 28),
                if (empty) _emptyState() else ...[for (final m in archives) ...[_card(m), const SizedBox(height: 12)]],
                if (!empty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(tr.homeDropMore, style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant))),
                const SizedBox(height: 28),
                _libraryFooter(),
              ]),
            ),
          ),
          if (dragging)
            Positioned.fill(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: cs.primary.withValues(alpha: 0.07),
                    border: Border.all(color: cs.primary, width: 2),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Center(child: Text(tr.homeDropToImport, style: t.headlineSmall?.copyWith(color: cs.primary))),
                ),
              ),
            ),
          if (opening) Positioned.fill(child: ColoredBox(color: cs.surface.withValues(alpha: 0.35), child: const Center(child: CircularProgressIndicator()))),
        ]),
      ),
    )),
    );
  }

  /// Title and one line of what this is, with the import buttons below (in the
  /// empty state they are in its own panel instead).
  Widget _header(bool empty) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final title = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(tr.appTitle, style: t.headlineMedium?.copyWith(fontSize: 26, fontWeight: FontWeight.w700)),
      const SizedBox(height: 4),
      Text(tr.homeTagline, style: t.bodyLarge?.copyWith(color: cs.onSurfaceVariant)),
    ]);
    final actions = Row(mainAxisSize: MainAxisSize.min, children: [
      Tooltip(
        message: withKey(tr.homeImportFolderTip, cmdLabel('O', shift: true)),
        child: OutlinedButton.icon(onPressed: _pickFolder, icon: const Icon(Icons.folder_open_outlined, size: 18), label: Text(tr.homeImportFolder)),
      ),
      const SizedBox(width: 8),
      Tooltip(
        message: withKey(tr.homeImportZipsTip, cmdLabel('O')),
        child: FilledButton.icon(onPressed: _pickZips, icon: const Icon(Icons.add, size: 18), label: Text(tr.homeImportZips)),
      ),
      // Language, theme and the rest are in Settings.
      const SizedBox(width: 4),
      const PreferencesButton(),
    ]);
    if (empty) return Row(children: [Expanded(child: title), const PreferencesButton()]);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [title, const SizedBox(height: 16), Align(alignment: Alignment.centerRight, child: actions)]);
  }

  /// No archive yet: say what to do, and give the buttons right here.
  Widget _emptyState() {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 44),
      alignment: Alignment.center,
      decoration: BoxDecoration(border: Border.all(color: cs.outlineVariant, width: 1.5), borderRadius: BorderRadius.circular(16)),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.archive_outlined, size: 44, color: cs.primary),
        const SizedBox(height: 14),
        Text(tr.homeDropHere, style: t.titleMedium, textAlign: TextAlign.center),
        const SizedBox(height: 4),
        Text(tr.homeSeveralParts, style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant), textAlign: TextAlign.center),
        const SizedBox(height: 22),
        Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
          FilledButton.icon(onPressed: _pickZips, icon: const Icon(Icons.add, size: 18), label: Text(tr.homeImportZips)),
          OutlinedButton.icon(onPressed: _pickFolder, icon: const Icon(Icons.folder_open_outlined, size: 18), label: Text(tr.homeImportFolder)),
        ]),
      ]),
    );
  }

  Widget _libraryFooter() {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return Row(children: [
      Icon(Icons.storage_outlined, size: 16, color: cs.onSurfaceVariant),
      const SizedBox(width: 6),
      Expanded(child: Text(tr.homeLibraryAt(library?.root ?? ''), style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant), overflow: TextOverflow.ellipsis)),
      Tooltip(message: tr.homeShowLibraryTip, child: TextButton(onPressed: library == null ? null : () => revealInFiles(library!.root), child: Text(tr.show))),
      Tooltip(message: tr.homeChangeTip, child: TextButton(onPressed: _changeLocation, child: Text(tr.homeChange))),
    ]);
  }

  /// "Imported" (from N zips): this archive is a copy in the library, so it
  /// opens without the original zip files.
  Widget _importedBadge(ArchiveMeta m) {
    final cs = Theme.of(context).colorScheme;
    final n = m.sources.length;
    final d = m.importedAt;
    final when = '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    return Tooltip(
      message: tr.importedTip(when, n),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(color: cs.primaryContainer, borderRadius: BorderRadius.circular(10)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.check_circle, size: 13, color: cs.onPrimaryContainer),
          const SizedBox(width: 4),
          Text(n > 1 ? tr.importedParts(n) : tr.imported, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: cs.onPrimaryContainer)),
        ]),
      ),
    );
  }

  /// One archive: whose it is, its years and size, and where it came from. The
  /// whole row opens it; Open is there for those who look for a button.
  Widget _card(ArchiveMeta m) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    String y(DateTime? d) => d == null ? '' : '${d.year}';
    String day(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    final sources = m.sources.map((s) => p.basename(s['path'] as String)).join(', ');
    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: cs.surfaceContainerLow,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.6))),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _open(m),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 10, 16),
          child: Row(children: [
            CircleAvatar(radius: 22, backgroundColor: cs.primary, child: Text((m.owner ?? 'G').characters.first.toUpperCase(), style: TextStyle(color: cs.onPrimary, fontSize: 17, fontWeight: FontWeight.w600))),
            const SizedBox(width: 16),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Flexible(child: Text(m.title, style: t.titleMedium?.copyWith(fontWeight: FontWeight.w600), maxLines: 1, overflow: TextOverflow.ellipsis)),
                  const SizedBox(width: 8),
                  _importedBadge(m),
                ]),
                const SizedBox(height: 6),
                Text(tr.cardSummary('${y(m.first)} – ${y(m.last)}', m.postCount, m.itemCount), style: t.bodyMedium),
                const SizedBox(height: 2),
                Tooltip(
                  message: m.sources.map((s) => p.basename(s['path'] as String)).join('\n'),
                  child: Text('${tr.cardImported(formatBytes(m.bytes), day(m.importedAt))}  ·  $sources', style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant), maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
              ]),
            ),
            const SizedBox(width: 12),
            FilledButton.tonalIcon(onPressed: () => _open(m), icon: const Icon(Icons.menu_book_outlined, size: 18), label: Text(tr.open)),
            PopupMenuButton<String>(
              tooltip: tr.more,
              onSelected: (v) {
                if (v == 'show') revealInFiles(library!.dirOf(m.id));
                if (v == 'delete') _delete(m);
              },
              itemBuilder: (_) => [
                PopupMenuItem(value: 'show', child: Text(Platform.isMacOS ? tr.showInFinder : Platform.isWindows ? tr.showInExplorer : tr.showInFiles)),
                const PopupMenuDivider(),
                PopupMenuItem(value: 'delete', child: Text(tr.homeRemoveFromLibrary)),
              ],
            ),
          ]),
        ),
      ),
    );
  }
}
