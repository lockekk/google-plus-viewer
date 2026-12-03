import 'dart:io';
import 'dart:math' as math;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../core/exporter.dart';
import '../core/options.dart';
import '../core/planner.dart';
import 'pdf_jobs.dart';
import 'session.dart';
import '../l10n/l10n.dart';
import 'dialogs.dart';

String formatBytes(num b) {
  if (b >= 1 << 30) return '${(b / (1 << 30)).toStringAsFixed(2)} GB';
  if (b >= 1 << 20) return '${(b / (1 << 20)).toStringAsFixed(1)} MB';
  return '${(b / 1024).ceil()} KB';
}

/// Export: choose what and how, preview the files, confirm, then write.
class ExportDialog extends StatefulWidget {
  const ExportDialog({super.key, required this.session});
  final ArchiveSession session;
  @override
  State<ExportDialog> createState() => _ExportDialogState();
}

enum _Scope { current, all }

class _ExportDialogState extends State<ExportDialog> {
  late final ConvertOptions o = widget.session.options.copy()
    ..maxFileMB = 500
    ..excludedIds = Set.of(widget.session.hidden);
  _Scope scope = _Scope.all;
  bool copyMedia = true;
  String? outDir;

  // running / done
  bool running = false;
  String status = '';
  double fraction = 0;
  int fileIndex = 0;
  List<ExportedFile>? done;
  String? error;

  Plan get plan {
    final s = widget.session;
    if (scope == _Scope.current && s.doc != null) {
      final items = s.doc!.items;
      final x = o.copy()
        ..split1 = SplitBy.none
        ..split2 = SplitBy.none;
      final pl = buildPlan(items, x);
      for (final f in pl.files) {
        f.fileName = '${o.titlePrefix} ${s.doc!.title}${f.part}.pdf'.replaceAll(RegExp(r'[<>:"/\\|?*]'), ' ');
      }
      return pl;
    }
    return buildPlan(s.scan.items, o);
  }

  Future<void> _chooseFolder() async {
    final d = await getDirectoryPath(confirmButtonText: tr.exportHere);
    if (d != null) setState(() => outDir = d);
  }

