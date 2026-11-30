// Turns the scanned items and the options into a list of PDF files to write.

import 'model.dart';
import 'options.dart';

class PlannedFile {
  PlannedFile({required this.fileName, required this.title, required this.subtitle, required this.items, required this.estimatedBytes});
  String fileName;
  final String title;
  String subtitle;
  final List<Item> items;
  final int estimatedBytes;

  Stamp? get first => items.map((i) => i.date).whereType<Stamp>().fold<Stamp?>(null, (a, b) => a == null || b.compareTo(a) < 0 ? b : a);
  Stamp? get last => items.map((i) => i.date).whereType<Stamp>().fold<Stamp?>(null, (a, b) => a == null || b.compareTo(a) > 0 ? b : a);
}

class Plan {
  Plan(this.files, this.included, this.excluded);
  final List<PlannedFile> files;
  final int included;
  final int excluded;
  int get estimatedBytes => files.fold(0, (s, f) => s + f.estimatedBytes);
}

/// Whether [item] passes the filters.
bool isIncluded(Item item, ConvertOptions o) {
  if (!o.sections.contains(item.section)) return false;
  if (o.excludedTypes.contains(item.type)) return false;
  if (o.excludedIds.contains(item.id)) return false;
  if (item is PostItem && o.excludedAudiences.contains(item.audience.bucket)) return false;
  final d = item.date;
  if (d != null) {
    // Compare calendar dates where the item was posted.
    final w = d.wall;
    final day = DateTime.utc(w.year, w.month, w.day);
    if (o.from != null && day.isBefore(DateTime.utc(o.from!.year, o.from!.month, o.from!.day))) return false;
    if (o.to != null && day.isAfter(DateTime.utc(o.to!.year, o.to!.month, o.to!.day))) return false;
  }
  return true;
}

String audienceOf(Item i) => i is PostItem ? i.audience.bucket : i.section.label;

const _monthNames = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];

String monthName(int m) => _monthNames[m - 1];

/// Group key and its display label for one split dimension.
(String sortKey, String label) _key(Item i, SplitBy by) {
  final d = i.date;
  switch (by) {
    case SplitBy.none:
      return ('', '');
    case SplitBy.section:
      return ('${i.section.index}'.padLeft(2, '0'), i.section.label);
    case SplitBy.year:
      // Items without dates (circles, communities…) keep their own group.
      if (d == null || i.section == Section.communities || i.section == Section.collections || i.section == Section.circles || i.section == Section.bookmarks) {
        return ('9999-${i.section.index}', i.section.label);
      }
      return ('${d.year}', '${d.year}');
    case SplitBy.month:
      if (d == null || i.section == Section.communities || i.section == Section.collections || i.section == Section.circles || i.section == Section.bookmarks) {
        return ('9999-${i.section.index}', i.section.label);
      }
      return ('${d.year}-${d.month.toString().padLeft(2, '0')}', '${monthName(d.month)} ${d.year}');
    case SplitBy.type:
      return ('${i.section.index}-${i.type}', i.type);
    case SplitBy.audience:
      return ('${i.section.index}-${audienceOf(i)}', audienceOf(i));
  }
}

/// Rough size of an item in the PDF, used to split large files into parts.
int estimateBytes(Item i, ConvertOptions o) {
  var media = 0;
  for (final m in i.allMedia) {
    if (!m.isLocal || m.kind == MediaKind.video) continue;
    final factor = switch (o.quality) {
      ImageQuality.original => 1.0,
      ImageQuality.high => m.size > 900000 ? 0.6 : 1.0,
      ImageQuality.compact => m.size > 400000 ? 0.3 : 0.9,
    };
    // PNG/GIF are re-compressed losslessly, which usually grows them a bit.
    final ext = (m.path ?? '').toLowerCase();
    final grow = ext.endsWith('.png') || ext.endsWith('.gif') || ext.endsWith('.bmp') ? 1.4 : 1.0;
    media += (m.size * factor * grow).round();
  }
  var text = 1500;
  if (i is PostItem) text += i.html.length + i.comments.fold(0, (s, c) => s + 400 + c.html.length);
  if (i is ActivityItem) text = 400 + i.html.length;
  return media + text;
}

