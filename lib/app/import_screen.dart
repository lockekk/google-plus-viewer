import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../core/library.dart';
import '../core/model.dart';
import '../core/scanner.dart';
import '../core/sources.dart';
import 'background.dart';
import 'export_dialog.dart' show formatBytes;
import '../l10n/l10n.dart';

enum _Step { analyzing, preview, importing, failed }

/// Analyze → preview → confirm → copy into the library.
class ImportScreen extends StatefulWidget {
  const ImportScreen({super.key, required this.paths, required this.library});
  final List<String> paths;
  final LibraryStore library;
  @override
  State<ImportScreen> createState() => _ImportScreenState();
}

class _ImportScreenState extends State<ImportScreen> {
  _Step step = _Step.analyzing;
  String message = tr.impOpening;
  double fraction = 0;
  ArchiveScan? scan;
  int? free;
  int needed = 0;
  String? error;
  BackgroundJob<Object?>? job;

  @override
  void initState() {
    super.initState();
    _analyze();
  }

  @override
  void dispose() {
    job?.cancel();
    super.dispose();
  }

  Future<void> _analyze() async {
    final paths = widget.paths;
    final j = BackgroundJob.start<Object?>(scanJob(paths), (m) {
      final l = m as List;
      if (!mounted) return;
      setState(() {
        fraction = (l[0] as int) / (l[1] as int).clamp(1, 1 << 30);
        message = l[2] as String;
      });
    });
    job = j;
    try {
      final r = await j.result as ArchiveScan;
      needed = r.totalBytes;
      free = await freeSpace(widget.library.root);
      if (!mounted) return;
      setState(() {
        scan = r;
        step = _Step.preview;
      });
    } on Object catch (e) {
      if (isCancelled(e) || !mounted) return;
      setState(() {
        error = '$e';
        step = _Step.failed;
      });
    }
  }

