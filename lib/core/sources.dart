// A read-only virtual file system over one or more Takeout sources.
//
// A source is a .zip file or an already extracted folder. Takeout splits big
// exports into several zips (-001.zip, -002.zip, …) and a post's photo may sit
// in a different part than the post, so every source is merged into one index
// keyed by the path inside the export. Nothing here ever writes to a source.

import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'zip_reader.dart';

enum SourceKind { zip, folder }

class SourceInfo {
  SourceInfo(this.path, this.kind, this.size, this.modified);
  final String path;
  final SourceKind kind;
  final int size;
  final DateTime modified;

  /// Size and mtime, used to show that a source was not touched.
  String get fingerprint => '$size@${modified.toUtc().toIso8601String()}';

  static Future<SourceInfo> of(String path) async {
    final type = await FileSystemEntity.type(path);
    if (type == FileSystemEntityType.directory) {
      final st = await Directory(path).stat();
      return SourceInfo(path, SourceKind.folder, 0, st.modified);
    }
    final st = await File(path).stat();
    return SourceInfo(path, SourceKind.zip, st.size, st.modified);
  }
}

class VFile {
  VFile(this.path, this.size, this._sourceIndex, {this.entry, this.diskPath});

  /// Normalized path inside the export, '/'-separated, e.g.
  /// `Takeout/Google+ Stream/Posts/20140730 - Hello.html`.
  final String path;
  final int size;
  final int _sourceIndex;
  final ZipEntry? entry;
  final String? diskPath;

  String get name => path.substring(path.lastIndexOf('/') + 1);
  String get dir => path.contains('/') ? path.substring(0, path.lastIndexOf('/')) : '';
  String get lowerExt {
    final n = name;
    final i = n.lastIndexOf('.');
    return i < 0 ? '' : n.substring(i + 1).toLowerCase();
  }
}

class SourceIssue {
  SourceIssue(this.source, this.message);
  final String source;
  final String message;
}

class SourceSet {
  SourceSet._(this.sources, this._zips, this.files, this.issues);

  final List<SourceInfo> sources;
  final List<ZipReader?> _zips;

  /// All files, deduplicated by path. When the same path is in two sources
  /// (overlapping exports) the bigger copy wins.
  final Map<String, VFile> files;
  final List<SourceIssue> issues;

  static Future<SourceSet> open(List<String> paths, {void Function(String)? onProgress}) async {
    final infos = <SourceInfo>[];
    final zips = <ZipReader?>[];
    final files = <String, VFile>{};
    final issues = <SourceIssue>[];
    for (final path in paths) {
      final info = await SourceInfo.of(path);
      final idx = infos.length;
      infos.add(info);
      onProgress?.call('Reading ${p.basename(path)}');
      if (info.kind == SourceKind.zip) {
        try {
          final z = await ZipReader.open(path);
          zips.add(z);
          if (z.recoveredFromScan) {
            issues.add(SourceIssue(path,
                'This zip has no table of contents, so it is probably an incomplete download. ${z.entries.length} files could still be read.'));
          }
          for (final e in z.entries) {
            if (e.isDirectory) continue;
            _put(files, VFile(_norm(e.name), e.size, idx, entry: e));
          }
        } on Object catch (e) {
          zips.add(null);
          issues.add(SourceIssue(path, 'Could not read this zip: $e'));
        }
      } else {
        zips.add(null);
        await for (final ent in Directory(path).list(recursive: true, followLinks: false)) {
          if (ent is! File) continue;
          final rel = p.relative(ent.path, from: path).replaceAll('\\', '/');
          final st = await ent.stat();
          _put(files, VFile(_norm(rel), st.size, idx, diskPath: ent.path));
        }
      }
    }
    return SourceSet._(infos, zips, files, issues);
  }

  static void _put(Map<String, VFile> files, VFile f) {
    final old = files[f.path];
    if (old == null || f.size > old.size) files[f.path] = f;
  }

  static String _norm(String s) {
    var n = s.replaceAll('\\', '/');
    while (n.startsWith('./')) {
      n = n.substring(2);
    }
    if (n.startsWith('/')) n = n.substring(1);
    return n;
  }

  Future<Uint8List> read(VFile f) async {
    if (f.diskPath != null) return File(f.diskPath!).readAsBytes();
    final z = _zips[f._sourceIndex];
    if (z == null || f.entry == null) throw StateError('Source not open: ${f.path}');
    return z.read(f.entry!);
  }

  /// Copies a file out (used for videos placed next to the PDFs).
  Future<void> copyOut(VFile f, String dest) async {
    final tmp = '$dest.part';
    if (f.diskPath != null) {
      await File(f.diskPath!).copy(tmp);
    } else {
      final sink = File(tmp).openWrite();
      try {
        await _zips[f._sourceIndex]!.copyTo(f.entry!, sink);
      } finally {
        await sink.close();
      }
    }
    await File(tmp).rename(dest);
  }

  Future<void> close() async {
    for (final z in _zips) {
      await z?.close();
    }
  }

  /// Checks every source still has the size and mtime seen when it was opened.
  Future<List<String>> verifyUnchanged() async {
    final changed = <String>[];
    for (final s in sources) {
      if (s.kind != SourceKind.zip) continue;
      final now = await SourceInfo.of(s.path);
      if (now.fingerprint != s.fingerprint) changed.add(s.path);
    }
    return changed;
  }
}