String _sanitize(String s) {
  var out = s.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  out = out.replaceAll(RegExp(r'[. ]+$'), '');
  if (RegExp(r'^(con|prn|aux|nul|com\d|lpt\d)$', caseSensitive: false).hasMatch(out)) out = '_$out';
  if (out.length > 120) out = out.substring(0, 120).trim();
  return out.isEmpty ? 'Untitled' : out;
}

Plan buildPlan(List<Item> all, ConvertOptions o) {
  final included = all.where((i) => isIncluded(i, o)).toList();
  final dims = [o.split1, o.split2].where((d) => d != SplitBy.none).toList();
  // Splitting by month already implies the year.
  if (dims.contains(SplitBy.month)) dims.remove(SplitBy.year);
  final seen = <SplitBy>{};
  dims.retainWhere(seen.add);

  final groups = <String, List<Item>>{};
  final labels = <String, List<String>>{};
  for (final i in included) {
    final keys = dims.map((d) => _key(i, d)).toList();
    final k = keys.map((e) => e.$1).join('|');
    groups.putIfAbsent(k, () => []).add(i);
    labels[k] = keys.map((e) => e.$2).toList();
  }

  final sections = included.map((i) => i.section).toSet();
  final files = <PlannedFile>[];
  for (final k in groups.keys.toList()..sort()) {
    final items = groups[k]!
      ..sort((a, b) {
        final da = a.date, db = b.date;
        if (da == null && db == null) return a.title.compareTo(b.title);
        if (da == null) return 1;
        if (db == null) return -1;
        return o.newestFirst ? db.compareTo(da) : da.compareTo(db);
      });
    final parts = <String>[...labels[k]!.where((l) => l.isNotEmpty)];
    // Name the section when it isn't a split dimension and there's only one.
    if (!dims.contains(SplitBy.section) && sections.length == 1 && !parts.contains(sections.first.label)) {
      parts.insert(0, sections.first.label);
    }
    // Avoid "Posts · Posts" when year falls back to the section label.
    final dedup = <String>[];
    for (final p in parts) {
      if (!dedup.contains(p)) dedup.add(p);
    }
    final title = dedup.isEmpty ? 'Archive' : dedup.join(' · ');

    // Split into parts by size.
    final limit = o.maxFileMB <= 0 ? 1 << 62 : o.maxFileMB * 1024 * 1024;
    final chunks = <List<Item>>[];
    final sizes = <int>[];
    var cur = <Item>[];
    var size = 0;
    for (final i in items) {
      final b = estimateBytes(i, o);
      if (cur.isNotEmpty && size + b > limit) {
        chunks.add(cur);
        sizes.add(size);
        cur = [];
        size = 0;
      }
      cur.add(i);
      size += b;
    }
    if (cur.isNotEmpty) {
      chunks.add(cur);
      sizes.add(size);
    }
    for (var c = 0; c < chunks.length; c++) {
      final partLabel = chunks.length > 1 ? ' (part ${c + 1} of ${chunks.length})' : '';
      final name = _sanitize('${o.titlePrefix.isEmpty ? '' : '${o.titlePrefix} '}${dedup.join(' - ')}$partLabel');
      files.add(PlannedFile(
        fileName: '$name.pdf',
        title: '$title$partLabel',
        subtitle: '',
        items: chunks[c],
        estimatedBytes: sizes[c] + 600 * 1024, // fonts and page structure
      ));
    }
  }
  // Unique names (case-insensitive file systems).
  final used = <String>{};
  for (final f in files) {
    var n = f.fileName;
    var i = 2;
    while (!used.add(n.toLowerCase())) {
      n = f.fileName.replaceFirst(RegExp(r'\.pdf$'), ' ($i).pdf');
      i++;
    }
    f.fileName = n;
  }
  for (final f in files) {
    final a = f.first, b = f.last;
    final n = f.items.length;
    final range = a == null ? '' : (a.year == b!.year && a.month == b.month ? '${monthName(a.month)} ${a.year}' : '${monthName(a.month)} ${a.year} – ${monthName(b.month)} ${b.year}');
    f.subtitle = [if (range.isNotEmpty) range, '$n ${n == 1 ? 'item' : 'items'}'].join(' · ');
  }
  return Plan(files, included.length, all.length - included.length);
}