  Future<void> _import() async {
    setState(() {
      step = _Step.importing;
      fraction = 0;
      message = tr.impCopying;
    });
    final paths = widget.paths;
    final root = widget.library.root;
    final s = scan!;
    final j = BackgroundJob.start<Object?>(importJob(paths, root, s), (m) {
      final l = m as List;
      if (!mounted) return;
      setState(() {
        fraction = (l[0] as int) / (l[1] as int).clamp(1, 1 << 30);
        message = l[2] as String;
      });
    });
    job = j;
    try {
      final r = await j.result as List;
      final meta = ArchiveMeta.fromJson((r[0] as Map).cast<String, Object?>());
      if (mounted) Navigator.of(context).pop(meta);
    } on Object catch (e) {
      if (isCancelled(e)) {
        await widget.library.cleanUp();
        return;
      }
      if (!mounted) return;
      setState(() {
        error = '$e';
        step = _Step.failed;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr.impTitle)),
      body: switch (step) {
        _Step.analyzing => _progress(tr.impLookingInside(widget.paths.map(p.basename).join(', ')), tr.impNothingCopied(message), () async {
            await job?.cancel();
            if (context.mounted) Navigator.of(context).pop();
          }),
        _Step.importing => _progress(tr.impCopyingInto, '${(fraction * 100).toStringAsFixed(0)}% · $message', () async {
            await job?.cancel();
            await widget.library.cleanUp();
            if (context.mounted) Navigator.of(context).pop();
          }),
        _Step.failed => Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.error_outline, size: 40),
                const SizedBox(height: 12),
                Text(tr.impCouldNotRead, style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                Text('$error', textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
                const SizedBox(height: 20),
                FilledButton.tonal(onPressed: () => Navigator.of(context).pop(), child: Text(tr.impBackToLibrary)),
              ]),
            ),
          ),
        _Step.preview => _preview(),
      },
    );
  }

  Widget _progress(String title, String sub, VoidCallback onCancel) => Center(
        child: SizedBox(
          width: 460,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(title, style: Theme.of(context).textTheme.titleLarge, textAlign: TextAlign.center),
            const SizedBox(height: 20),
            LinearProgressIndicator(value: fraction == 0 ? null : fraction),
            const SizedBox(height: 12),
            Text(sub, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 24),
            TextButton(onPressed: onCancel, child: Text(tr.cancel)),
          ]),
        ),
      );

  Widget _preview() {
    final s = scan!;
    final t = Theme.of(context).textTheme;
    final bySection = <Section, int>{};
    final byYear = <int, int>{};
    final types = <String, int>{};
    for (final i in s.items) {
      bySection[i.section] = (bySection[i.section] ?? 0) + 1;
      if (i is PostItem) {
        if (i.date != null) byYear[i.date!.year] = (byYear[i.date!.year] ?? 0) + 1;
        types[i.type] = (types[i.type] ?? 0) + 1;
      }
    }
    final years = byYear.keys.toList()..sort();
    final maxY = byYear.values.fold(1, (a, b) => a > b ? a : b);
    final enough = free == null || free! > needed * 1.05;
    final posts = s.items.whereType<PostItem>().toList();
    final samples = posts.length <= 4 ? posts : [posts[posts.length ~/ 5], posts[posts.length ~/ 2], posts[posts.length * 4 ~/ 5], posts.last];
    final list = ListView(padding: const EdgeInsets.all(28), children: [
      Text(s.ownerName == null ? tr.impArchive : tr.impArchiveOf(s.ownerName!), style: t.headlineSmall),
      const SizedBox(height: 4),
      Text(tr.impFilesSize(widget.paths.length == 1 ? p.basename(widget.paths.first) : tr.impSources(widget.paths.length), s.fileCount, formatBytes(s.totalBytes)), style: t.bodyMedium),
      const SizedBox(height: 20),
      Wrap(spacing: 12, runSpacing: 12, children: [
        for (final e in bySection.entries) _tile(e.key.label, '${e.value}'),
        _tile(tr.impMediaFound, '${s.mediaFound}'),
        _tile(tr.impMediaMissing, '${s.mediaMissing}'),
        _tile(tr.impMediaRemote, '${s.mediaRemote}'),
      ]),
      const SizedBox(height: 24),
      if (years.isNotEmpty) ...[
        Text(tr.impPostsPerYear, style: t.titleSmall),
        const SizedBox(height: 8),
        SizedBox(
          height: 120,
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            for (final y in years)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                    Text('${byYear[y]}', style: t.bodySmall),
                    Container(height: 80 * byYear[y]! / maxY, decoration: BoxDecoration(color: Theme.of(context).colorScheme.primary, borderRadius: BorderRadius.circular(3))),
                    const SizedBox(height: 4),
                    Text('$y', style: t.bodySmall),
                  ]),
                ),
              ),
          ]),
        ),
        const SizedBox(height: 20),
        Wrap(spacing: 8, runSpacing: 8, children: [for (final e in types.entries) Chip(label: Text('${e.key} ${e.value}'))]),
        const SizedBox(height: 24),
      ],
      if (samples.isNotEmpty) ...[
        Text(tr.impFewPosts, style: t.titleSmall),
        const SizedBox(height: 8),
        for (final pst in samples)
          Card(
            elevation: 0,
            color: Theme.of(context).colorScheme.surfaceContainerLow,
            child: ListTile(
              title: Text(pst.title, maxLines: 2, overflow: TextOverflow.ellipsis),
              subtitle: Text(tr.impPostLine(pst.date == null ? '' : '${pst.date!.wall.year}-${pst.date!.wall.month.toString().padLeft(2, '0')}-${pst.date!.wall.day.toString().padLeft(2, '0')}', typeLabel(pst.type), pst.comments.length, pst.plusOners.length)),
            ),
          ),
        const SizedBox(height: 24),
      ],
      if (s.issues.isNotEmpty) ...[
        Text(tr.impNotes, style: t.titleSmall),
        for (final i in s.issues.take(8)) Text('• ${p.basename(i.path)}: ${i.message}', style: t.bodySmall),
        const SizedBox(height: 24),
      ],
      Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: enough ? Theme.of(context).colorScheme.primaryContainer : Theme.of(context).colorScheme.errorContainer, borderRadius: BorderRadius.circular(12)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr.impCopiesEverything, style: t.bodyMedium),
          const SizedBox(height: 8),
          Text(tr.impNeeds(formatBytes(needed), free == null ? tr.impFreeUnknown : tr.impFree(formatBytes(free!)), widget.library.root), style: t.bodySmall),
          const SizedBox(height: 4),
          Text(tr.impZipsRead(widget.paths.length), style: t.bodySmall),
        ]),
      ),
    ]);
    // The decision stays in view however long the preview above is: Cancel and
    // Import are pinned, and so is the reason Import is unavailable.
    return Column(children: [
      Expanded(child: list),
      const Divider(height: 1),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 12),
        child: Row(children: [
          if (!enough) Expanded(child: Text(tr.impNoSpace, style: t.bodySmall!.copyWith(fontWeight: FontWeight.w600, color: Theme.of(context).colorScheme.error))) else const Spacer(),
          TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr.cancel)),
          const SizedBox(width: 12),
          FilledButton.icon(onPressed: enough ? _import : null, icon: const Icon(Icons.download_done), label: Text(tr.impImportUses(formatBytes(needed)))),
        ]),
      ),
    ]);
  }

  Widget _tile(String label, String value) => Container(
        width: 190,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainerLow, borderRadius: BorderRadius.circular(12)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 4),
          Text(value, style: Theme.of(context).textTheme.titleLarge),
        ]),
      );
}

// Background tasks are made by top-level functions: a closure made inside a
// widget method would carry the widget's state along, which can't be sent to
// another isolate ("object is unsendable"), and the import would never start.

Future<Object?> Function(void Function(Object?)) scanJob(List<String> paths) => (progress) async {
      final src = await SourceSet.open(paths);
      try {
        return await Scanner(src, onProgress: (d, t, m) => progress([d, t, m])).scan();
      } finally {
        await src.close();
      }
    };

Future<Object?> Function(void Function(Object?)) importJob(List<String> paths, String root, ArchiveScan scan) => (progress) async {
      final src = await SourceSet.open(paths);
      try {
        final meta = await LibraryStore(root).import(src, scan, onProgress: (d, t, m) => progress([d, t, m]));
        final changed = await src.verifyUnchanged();
        return [meta.toJson(), changed];
      } finally {
        await src.close();
      }
    };

Future<void> revealInFiles(String path) async {
  path = p.normalize(path);
  if (Platform.isMacOS) {
    await Process.run('open', [path]);
  } else if (Platform.isWindows) {
    await Process.run('explorer', [path]);
  } else {
    await Process.run('xdg-open', [path]);
  }
}

/// Opens the folder holding [file], with the file selected where the system
/// file manager supports it.
Future<void> revealFile(String file) async {
  // Explorer only understands backslashes.
  file = p.normalize(file);
  if (Platform.isMacOS) {
    await Process.run('open', ['-R', file]);
  } else if (Platform.isWindows) {
    await Process.run('explorer', ['/select,', file]);
  } else {
    await Process.run('xdg-open', [File(file).parent.path]);
  }
}
