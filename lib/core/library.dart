// The app's library: imported archives cloned to disk for fast viewing.
//
// <root>/<id>/files/…        every file of the export, at its path in the export
// <root>/<id>/index.json     the scanned items (so opening is instant)
// <root>/<id>/meta.json      title, sources, sizes, dates
//
// An import is written to "<id>.importing" and renamed when complete, so a
// cancelled or failed import never shows up as a broken library entry. The
// source zips are only read.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:image/image.dart' as im;
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart' show PdfJpegInfo, PdfImageOrientation;

import 'media_resolver.dart';
import 'model.dart';
import 'model_json.dart';
import 'render/document.dart' show MediaStore;
import 'scanner.dart';
import 'sources.dart';
import '../l10n/l10n.dart';

class ArchiveMeta {
  ArchiveMeta({
    required this.id,
    required this.title,
    required this.owner,
    required this.sources,
    required this.importedAt,
    required this.bytes,
    required this.fileCount,
    required this.itemCount,
    required this.postCount,
    this.first,
    this.last,
  });

  final String id;
  final String title;
  final String? owner;
  final List<Map<String, Object?>> sources;
  final DateTime importedAt;
  final int bytes;
  final int fileCount;
  final int itemCount;
  final int postCount;
  final DateTime? first;
  final DateTime? last;

  Map<String, Object?> toJson() => {
        'id': id,
        'title': title,
        'owner': owner,
        'sources': sources,
        'importedAt': importedAt.toIso8601String(),
        'bytes': bytes,
        'fileCount': fileCount,
        'itemCount': itemCount,
        'postCount': postCount,
        'first': first?.toIso8601String(),
        'last': last?.toIso8601String(),
      };

  static ArchiveMeta fromJson(Map<String, Object?> j) => ArchiveMeta(
        id: j['id'] as String,
        title: j['title'] as String,
        owner: j['owner'] as String?,
        sources: ((j['sources'] as List?) ?? const []).map((e) => (e as Map).cast<String, Object?>()).toList(),
        importedAt: DateTime.parse(j['importedAt'] as String),
        bytes: (j['bytes'] as num).toInt(),
        fileCount: (j['fileCount'] as num).toInt(),
        itemCount: (j['itemCount'] as num).toInt(),
        postCount: (j['postCount'] as num?)?.toInt() ?? 0,
        first: DateTime.tryParse((j['first'] ?? '').toString()),
        last: DateTime.tryParse((j['last'] ?? '').toString()),
      );
}

class ImportCancelled implements Exception {}

typedef ImportProgress = void Function(int doneBytes, int totalBytes, String message);

class LibraryStore {
  LibraryStore(this.root);
  final String root;

  String dirOf(String id) => p.join(root, id);
  String filesDirOf(String id) => p.join(root, id, 'files');

  Future<List<ArchiveMeta>> list() async {
    final dir = Directory(root);
    if (!await dir.exists()) return [];
    final out = <ArchiveMeta>[];
    await for (final e in dir.list()) {
      if (e is! Directory || e.path.endsWith('.importing')) continue;
      final meta = File(p.join(e.path, 'meta.json'));
      if (!await meta.exists()) continue;
      try {
        out.add(ArchiveMeta.fromJson((jsonDecode(await meta.readAsString()) as Map).cast<String, Object?>()));
      } on Object {
        // Skip unreadable entries.
      }
    }
    out.sort((a, b) => b.importedAt.compareTo(a.importedAt));
    return out;
  }

  /// Leftovers of interrupted imports.
  Future<void> cleanUp() async {
    final dir = Directory(root);
    if (!await dir.exists()) return;
    await for (final e in dir.list()) {
      if (e is Directory && e.path.endsWith('.importing')) {
        try {
          await e.delete(recursive: true);
        } on Object {
          // Try again next launch.
        }
      }
    }
  }

  Future<ArchiveScan> loadIndex(String id) async {
    final text = await File(p.join(dirOf(id), 'index.json')).readAsString();
    return scanFromJson((jsonDecode(text) as Map).cast<String, Object?>());
  }

  /// Rebuilds index.json from the copied files (after an app update changed
  /// the index format). Hidden posts and settings are kept.
  Future<ArchiveScan> reindex(String id, {void Function(int, int, String)? onProgress}) async {
    final src = await SourceSet.open([filesDirOf(id)]);
    try {
      final scan = await Scanner(src, onProgress: onProgress).scan();
      for (final it in scan.items) {
        for (final m in it.allMedia) {
          if (m.path == null || !imageExts.contains(extOf(m.path!))) continue;
          final f = src.files[m.path!];
          if (f == null || f.size > 48 * 1024 * 1024) continue;
          final d = imageDims(await src.read(f));
          if (d != null) {
            m.width = d.$1;
            m.height = d.$2;
          }
        }
      }
      final tmp = File(p.join(dirOf(id), 'index.json.tmp'));
      await tmp.writeAsString(jsonEncode(scanToJson(scan)));
      await tmp.rename(p.join(dirOf(id), 'index.json'));
      return scan;
    } finally {
      await src.close();
    }
  }

  Future<void> delete(String id) async {
    final d = Directory(dirOf(id));
    if (await d.exists()) await d.delete(recursive: true);
  }

