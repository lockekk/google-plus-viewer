// Scans one or more Takeout sources and builds the ArchiveScan model.
//
// Files are recognized by their content, not their folder names, because
// Takeout localizes folder names ("Google+ Stream", "Google+ 信息流", …).

import 'dart:convert';

import 'package:path/path.dart' as p;

import 'media_resolver.dart';
import 'model.dart';
import 'parse_html.dart';
import 'parse_json.dart';
import 'sources.dart';

typedef ScanProgress = void Function(int done, int total, String message);

class Scanner {
  Scanner(this.sources, {this.onProgress});

  final SourceSet sources;
  final ScanProgress? onProgress;

  /// Activity logs bigger than this are skipped (and reported) to keep memory in check.
  static const maxHtmlBytes = 400 * 1024 * 1024;

  Future<ArchiveScan> scan() async {
    final files = sources.files;
    final r = MediaResolver(files);
    final items = <Item>[];
    final issues = <ScanIssue>[for (final i in sources.issues) ScanIssue(i.source, i.message)];
    var unknown = 0;

    final all = files.values.toList()..sort((a, b) => a.path.compareTo(b.path));
    final byDir = <String, List<VFile>>{};
    for (final f in all) {
      byDir.putIfAbsent(f.dir, () => []).add(f);
    }

    // Folders that hold a community page: their .vcf files are member roles.
    final communityDirs = <String>{};
    final icsByDir = <String, Map<String, String>>{};
    final eventDirs = <String>{};
    final htmlEventDirs = <String>{};

    final work = all.where((f) => const {'html', 'htm', 'json', 'vcf', 'ics'}.contains(f.lowerExt)).toList();
    var done = 0;
    void tick(String msg) {
      done++;
      if (done % 25 == 0 || done == work.length) onProgress?.call(done, work.length, msg);
    }

    // First pass: small files that other files refer to (ics, community pages).
    for (final f in work) {
      if (f.lowerExt == 'ics') {
        try {
          icsByDir[f.dir] = parseIcs(utf8.decode(await sources.read(f), allowMalformed: true));
          eventDirs.add(f.dir);
        } on Object catch (e) {
          issues.add(ScanIssue(f.path, 'Could not read calendar file: $e'));
        }
      }
    }

    final communityPages = <VFile>[];
    for (final f in work) {
      if (f.lowerExt == 'ics') {
        tick('Reading events');
        continue;
      }
      if (f.lowerExt == 'vcf') continue; // after communities are known
      if (f.size > maxHtmlBytes) {
        issues.add(ScanIssue(f.path, 'Skipped: file is too large (${f.size ~/ (1 << 20)} MB)'));
        tick('');
        continue;
      }
      try {
        final bytes = await sources.read(f);
        final text = utf8.decode(bytes, allowMalformed: true);
        final head = text.length > 4096 ? text.substring(0, 4096) : text;
        if (f.lowerExt == 'json') {
          if (f.name.endsWith('.metadata.json') || f.name == 'metadata.json') {
            tick('');
            continue;
          }
          final post = parsePostJson(text, f.path, r);
          if (post != null) {
            items.add(post);
          } else {
            unknown++;
          }
        } else if (looksLikeActivityLog(head)) {
          onProgress?.call(done, work.length, 'Reading ${f.name}');
          items.addAll(parseActivityLog(text, f.path, r));
        } else if (looksLikeBookmarks(head)) {
          items.add(parseBookmarks(text, f.path));
        } else if (looksLikePost(text)) {
          final post = parsePostHtml(text, f.path, r);
          if (post != null) items.add(post);
        } else if (looksLikeEvent(text)) {
          final ev = parseEventHtml(text, f.path, r, ics: icsByDir[f.dir]);
          if (ev != null) {
            items.add(ev);
            htmlEventDirs.add(f.dir);
          }
        } else if (text.contains('plus.google.com/communities/') && text.contains('<h1>') && !text.contains('<li><a ')) {
          communityPages.add(f);
          communityDirs.add(f.dir);
        } else if (text.contains('plus.google.com/collection') && text.contains('<h1>')) {
          items.add(parseCollection(text, f.path, r));
        } else {
          unknown++;
        }
      } on Object catch (e) {
        issues.add(ScanIssue(f.path, 'Could not read: $e'));
      }
      tick('Reading posts');
    }

    // Events with only a calendar file.
    for (final d in eventDirs.difference(htmlEventDirs)) {
      final ics = icsByDir[d]!;
      final icsFile = byDir[d]!.firstWhere((f) => f.lowerExt == 'ics');
      items.add(eventFromIcs(ics, icsFile.path));
    }

    // Communities: their post lists and member roles.
    for (final f in communityPages) {
      final siblings = byDir[f.dir] ?? const [];
      var postUrls = <String>[];
      final roles = <String, int>{};
      for (final s in siblings) {
        if (s == f) continue;
        if (s.lowerExt == 'html') {
          postUrls = parseLinkList(utf8.decode(await sources.read(s), allowMalformed: true));
        } else if (s.lowerExt == 'vcf') {
          final n = parseVcf(utf8.decode(await sources.read(s), allowMalformed: true)).length;
          roles[p.posix.basenameWithoutExtension(s.name)] = n;
        }
      }
      items.add(parseCommunity(utf8.decode(await sources.read(f), allowMalformed: true), f.path, r, postUrls: postUrls, roles: roles));
    }

    // Circles: vCards outside community folders.
    for (final f in work.where((f) => f.lowerExt == 'vcf' && !communityDirs.contains(f.dir))) {
      try {
        final members = parseVcf(utf8.decode(await sources.read(f), allowMalformed: true));
        items.add(CircleItem(id: f.path, sourcePath: f.path, name: p.posix.basenameWithoutExtension(f.name), members: members));
      } on Object catch (e) {
        issues.add(ScanIssue(f.path, 'Could not read: $e'));
      }
      tick('Reading circles');
    }

    // Event folders: photos the page doesn't show.
    for (final ev in items.whereType<EventItem>()) {
      final dir = p.posix.dirname(ev.sourcePath);
      final extra = <Media>[];
      for (final f in byDir[dir] ?? const <VFile>[]) {
        if (_isMedia(f) && !r.used.contains(f.path)) extra.add(r.fileMedia(f));
      }
      if (extra.isNotEmpty) ev.photos = extra;
    }

    // Captions from per-photo metadata.
    onProgress?.call(done, work.length, 'Reading photo captions');
    final mediaByPath = <String, List<Media>>{};
    for (final it in items) {
      for (final m in it.allMedia) {
        if (m.path != null) mediaByPath.putIfAbsent(m.path!, () => []).add(m);
      }
    }
    for (final e in mediaByPath.entries) {
      final meta = await _photoMeta(files, e.key);
      final desc = meta?['description'];
      if (desc != null && desc.isNotEmpty) {
        for (final m in e.value) {
          m.caption ??= desc;
        }
      }
    }

    // Photos no item shows, by album folder.
    final unusedByDir = <String, List<VFile>>{};
    for (final f in all) {
      if (_isMedia(f) && !r.used.contains(f.path)) unusedByDir.putIfAbsent(f.dir, () => []).add(f);
    }
    for (final e in unusedByDir.entries) {
      final photos = <Media>[];
      Stamp? earliest;
      for (final f in e.value) {
        final meta = await _photoMeta(files, f.path);
        final when = parseHumanDate(meta?['creation_time.formatted'] ?? meta?['photoTakenTime'] ?? meta?['creationTime']);
        if (when != null && (earliest == null || when.compareTo(earliest) < 0)) earliest = when;
        final desc = meta?['description'];
        photos.add(r.fileMedia(f, caption: desc == null || desc.isEmpty ? null : desc));
      }
      items.add(PhotoGroupItem(
        id: e.key,
        date: earliest,
        sourcePath: e.key,
        album: p.posix.basename(e.key),
        photos: photos,
      ));
    }

    // De-duplicate items found in several exports (same post URL).
    final byId = <String, Item>{};
    for (final it in items) {
      final old = byId[it.id];
      if (old == null) {
        byId[it.id] = it;
      } else if (it is PostItem && old is PostItem) {
        final a = it.updated ?? it.date, b = old.updated ?? old.date;
        if (a != null && b != null && a.compareTo(b) > 0) byId[it.id] = it;
      }
    }
    final unique = byId.values.toList()
      ..sort((a, b) {
        final da = a.date, db = b.date;
        if (da == null && db == null) return a.id.compareTo(b.id);
        if (da == null) return 1;
        if (db == null) return -1;
        return da.compareTo(db);
      });

    // Owner: the most common post author.
    final authors = <String, int>{};
    var cjk = 0, letters = 0;
    for (final it in unique.whereType<PostItem>()) {
      authors[it.author.name] = (authors[it.author.name] ?? 0) + 1;
      for (final c in it.plainText.runes) {
        if (_isCjk(c)) {
          cjk++;
          letters++;
        } else if ((c >= 0x41 && c <= 0x5a) || (c >= 0x61 && c <= 0x7a) || c > 0x7f) {
          letters++;
        }
      }
    }
    String? owner;
    if (authors.isNotEmpty) owner = (authors.entries.toList()..sort((a, b) => b.value - a.value)).first.key;

    return ArchiveScan(
      sourcePaths: sources.sources.map((s) => s.path).toList(),
      items: unique,
      issues: issues,
      ownerName: owner,
      fileCount: files.length,
      totalBytes: files.values.fold(0, (s, f) => s + f.size),
      mediaFound: r.found,
      mediaMissing: r.missing.length,
      mediaRemote: r.remote,
      missingRefs: r.missing,
      unknownFiles: unknown,
      cjkRatio: letters == 0 ? 0 : cjk / letters,
    );
  }

