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
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr.couldNotOpen(e))));
    } finally {
      if (mounted) setState(() => opening = false);
    }
  }

  /// Rebuilds an index made by an older version, with a progress dialog.
  Future<ArchiveScan> _reindex(ArchiveMeta m) async {
    final progress = ValueNotifier<String>(tr.starting);
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        title: Text(tr.reindexTitle),
        content: ValueListenableBuilder(
          valueListenable: progress,
          builder: (_, v, _) => Column(mainAxisSize: MainAxisSize.min, children: [const LinearProgressIndicator(), const SizedBox(height: 10), Text(tr.reindexBody(v))]),
        ),
      ),
    );
    final root = library!.root;
    final id = m.id;
    final job = BackgroundJob.start<Object?>(_reindexJob(root, id), (msg) => progress.value = '$msg');
    try {
      return await job.result as ArchiveScan;
    } finally {
      if (mounted) Navigator.of(context).pop();
    }
  }

  Future<void> _delete(ArchiveMeta m) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(tr.removeTitle(m.title)),
        content: Text(tr.removeBody(formatBytes(m.bytes))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr.cancel)),
          FilledButton(style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700), onPressed: () => Navigator.pop(context, true), child: Text(tr.remove)),
        ],
      ),
    );
    if (ok != true) return;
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
          ListView(padding: const EdgeInsets.fromLTRB(40, 40, 40, 40), children: [
            Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(tr.appTitle, style: t.headlineMedium?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 4),
                  Text(tr.homeTagline, style: t.bodyLarge?.copyWith(color: cs.onSurfaceVariant)),
                ]),
              ),
              _languageMenu(),
              const PreferencesButton(),
              const SizedBox(width: 10),
              Tooltip(
                message: withKey(tr.homeImportFolderTip, cmdLabel('O', shift: true)),
                child: OutlinedButton.icon(onPressed: _pickFolder, icon: const Icon(Icons.folder_open_outlined), label: Text(tr.homeImportFolder)),
              ),
              const SizedBox(width: 10),
              Tooltip(
                message: withKey(tr.homeImportZipsTip, cmdLabel('O')),
                child: FilledButton.icon(onPressed: _pickZips, icon: const Icon(Icons.add), label: Text(tr.homeImportZips)),
              ),
            ]),
            const SizedBox(height: 28),
            if (archives.isEmpty)
              Container(
                height: 280,
                alignment: Alignment.center,
                decoration: BoxDecoration(border: Border.all(color: cs.outlineVariant, width: 1.5), borderRadius: BorderRadius.circular(16)),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.archive_outlined, size: 48, color: cs.primary),
                  const SizedBox(height: 12),
                  Text(tr.homeDropHere, style: t.titleMedium),
                  const SizedBox(height: 4),
                  Text(tr.homeSeveralParts, style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
                ]),
              )
            else
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Wrap(spacing: 16, runSpacing: 16, children: [for (final m in archives) _card(m)]),
                const SizedBox(height: 12),
                Text(tr.homeDropMore, style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
              ]),
            const SizedBox(height: 28),
            Row(children: [
              Icon(Icons.storage_outlined, size: 16, color: cs.onSurfaceVariant),
              const SizedBox(width: 6),
              Expanded(child: Text(tr.homeLibraryAt(library?.root ?? ''), style: t.bodySmall, overflow: TextOverflow.ellipsis)),
              Tooltip(message: tr.homeShowLibraryTip, child: TextButton(onPressed: library == null ? null : () => revealInFiles(library!.root), child: Text(tr.show))),
              Tooltip(message: tr.homeChangeTip, child: TextButton(onPressed: _changeLocation, child: Text(tr.homeChange))),
            ]),
          ]),
          if (dragging)
            Positioned.fill(
              child: Container(
                color: cs.primary.withValues(alpha: 0.08),
                alignment: Alignment.center,
                child: Text(tr.homeDropToImport, style: t.headlineSmall?.copyWith(color: cs.primary)),
              ),
            ),
          if (opening) Positioned.fill(child: ColoredBox(color: cs.surface.withValues(alpha: 0.35), child: const Center(child: CircularProgressIndicator()))),
        ]),
      ),
    )),
    );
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

  /// The language menu (简体中文 by default).
  Widget _languageMenu() => PopupMenuButton<String>(
        tooltip: tr.language,
        initialValue: languageCode,
        onSelected: (c) => App.setLanguage(c),
        itemBuilder: (_) => [for (final e in languages.entries) CheckedPopupMenuItem(value: e.key, checked: e.key == languageCode, child: Text(e.value))],
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(mainAxisSize: MainAxisSize.min, children: [const Icon(Icons.translate, size: 18), const SizedBox(width: 6), Text(languages[languageCode]!)]),
        ),
      );

  Widget _card(ArchiveMeta m) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    String y(DateTime? d) => d == null ? '' : '${d.year}';
    return SizedBox(
      width: 340,
      child: Card(
        elevation: 0,
        color: cs.surfaceContainerLow,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _open(m),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                CircleAvatar(backgroundColor: cs.primary, child: Text((m.owner ?? 'G').characters.first.toUpperCase(), style: const TextStyle(color: Colors.white))),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(m.title, style: t.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 4),
                    _importedBadge(m),
                  ]),
                ),
                PopupMenuButton<String>(
                  tooltip: tr.more,
                  onSelected: (v) {
                    if (v == 'show') revealInFiles(library!.dirOf(m.id));
                    if (v == 'delete') _delete(m);
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(value: 'show', child: Text(Platform.isMacOS ? tr.showInFinder : Platform.isWindows ? tr.showInExplorer : tr.showInFiles)),
                    PopupMenuItem(value: 'delete', child: Text(tr.homeRemoveFromLibrary)),
                  ],
                ),
              ]),
              const SizedBox(height: 14),
              Text(tr.cardSummary('${y(m.first)} – ${y(m.last)}', m.postCount, m.itemCount), style: t.bodyMedium),
              const SizedBox(height: 4),
              Text(tr.cardImported(formatBytes(m.bytes), '${m.importedAt.year}-${m.importedAt.month.toString().padLeft(2, '0')}-${m.importedAt.day.toString().padLeft(2, '0')}'), style: t.bodySmall),
              const SizedBox(height: 4),
              Tooltip(
                message: m.sources.map((s) => p.basename(s['path'] as String)).join('\n'),
                child: Text(m.sources.map((s) => p.basename(s['path'] as String)).join(', '), style: t.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.tonalIcon(onPressed: () => _open(m), icon: const Icon(Icons.menu_book_outlined, size: 18), label: Text(tr.open)),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