  Future<void> _start() async {
    final pl = plan;
    if (outDir == null || pl.files.isEmpty) return;
    setState(() {
      running = true;
      status = tr.starting;
    });
    try {
      final r = await runExport(
        ExportJob(plan: pl, options: o, outDir: outDir!, session: widget.session, copyMedia: copyMedia),
        (i, n, f, m) {
          if (!mounted) return;
          setState(() {
            fileIndex = i;
            fraction = (i + f) / n;
            status = tr.fileOf(i + 1, n, m);
          });
        },
      );
      setState(() => done = r);
    } on Object catch (e) {
      setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => running = false);
    }
  }

  Future<void> _reveal() async {
    if (outDir == null) return;
    if (Platform.isMacOS) {
      await Process.run('open', [outDir!]);
    } else if (Platform.isWindows) {
      await Process.run('explorer', [outDir!]);
    } else {
      await Process.run('xdg-open', [outDir!]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    if (done != null || error != null) {
      return AlertDialog(
        title: Text(error == null ? tr.exportFinished : tr.exportFailed),
        content: SizedBox(
          width: math.min(520, sheetSize(context, width: 520, height: 0).width),
          child: error != null
              ? Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(tr.exportFailedBody),
                  const SizedBox(height: 10),
                  // The system's own message, to copy into a bug report.
                  SelectableText(error!, style: t.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                ])
              : Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(tr.pdfFilesIn(done!.length, outDir!), style: t.bodyMedium),
                  const SizedBox(height: 8),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 280),
                    child: ListView(shrinkWrap: true, children: [
                      for (final f in done!)
                        ListTile(
                          dense: true,
                          leading: const Icon(Icons.picture_as_pdf_outlined),
                          title: Text(p.basename(f.path)),
                          subtitle: Text('${tr.nPages(f.pages)} · ${formatBytes(f.bytes)}${f.warnings.isEmpty ? '' : ' · ${tr.nNotes(f.warnings.length)}'}'),
                        ),
                    ]),
                  ),
                  const SizedBox(height: 8),
                  Text(tr.onlyRead, style: t.bodySmall),
                ]),
        ),
        actions: [
          if (error == null) TextButton(onPressed: _reveal, child: Text(tr.showInFolder)),
          FilledButton(autofocus: true, onPressed: () => Navigator.pop(context), child: Text(tr.done)),
        ],
      );
    }
    if (running) {
      return AlertDialog(
        title: Text(tr.exportingPdf),
        content: SizedBox(
          width: 460,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            LinearProgressIndicator(value: fraction == 0 ? null : fraction),
            const SizedBox(height: 10),
            Text(status),
          ]),
        ),
      );
    }

    final pl = plan;
    final size = sheetSize(context, width: 900, height: 560);
    Widget sw(String label, bool v, ValueChanged<bool> on) => SwitchListTile(dense: true, title: Text(label), value: v, onChanged: (x) => setState(() => on(x)));
    Widget dd<T extends Enum>(String label, T value, List<T> values, String Function(T) name, ValueChanged<T> on) => Row(children: [
          SizedBox(width: 120, child: Text(label)),
          DropdownButton<T>(value: value, items: [for (final v in values) DropdownMenuItem(value: v, child: Text(name(v)))], onChanged: (v) => setState(() => on(v as T))),
        ]);
    return AlertDialog(
      title: Text(tr.exportPdf),
      content: SizedBox(
        width: size.width,
        height: size.height,
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: ListView(children: [
              Text(tr.exportWhat, style: t.titleSmall),
              RadioGroup<_Scope>(
                groupValue: scope,
                onChanged: (v) => setState(() => scope = v!),
                child: Column(children: [
                  RadioListTile(dense: true, value: _Scope.current, title: Text(tr.exportThisDoc(widget.session.doc?.title ?? ''))),
                  RadioListTile(dense: true, value: _Scope.all, title: Text(tr.exportEverything)),
                ]),
              ),
              if (scope == _Scope.all) ...[
                dd(tr.splitByLabel, o.split1, SplitBy.values, (v) => v.label, (v) => o.split1 = v),
                dd(tr.thenByLabel, o.split2, SplitBy.values, (v) => v.label, (v) => o.split2 = v),
              ],
              Row(children: [
                SizedBox(width: 120, child: Text(tr.maxFileSize)),
                DropdownButton<int>(
                  value: o.maxFileMB,
                  items: [
                    const DropdownMenuItem(value: 100, child: Text('100 MB')),
                    const DropdownMenuItem(value: 250, child: Text('250 MB')),
                    const DropdownMenuItem(value: 500, child: Text('500 MB')),
                    const DropdownMenuItem(value: 1000, child: Text('1 GB')),
                    DropdownMenuItem(value: 0, child: Text(tr.noLimit)),
                  ],
                  onChanged: (v) => setState(() => o.maxFileMB = v!),
                ),
              ]),
              const Divider(),
              Text(tr.pages, style: t.titleSmall),
              dd(tr.paper, o.paper, PaperSize.values, (v) => v == PaperSize.letter ? tr.paperLetter : v.label, (v) => o.paper = v),
              dd(tr.photoQuality, o.quality, ImageQuality.values, (v) => v.label, (v) => o.quality = v),
              Padding(padding: const EdgeInsets.only(left: 120, bottom: 6), child: Text(o.quality.help, style: t.bodySmall)),
              dd(tr.animatedGifs, o.gifMode, GifMode.values, (v) => v.label, (v) => o.gifMode = v),
              sw(tr.coverPage, o.coverPage, (v) => o.coverPage = v),
              sw(tr.tableOfContents, o.tableOfContents, (v) => o.tableOfContents = v),
              sw(tr.copyMediaFolder, copyMedia, (v) => copyMedia = v),
              sw(tr.leaveOutHidden(widget.session.hidden.length), o.excludedIds.isNotEmpty || widget.session.hidden.isEmpty,
                  (v) => o.excludedIds = v ? Set.of(widget.session.hidden) : {}),
              const SizedBox(height: 4),
              Text(tr.followViewOptions, style: t.bodySmall),
            ]),
          ),
          const VerticalDivider(width: 32),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tr.exportPreview(pl.files.length, formatBytes(pl.estimatedBytes)), style: t.titleSmall),
              const SizedBox(height: 8),
              Expanded(
                child: DecoratedBox(
                  decoration: BoxDecoration(border: Border.all(color: Theme.of(context).dividerColor), borderRadius: BorderRadius.circular(8)),
                  child: ListView.builder(
                    itemCount: pl.files.length,
                    itemBuilder: (_, i) {
                      final f = pl.files[i];
                      return ListTile(
                        dense: true,
                        leading: const Icon(Icons.picture_as_pdf_outlined, size: 20),
                        title: Text(f.fileName, maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text('${f.subtitle} · ~${formatBytes(f.estimatedBytes)}'),
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Row(children: [
                Expanded(child: Text(outDir ?? tr.noFolder, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.bodySmall)),
                OutlinedButton.icon(onPressed: _chooseFolder, icon: const Icon(Icons.folder_outlined, size: 18), label: Text(tr.chooseFolder)),
              ]),
              const SizedBox(height: 4),
              Text(tr.neverReplaced, style: t.bodySmall),
            ]),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr.cancel)),
        // With no folder yet, the button asks for one and then exports.
        FilledButton(
          onPressed: pl.files.isEmpty
              ? null
              : () async {
                  if (outDir == null) await _chooseFolder();
                  if (outDir != null) await _start();
                },
          child: Text(outDir == null
              ? tr.chooseAndExport
              : tr.exportNFiles(pl.files.length)),
        ),
      ],
    );
  }
}