  bool _isMedia(VFile f) => imageExts.contains(f.lowerExt) || videoExts.contains(f.lowerExt) || audioExts.contains(f.lowerExt);

  Future<Map<String, String>?> _photoMeta(Map<String, VFile> files, String path) async {
    final csv = files['$path.metadata.csv'];
    if (csv != null) {
      try {
        final rows = parseCsv(utf8.decode(await sources.read(csv), allowMalformed: true));
        if (rows.length >= 2) {
          return {for (var i = 0; i < rows[0].length && i < rows[1].length; i++) rows[0][i]: rows[1][i]};
        }
      } on Object {
        return null;
      }
    }
    final noExt = path.contains('.') ? path.substring(0, path.lastIndexOf('.')) : path;
    final json = files['$path.metadata.json'] ?? files['$noExt.metadata.json'] ?? files['$path.json'];
    if (json != null) {
      try {
        final j = jsonDecode(utf8.decode(await sources.read(json), allowMalformed: true));
        if (j is Map) {
          final out = <String, String>{};
          j.forEach((k, v) {
            if (v is String) out[k.toString()] = v;
            if (v is Map && v['formatted'] is String) out['$k'] = v['formatted'] as String;
          });
          return out;
        }
      } on Object {
        return null;
      }
    }
    return null;
  }
}

