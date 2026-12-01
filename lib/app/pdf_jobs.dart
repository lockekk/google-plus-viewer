// Printing and PDF export, run in a background isolate.

import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:printing/printing.dart';

import '../core/exporter.dart';
import '../core/library.dart';
import '../core/model.dart';
import '../core/options.dart';
import '../core/planner.dart';
import '../core/render/document.dart';
import '../core/render/text.dart';
import 'session.dart';
import '../l10n/l10n.dart';

const fontFiles = [
  'NotoSans-Regular.ttf',
  'NotoSans-Bold.ttf',
  'NotoSans-Italic.ttf',
  'NotoSans-BoldItalic.ttf',
  'NotoSansSC-Regular.ttf',
  'NotoSansSC-Bold.ttf',
  'NotoSansKR-Regular.ttf',
  'NotoSansSymbols-Regular.ttf',
  'NotoSansSymbols2-Regular.ttf',
  'NotoSansArabic-Regular.ttf',
  'NotoSansHebrew-Regular.ttf',
  'NotoSansThai-Regular.ttf',
  'NotoColorEmoji.ttf',
];

Map<String, Uint8List>? _fontCache;

Future<Map<String, Uint8List>> loadFontBytes() async {
  if (_fontCache != null) return _fontCache!;
  final out = <String, Uint8List>{};
  for (final f in fontFiles) {
    final d = await rootBundle.load('assets/fonts/$f');
    out[f] = d.buffer.asUint8List(d.offsetInBytes, d.lengthInBytes);
  }
  return _fontCache = out;
}

class _Job {
  _Job(this.items, this.options, this.filesDir, this.owner, this.cjk, this.title, this.fonts, this.progress);
  final List<Item> items;
  final Map<String, Object?> options;
  final String filesDir;
  final String? owner;
  final bool cjk;
  final String title;
  final Map<String, Uint8List> fonts;
  final SendPort? progress;

  /// The app's language, for the text the isolate makes.
  final String lang = languageCode;
}

Future<Uint8List> _build(_Job j) async {
  useLanguage(j.lang);
  final o = ConvertOptions.fromJson(j.options);
  final fonts = FontKit.load(j.fonts, cjkFirst: j.cjk);
  final file = PlannedFile(fileName: '${j.title}.pdf', title: j.title, subtitle: '', items: j.items, estimatedBytes: 0);
  final plan = buildPlan(j.items, o..split1 = SplitBy.none..split2 = SplitBy.none..maxFileMB = 0);
  if (plan.files.isNotEmpty) file.subtitle = plan.files.first.subtitle;
  final r = await PdfBuilder(o, fonts, LibraryMediaStore(j.filesDir), owner: j.owner).build(file, onProgress: (f, m) => j.progress?.send([f, m]));
  return r.bytes;
}

// Isolate entry points live in their own functions: a closure passed to
// Isolate.run carries every variable captured by any closure in the same
// scope, so starting it next to UI callbacks would try to send the widget tree.
Future<Uint8List> _buildInIsolate(_Job job) => Isolate.run(() => _build(job));

class _ExportArgs {
  _ExportArgs(this.plan, this.optionsJson, this.filesDir, this.owner, this.cjk, this.fonts, this.outDir, this.copyMedia, this.send);
  final Plan plan;
  final Map<String, Object?> optionsJson;
  final String filesDir;
  final String? owner;
  final bool cjk;
  final Map<String, Uint8List> fonts;
  final String outDir;
  final bool copyMedia;
  final SendPort send;
  final String lang = languageCode;
}

Future<List<ExportedFile>> _exportInIsolate(_ExportArgs a) => Isolate.run(() async {
      useLanguage(a.lang);
      final o = ConvertOptions.fromJson(a.optionsJson);
      final exporter = Exporter(options: o, fonts: FontKit.load(a.fonts, cjkFirst: a.cjk), store: LibraryMediaStore(a.filesDir), owner: a.owner);
      final r = await exporter.run(a.plan, a.outDir, onProgress: (i, n, f, m) => a.send.send([i, n, f, m]));
      if (a.copyMedia) {
        a.send.send([a.plan.files.length - 1, a.plan.files.length, 1.0, tr.copyingMedia]);
        await copyLibraryMedia(a.plan, a.filesDir, a.outDir);
      }
      return r;
    });

/// Builds a PDF of [items] and opens the system print dialog.
Future<void> printItems(BuildContext context, ArchiveSession s, List<Item> items, {required String title}) async {
  final fonts = await loadFontBytes();
  final progress = ValueNotifier<(double, String)>((0, tr.preparing));
  final port = ReceivePort();
  port.listen((m) {
    final l = m as List;
    progress.value = ((l[0] as num).toDouble(), l[1] as String);
  });
  if (!context.mounted) return;
  final nav = Navigator.of(context);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => AlertDialog(
      title: Text(tr.preparingPrint),
      content: ValueListenableBuilder(
        valueListenable: progress,
        builder: (_, v, _) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          LinearProgressIndicator(value: v.$1 == 0 ? null : v.$1),
          const SizedBox(height: 8),
          Text(tr.itemsStatus(items.length, v.$2)),
        ]),
      ),
    ),
  );
  Uint8List bytes;
  try {
    bytes = await _buildInIsolate(_Job(items, (s.options.copy()..maxFileMB = 0).toJson(), s.media.filesDir, s.meta.owner, s.scan.cjkRatio > 0.3, title, fonts, port.sendPort));
  } finally {
    port.close();
    nav.pop();
  }
  await Printing.layoutPdf(onLayout: (_) async => bytes, name: title);
}

class ExportJob {
  ExportJob({required this.plan, required this.options, required this.outDir, required this.session, required this.copyMedia});
  final Plan plan;
  final ConvertOptions options;
  final String outDir;
  final ArchiveSession session;
  final bool copyMedia;
}

/// Writes every file of the plan into [ExportJob.outDir]. Progress messages
/// are [fileIndex, fileCount, fraction, message].
Future<List<ExportedFile>> runExport(ExportJob job, void Function(int, int, double, String) onProgress) async {
  final fonts = await loadFontBytes();
  final port = ReceivePort();
  port.listen((m) {
    final l = m as List;
    onProgress((l[0] as num).toInt(), (l[1] as num).toInt(), (l[2] as num).toDouble(), l[3] as String);
  });
  final s = job.session;
  try {
    return await _exportInIsolate(_ExportArgs(job.plan, job.options.toJson(), s.media.filesDir, s.meta.owner, s.scan.cjkRatio > 0.3, fonts, job.outDir, job.copyMedia, port.sendPort));
  } finally {
    port.close();
  }
}
