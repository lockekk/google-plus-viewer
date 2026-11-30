// Writes planned PDFs to a folder (the export and print path).
//
// Files are written as "<name>.pdf.part" and renamed when complete, so an
// interrupted run never leaves a half-written PDF under the final name.
// Existing files are never overwritten: a free name is picked instead.

import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'library.dart';
import 'model.dart';
import 'options.dart';
import 'planner.dart';
import 'render/document.dart';
import 'render/text.dart';
import 'sources.dart';

/// Media from a [SourceSet] (zip files or folders), plus optional web fetch.
class SourceMediaStore extends MediaStore {
  SourceMediaStore(this.sources, {this.allowFetch = false});
  final SourceSet sources;
  final bool allowFetch;
  final _http = HttpClient()..connectionTimeout = const Duration(seconds: 8);

  @override
  Future<Uint8List?> read(String path) async {
    final f = sources.files[path];
    return f == null ? null : sources.read(f);
  }

  @override
  Future<Uint8List?> fetch(String url) async {
    if (!allowFetch) return null;
    try {
      final req = await _http.getUrl(Uri.parse(url)).timeout(const Duration(seconds: 10));
      final res = await req.close().timeout(const Duration(seconds: 20));
      if (res.statusCode != 200 || !(res.headers.contentType?.primaryType == 'image')) {
        await res.drain<void>();
        return null;
      }
      final b = BytesBuilder(copy: false);
      var n = 0;
      await for (final chunk in res) {
        n += chunk.length;
        if (n > 25 * 1024 * 1024) return null;
        b.add(chunk);
      }
      return b.takeBytes();
    } on Object {
      return null;
    }
  }
}

class ExportedFile {
  ExportedFile(this.path, this.pages, this.bytes, this.warnings);
  final String path;
  final int pages;
  final int bytes;
  final List<String> warnings;
}

typedef ExportProgress = void Function(int fileIndex, int fileCount, double fraction, String message);

class Exporter {
  Exporter({required this.options, required this.fonts, required this.store, this.owner});
  final ConvertOptions options;
  final FontKit fonts;
  final MediaStore store;
  final String? owner;
  PdfBuilder? _current;
  bool _cancelled = false;

  void cancel() {
    _cancelled = true;
    _current?.cancel();
  }

  Future<List<ExportedFile>> run(Plan plan, String outDir, {ExportProgress? onProgress, Map<String, String>? copySources}) async {
    await Directory(outDir).create(recursive: true);
    final results = <ExportedFile>[];
    for (var i = 0; i < plan.files.length; i++) {
      if (_cancelled) throw BuildCancelled();
      final f = plan.files[i];
      final dest = await freeName(p.join(outDir, f.fileName));
      final builder = PdfBuilder(options, fonts, store, owner: owner);
      _current = builder;
      final r = await builder.build(f, onProgress: (frac, msg) => onProgress?.call(i, plan.files.length, frac, msg));
      final part = File('$dest.part');
      await part.writeAsBytes(r.bytes, flush: true);
      await part.rename(dest);
      results.add(ExportedFile(dest, r.pageCount, r.bytes.length, r.warnings));
      onProgress?.call(i, plan.files.length, 1, 'Saved ${p.basename(dest)}');
    }
    return results;
  }

  /// Copies the videos, audio and animated GIFs of [plan] into
  /// `<outDir>/media/` so they can travel with exported PDFs.
  static Future<int> copyMedia(Plan plan, SourceSet sources, String outDir) async {
    final dir = Directory(p.join(outDir, 'media'));
    var n = 0;
    final done = <String>{};
    for (final f in plan.files) {
      for (final it in f.items) {
        for (final m in it.allMedia) {
          if (!m.isLocal || !done.add(m.path!)) continue;
          final isGif = m.path!.toLowerCase().endsWith('.gif');
          if (m.kind == MediaKind.image && !isGif) continue;
          final vf = sources.files[m.path!];
          if (vf == null) continue;
          await dir.create(recursive: true);
          final dest = await freeName(p.join(dir.path, vf.name));
          await sources.copyOut(vf, dest);
          n++;
        }
      }
    }
    return n;
  }
}

/// [path], or "name (2).ext", "name (3).ext", … if it exists.
Future<String> freeName(String path) async {
  if (!await File(path).exists() && !await File('$path.part').exists()) return path;
  final dir = p.dirname(path), ext = p.extension(path), base = p.basenameWithoutExtension(path);
  for (var i = 2;; i++) {
    final c = p.join(dir, '$base ($i)$ext');
    if (!await File(c).exists() && !await File('$c.part').exists()) return c;
  }
}

/// Like [Exporter.copyMedia], but from a library folder.
Future<int> copyLibraryMedia(Plan plan, String filesDir, String outDir) async {
  final dir = Directory(p.join(outDir, 'media'));
  var n = 0;
  final done = <String>{};
  for (final f in plan.files) {
    for (final it in f.items) {
      for (final m in it.allMedia) {
        if (!m.isLocal || !done.add(m.path!)) continue;
        final isGif = m.path!.toLowerCase().endsWith('.gif');
        if (m.kind == MediaKind.image && !isGif) continue;
        final src = File(LibraryStore.fileOnDisk(filesDir, m.path!));
        if (!await src.exists()) continue;
        await dir.create(recursive: true);
        await src.copy(await freeName(p.join(dir.path, p.basename(src.path))));
        n++;
      }
    }
  }
  return n;
}