  /// Copies every file of [sources] into the library and saves [scan].
  Future<ArchiveMeta> import(SourceSet sources, ArchiveScan scan, {ImportProgress? onProgress, bool Function()? isCancelled}) async {
    final stamp = DateTime.now();
    final base = _slug(scan.ownerName ?? p.basenameWithoutExtension(sources.sources.first.path));
    var id = '$base-${stamp.millisecondsSinceEpoch}';
    final work = Directory(p.join(root, '$id.importing'));
    await work.create(recursive: true);
    final filesDir = p.join(work.path, 'files');
    try {
      final total = sources.files.values.fold<int>(0, (s, f) => s + f.size);
      var done = 0;
      final dims = <String, (int, int)>{};
      var n = 0;
      for (final f in sources.files.values) {
        if (isCancelled?.call() ?? false) throw ImportCancelled();
        final dest = p.join(filesDir, _safeRelative(f.path));
        await Directory(p.dirname(dest)).create(recursive: true);
        final ext = f.lowerExt;
        if (f.size > 48 * 1024 * 1024) {
          await sources.copyOut(f, dest);
        } else {
          final bytes = await sources.read(f);
          await File(dest).writeAsBytes(bytes, flush: false);
          if (imageExts.contains(ext)) {
            final d = imageDims(bytes);
            if (d != null) dims[f.path] = d;
          }
        }
        done += f.size;
        n++;
        if (n % 20 == 0) onProgress?.call(done, total, f.name);
      }
      onProgress?.call(total, total, tr.progSavingIndex);
      for (final it in scan.items) {
        for (final m in it.allMedia) {
          final d = m.path == null ? null : dims[m.path!];
          if (d != null) {
            m.width = d.$1;
            m.height = d.$2;
          }
        }
      }
      await File(p.join(work.path, 'index.json')).writeAsString(jsonEncode(scanToJson(scan)));
      final dated = scan.items.map((i) => i.date).whereType<Stamp>().toList()..sort();
      final meta = ArchiveMeta(
        id: id,
        title: scan.ownerName == null ? 'Google+ archive' : '${scan.ownerName} · Google+',
        owner: scan.ownerName,
        sources: [
          for (final s in sources.sources) {'path': s.path, 'size': s.size, 'modified': s.modified.toIso8601String()},
        ],
        importedAt: stamp,
        bytes: total,
        fileCount: sources.files.length,
        itemCount: scan.items.length,
        postCount: scan.items.whereType<PostItem>().length,
        first: dated.isEmpty ? null : dated.first.wall,
        last: dated.isEmpty ? null : dated.last.wall,
      );
      await File(p.join(work.path, 'meta.json')).writeAsString(jsonEncode(meta.toJson()));
      final finalDir = p.join(root, id);
      await work.rename(finalDir);
      return meta;
    } catch (_) {
      try {
        await work.delete(recursive: true);
      } on Object {
        // cleanUp() removes it on next launch.
      }
      rethrow;
    }
  }

  static String _slug(String s) {
    final t = s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-+|-+$'), '');
    return t.isEmpty ? 'archive' : (t.length > 40 ? t.substring(0, 40) : t);
  }

  /// Keeps a path inside the destination (no "..", no absolute paths).
  static String _safeRelative(String path) {
    final parts = path.split('/').where((s) => s.isNotEmpty && s != '.' && s != '..').map((s) => Platform.isWindows ? windowsSafeName(s) : s).toList();
    return p.joinAll(parts);
  }

  static String fileOnDisk(String filesDir, String archivePath) => p.join(filesDir, _safeRelative(archivePath));
}

/// [name] as Windows can store it: characters it forbids become '_', as do
/// a trailing dot or space (Windows drops them, so two names would clash),
/// and device names such as CON or COM1 get a leading '_'.
String windowsSafeName(String name) {
  var w = name.replaceAll(RegExp(r'[<>:"\\|?*\x00-\x1f]'), '_');
  w = w.replaceAllMapped(RegExp(r'[. ]+$'), (m) => '_' * m[0]!.length);
  if (RegExp(r'^(con|prn|aux|nul|com[1-9]|lpt[1-9])(\..*)?$', caseSensitive: false).hasMatch(w)) w = '_$w';
  return w;
}

/// Media from a library folder.
class LibraryMediaStore extends MediaStore {
  LibraryMediaStore(this.filesDir);
  final String filesDir;

  String pathOf(String archivePath) => LibraryStore.fileOnDisk(filesDir, archivePath);

  @override
  Future<Uint8List?> read(String path) async {
    final f = File(pathOf(path));
    return await f.exists() ? f.readAsBytes() : null;
  }
}

/// Displayed pixel size of an image (EXIF rotation applied), or null.
(int, int)? imageDims(Uint8List b) {
  try {
    if (b.length > 3 && b[0] == 0xff && b[1] == 0xd8) {
      final info = PdfJpegInfo(b);
      final w = info.width ?? 0, h = info.height;
      const rotated = {PdfImageOrientation.leftTop, PdfImageOrientation.rightTop, PdfImageOrientation.rightBottom, PdfImageOrientation.leftBottom};
      return rotated.contains(info.orientation) ? (h, w) : (w, h);
    }
    final dec = im.findDecoderForData(b);
    final info = dec?.startDecode(b);
    if (info == null) return null;
    return (info.width, info.height);
  } on Object {
    return null;
  }
}

/// Free bytes on the volume holding [path], or null when unknown.
Future<int?> freeSpace(String path) async {
  try {
    var dir = path;
    while (!await Directory(dir).exists() && p.dirname(dir) != dir) {
      dir = p.dirname(dir);
    }
    if (Platform.isWindows) {
      final drive = p.rootPrefix(p.absolute(dir)).replaceAll('\\', '');
      final r = await Process.run('powershell', ['-NoProfile', '-Command', "(Get-PSDrive -Name '${drive.replaceAll(':', '')}').Free"]);
      return int.tryParse(r.stdout.toString().trim());
    }
    final r = await Process.run('df', ['-Pk', dir]);
    final lines = r.stdout.toString().trim().split('\n');
    if (lines.length < 2) return null;
    final cols = lines.last.split(RegExp(r'\s+'));
    return int.parse(cols[3]) * 1024;
  } on Object {
    return null;
  }
}