bool _isCjk(int c) =>
    (c >= 0x4e00 && c <= 0x9fff) || (c >= 0x3400 && c <= 0x4dbf) || (c >= 0x3040 && c <= 0x30ff) || (c >= 0xac00 && c <= 0xd7af) || (c >= 0x20000 && c <= 0x2ffff);

/// RFC 4180 CSV.
List<List<String>> parseCsv(String text) {
  final rows = <List<String>>[];
  var row = <String>[];
  final field = StringBuffer();
  var inQuotes = false;
  for (var i = 0; i < text.length; i++) {
    final c = text[i];
    if (inQuotes) {
      if (c == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          field.write('"');
          i++;
        } else {
          inQuotes = false;
        }
      } else {
        field.write(c);
      }
    } else if (c == '"') {
      inQuotes = true;
    } else if (c == ',') {
      row.add(field.toString());
      field.clear();
    } else if (c == '\n' || c == '\r') {
      if (c == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
      row.add(field.toString());
      field.clear();
      rows.add(row);
      row = <String>[];
    } else {
      field.write(c);
    }
  }
  if (field.isNotEmpty || row.isNotEmpty) {
    row.add(field.toString());
    rows.add(row);
  }
  return rows;
}

const _months = {
  'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6,
  'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12,
};

/// Parses "Oct 3, 2018, 6:43:32 AM UTC" (photo metadata), ISO dates, and
/// epoch seconds.
Stamp? parseHumanDate(String? s) {
  if (s == null || s.isEmpty) return null;
  final iso = Stamp.parse(s);
  if (iso != null) return iso;
  if (RegExp(r'^\d{9,11}$').hasMatch(s)) {
    return Stamp(DateTime.fromMillisecondsSinceEpoch(int.parse(s) * 1000, isUtc: true), 0, hasOffset: false);
  }
  final m = RegExp(r'([A-Za-z]{3})[a-z]*\.? (\d{1,2}), (\d{4})(?:,? (\d{1,2}):(\d{2})(?::(\d{2}))?\s*([AP]M)?)?').firstMatch(s);
  if (m == null) return null;
  final mo = _months[m[1]!.toLowerCase()];
  if (mo == null) return null;
  var h = int.tryParse(m[4] ?? '') ?? 0;
  if (m[7] == 'PM' && h < 12) h += 12;
  if (m[7] == 'AM' && h == 12) h = 0;
  return Stamp(DateTime.utc(int.parse(m[3]!), mo, int.parse(m[2]!), h, int.tryParse(m[5] ?? '') ?? 0, int.tryParse(m[6] ?? '') ?? 0), 0);
}
