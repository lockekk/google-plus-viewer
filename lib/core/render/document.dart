// Lays out planned items as PDF pages.
//
// Design: one clean column, generous white space, no boxes around posts (so
// long posts flow across pages), small muted metadata, photos at full column
// width. Every photo, GIF, video and audio file is wrapped in a slot that
// records where it landed, so the in-app viewer can put a live player or a
// lightbox exactly on top of the page.

import 'dart:async';
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:vector_math/vector_math_64.dart' show Matrix4;
import 'package:pdf/widgets.dart' as pw;

import '../model.dart';
import '../options.dart';
import '../planner.dart';
import 'images.dart';
import 'text.dart';

/// Where a media item or a post landed in the PDF (top-left origin, points).
class Slot {
  Slot({required this.page, required this.x, required this.y, required this.w, required this.h, required this.kind, required this.ref, this.caption});
  final int page; // 0-based page index
  final double x, y, w, h;

  /// image, gif, video, audio, or item (the start of an item)
  final String kind;

  /// Media path inside the archive, or the item id for kind == item.
  final String ref;
  final String? caption;

  Map<String, Object?> toJson() => {'p': page, 'x': x, 'y': y, 'w': w, 'h': h, 'k': kind, 'r': ref, if (caption != null) 'c': caption};

  static Slot fromJson(Map<String, Object?> j) => Slot(
        page: (j['p'] as num).toInt(),
        x: (j['x'] as num).toDouble(),
        y: (j['y'] as num).toDouble(),
        w: (j['w'] as num).toDouble(),
        h: (j['h'] as num).toDouble(),
        kind: j['k'] as String,
        ref: j['r'] as String,
        caption: j['c'] as String?,
      );
}

class TocEntry {
  TocEntry(this.title, this.level, this.pageIndex, this.anchor);
  final String title;
  final int level;
  int pageIndex;
  final String anchor;
}

class BuildResult {
  BuildResult(this.bytes, this.slots, this.pageCount, this.toc, this.warnings, this.droppedChars);
  final Uint8List bytes;
  final List<Slot> slots;
  final int pageCount;
  final List<TocEntry> toc;
  final List<String> warnings;
  final int droppedChars;
}

/// Reads media bytes by archive path (and optionally from the web).
abstract class MediaStore {
  Future<Uint8List?> read(String path);
  Future<Uint8List?> fetch(String url) async => null;
}

class BuildCancelled implements Exception {}

// ---------------------------------------------------------------------------

class _SlotWidget extends pw.SingleChildWidget {
  _SlotWidget(this.sink, this.kind, this.ref, this.caption, {required pw.Widget child}) : super(child: child);
  final List<Slot> sink;
  final String kind;
  final String ref;
  final String? caption;

  @override
  void paint(pw.Context context) {
    super.paint(context);
    paintChild(context);
    final b = box;
    if (b == null) return;
    final m = context.canvas.getTransform();
    final s = m.storage;
    final x0 = s[0] * b.left + s[4] * b.bottom + s[12];
    final y0 = s[1] * b.left + s[5] * b.bottom + s[13];
    final w = b.width * s[0];
    final h = b.height * s[5];
    final ph = context.page.pageFormat.height;
    sink.add(Slot(page: context.pageNumber - 1, x: x0, y: ph - (y0 + h), w: w, h: h, kind: kind, ref: ref, caption: caption));
  }
}

/// Lays out its child at full width with unlimited height, and scales it down
/// if it would be taller than [maxHeight] — so no single widget can ever
/// exceed a page (which would abort the whole document).
class _FitPage extends pw.SingleChildWidget {
  _FitPage(this.maxHeight, {required pw.Widget child}) : super(child: child);
  final double maxHeight;
  double _scale = 1;

  @override
  void layout(pw.Context context, pw.BoxConstraints constraints, {bool parentUsesSize = false}) {
    child!.layout(context, pw.BoxConstraints(maxWidth: constraints.maxWidth), parentUsesSize: true);
    final b = child!.box!;
    _scale = b.height > maxHeight ? maxHeight / b.height : 1;
    box = PdfRect(0, 0, b.width * _scale, b.height * _scale);
  }

  @override
  void paint(pw.Context context) {
    super.paint(context);
    final mat = Matrix4.identity()
      ..translateByDouble(box!.left, box!.bottom, 0, 1)
      ..scaleByDouble(_scale, _scale, 1, 1);
    context.canvas
      ..saveContext()
      ..setTransform(mat);
    child!.paint(context);
    context.canvas.restoreContext();
  }
}

class _C {
  static final ink = hexColor(0x1f2328);
  static final muted = hexColor(0x59636e);
  static final faint = hexColor(0x8c959f);
  static final rule = hexColor(0xd8dee4);
  static final accent = hexColor(0x1a66d6);
  static final accentSoft = hexColor(0xe8f0fe);
  static final quote = hexColor(0xc6d4ee);
  static final card = hexColor(0xf6f8fa);
  static final dark = hexColor(0x1f2328);
  static const avatars = [0x1a73e8, 0xd93025, 0x188038, 0xe37400, 0x9334e6, 0x12863f, 0xc5221f, 0x1967d2, 0xb06000, 0x007b83];
}

const _shortMonths = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

class PdfBuilder {
  PdfBuilder(this.o, this.fonts, this.store, {this.owner});

  final ConvertOptions o;
  final FontKit fonts;
  final MediaStore store;
  final String? owner;

  final _images = <String, PreparedImage?>{};
  final _slots = <Slot>[];
  final _warnings = <String>[];

  late final double fs = o.fontSize;
  late final double margin = o.paper == PaperSize.a5 ? 40 : 54;
  late final double contentW = o.paper.width - margin * 2;
  late final double contentH = o.paper.height - margin * 2 - 40;

  late final _body = pw.TextStyle(fontSize: fs, color: _C.ink, lineSpacing: fs * 0.45);
  late final _small = pw.TextStyle(fontSize: fs * 0.84, color: _C.muted, lineSpacing: fs * 0.3);
  late final _tiny = pw.TextStyle(fontSize: fs * 0.74, color: _C.faint, lineSpacing: fs * 0.25);
  late final _name = pw.TextStyle(fontSize: fs, color: _C.ink, fontWeight: pw.FontWeight.bold);
  late final _styles = TextStyleSet(
    base: _body,
    link: _body.copyWith(color: _C.accent),
    mention: _body.copyWith(color: _C.accent),
  );
  late final _smallStyles = TextStyleSet(base: _small, link: _small.copyWith(color: _C.accent), mention: _small.copyWith(color: _C.accent));

  bool _cancelled = false;
  void cancel() => _cancelled = true;

  Future<BuildResult> build(PlannedFile file, {void Function(double fraction, String message)? onProgress}) async {
    // 1. Load and prepare images.
    final media = <Media>[];
    for (final i in file.items) {
      for (final m in i.allMedia) {
        if (m.kind == MediaKind.image) media.add(m);
      }
    }
    var n = 0;
    for (final m in media) {
      if (_cancelled) throw BuildCancelled();
      final key = _key(m);
      if (key == null || _images.containsKey(key)) continue;
      Uint8List? bytes;
      try {
        bytes = m.isLocal ? await store.read(m.path!) : (o.fetchRemote && m.remoteUrl != null ? await store.fetch(m.remoteUrl!) : null);
      } on Object catch (e) {
        _warnings.add('Could not read ${m.path ?? m.remoteUrl}: $e');
      }
      final prepared = bytes == null ? null : prepareImage(bytes, o.quality, o.gifMode);
      if (bytes != null && prepared == null) _warnings.add('Unsupported or damaged image: ${m.path ?? m.remoteUrl}');
      _images[key] = prepared;
      n++;
      if (n % 10 == 0) {
        onProgress?.call(0.5 * n / media.length, 'Preparing photos ($n of ${media.length})');
        await Future<void>.delayed(Duration.zero);
      }
    }

    // 2. Pages.
    final doc = pw.Document(
      theme: fonts.theme(fs),
      title: file.title,
      author: owner,
      creator: 'Google+ Archive Viewer',
      subject: file.subtitle,
    );
    final pageFormat = PdfPageFormat(o.paper.width, o.paper.height, marginLeft: margin, marginRight: margin, marginTop: margin - 12, marginBottom: margin - 16);
    final pageTheme = pw.PageTheme(pageFormat: pageFormat, theme: fonts.theme(fs));

    if (o.coverPage) doc.addPage(_cover(file, pageTheme));

    final chunks = _chunks(file.items);
    final toc = <TocEntry>[];
    int? lastYear;
    for (var c = 0; c < chunks.length; c++) {
      if (_cancelled) throw BuildCancelled();
      final chunk = chunks[c];
      final widgets = <pw.Widget>[];
      if (chunk.label != null) {
        final anchor = 'g$c';
        if (chunk.year != null && chunk.year != lastYear && chunk.month != null) {
          widgets.add(pw.Outline(name: 'y${chunk.year}', title: '${chunk.year}', level: 0, child: pw.SizedBox()));
          toc.add(TocEntry('${chunk.year}', 0, doc.document.pdfPageList.pages.length, 'y${chunk.year}'));
          lastYear = chunk.year;
        }
        final level = chunk.month != null ? 1 : 0;
        widgets.add(pw.Outline(name: anchor, title: chunk.label!, level: level, child: _opener(chunk)));
        toc.add(TocEntry(chunk.label!, level, doc.document.pdfPageList.pages.length, anchor));
      }
      for (var k = 0; k < chunk.items.length; k++) {
        final item = chunk.items[k];
        try {
          widgets.addAll(_item(item));
        } on Object catch (e) {
          _warnings.add('Could not lay out ${item.sourcePath}: $e');
          widgets.add(pw.Text('This item could not be shown (${item.sourcePath}).', style: _tiny));
        }
        if (k < chunk.items.length - 1) {
          widgets.add(o.onePostPerPage ? pw.NewPage() : _separator(item));
        }
      }
      doc.addPage(pw.MultiPage(
        pageTheme: pageTheme,
        maxPages: 1000000,
        header: (ctx) => _header(ctx, file),
        footer: _footer,
        build: (_) => [for (final w in widgets) w is pw.SpanningWidget && w.canSpan ? w : _FitPage(contentH, child: w)],
      ));
      onProgress?.call(0.5 + 0.4 * (c + 1) / chunks.length, 'Laying out pages (${c + 1} of ${chunks.length})');
      await Future<void>.delayed(Duration.zero);
    }

    // 3. Table of contents, inserted after the cover once page numbers are known.
    if (o.tableOfContents && toc.length > 1) {
      final rowH = fs * 2.0;
      final perPage = ((contentH - fs * 4) / rowH).floor().clamp(10, 200);
      final tocPages = (toc.length / perPage).ceil();
      final at = o.coverPage ? 1 : 0;
      for (final e in toc) {
        e.pageIndex += tocPages;
      }
      for (var pg = 0; pg < tocPages; pg++) {
        final rows = toc.skip(pg * perPage).take(perPage).toList();
        doc.addPage(_tocPage(rows, pg == 0, pageTheme, rowH), index: at + pg);
      }
    }

    onProgress?.call(0.92, 'Writing PDF');
    await Future<void>.delayed(Duration.zero);
    final bytes = await doc.save();
    final pages = doc.document.pdfPageList.pages.length;
    return BuildResult(bytes, List.of(_slots), pages, toc, _warnings, fonts.dropped);
  }

  String? _key(Media m) => m.path ?? (m.remoteUrl != null ? 'url:${m.remoteUrl}' : null);

  // ---- chunks ---------------------------------------------------------------

  List<_Chunk> _chunks(List<Item> items) {
    final out = <_Chunk>[];
    _Chunk? cur;
    for (final i in items) {
      final d = i.date;
      final dated = d != null && const {Section.posts, Section.events, Section.activity, Section.photos}.contains(i.section);
      final key = dated ? '${d.year}-${d.month}' : 's${i.section.index}';
      if (cur == null || cur.key != key) {
        cur = _Chunk(
          key,
          dated ? '${monthName(d.month)} ${d.year}' : i.section.label,
          dated ? d.year : null,
          dated ? d.month : null,
        );
        out.add(cur);
      }
      cur.items.add(i);
    }
    return out;
  }

  // ---- page furniture -------------------------------------------------------

  pw.Widget _header(pw.Context ctx, PlannedFile f) => pw.Container(
        margin: const pw.EdgeInsets.only(bottom: 18),
        child: pw.Row(children: [
          pw.Expanded(child: plain(owner == null ? f.title : '$owner · ${f.title}', _tiny, fonts, maxLines: 1)),
        ]),
      );

  pw.Widget _footer(pw.Context ctx) => pw.Container(
        alignment: pw.Alignment.centerRight,
        margin: const pw.EdgeInsets.only(top: 14),
        child: pw.Text('${ctx.pageNumber} / ${ctx.pagesCount}', style: _tiny),
      );

  pw.Page _cover(PlannedFile f, pw.PageTheme theme) {
    final sections = <String, int>{};
    for (final i in f.items) {
      final k = i.section == Section.posts ? 'posts' : i.section.label.toLowerCase();
      sections[k] = (sections[k] ?? 0) + 1;
    }
    final photos = f.items.expand((i) => i.allMedia).where((m) => m.isLocal && m.kind == MediaKind.image).length;
    final videos = f.items.expand((i) => i.allMedia).where((m) => m.isLocal && m.kind == MediaKind.video).length;
    final now = DateTime.now();
    return pw.Page(
      pageTheme: theme,
      build: (_) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Spacer(flex: 2),
          pw.Container(width: 48, height: 4, color: _C.accent),
          pw.SizedBox(height: 18),
          if (owner != null) plain(owner!, _body.copyWith(fontSize: fs * 1.2, color: _C.muted), fonts),
          pw.SizedBox(height: 6),
          plain(f.title, pw.TextStyle(fontSize: fs * 2.6, fontWeight: pw.FontWeight.bold, color: _C.ink, lineSpacing: fs * 0.3), fonts),
          pw.SizedBox(height: 10),
          plain(f.subtitle, _body.copyWith(color: _C.muted), fonts),
          pw.SizedBox(height: 28),
          pw.Wrap(spacing: 24, runSpacing: 8, children: [
            for (final e in sections.entries) _stat('${e.value}', e.key),
            if (photos > 0) _stat('$photos', 'photos'),
            if (videos > 0) _stat('$videos', 'videos'),
          ]),
          pw.Spacer(flex: 3),
          plain('Made from a Google Takeout export with Google+ Archive Viewer on ${now.year}-${_two(now.month)}-${_two(now.day)}.', _tiny, fonts),
        ],
      ),
    );
  }

  pw.Widget _stat(String value, String label) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Text(value, style: pw.TextStyle(fontSize: fs * 1.5, fontWeight: pw.FontWeight.bold, color: _C.ink)),
        plain(label, _small, fonts),
      ]);

  pw.Page _tocPage(List<TocEntry> rows, bool first, pw.PageTheme theme, double rowH) => pw.Page(
        pageTheme: theme,
        build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          if (first) ...[
            pw.Text('Contents', style: pw.TextStyle(fontSize: fs * 1.8, fontWeight: pw.FontWeight.bold, color: _C.ink)),
            pw.SizedBox(height: fs * 2),
          ] else
            pw.SizedBox(height: fs * 4),
          for (final r in rows)
            pw.Link(
              destination: r.anchor,
              child: pw.Container(
                height: rowH,
                padding: pw.EdgeInsets.only(left: r.level * 16.0),
                child: pw.Row(children: [
                  pw.Expanded(child: plain(r.title, r.level == 0 ? _name : _body, fonts, maxLines: 1)),
                  pw.Text('${r.pageIndex + 1}', style: r.level == 0 ? _name : _small),
                ]),
              ),
            ),
        ]),
      );

  pw.Widget _opener(_Chunk c) => pw.Container(
        margin: const pw.EdgeInsets.only(bottom: 18),
        padding: const pw.EdgeInsets.only(bottom: 8),
        decoration: pw.BoxDecoration(border: pw.Border(bottom: pw.BorderSide(color: _C.ink, width: 1.2))),
        child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
          pw.Expanded(child: plain(c.label!, pw.TextStyle(fontSize: fs * 1.7, fontWeight: pw.FontWeight.bold, color: _C.ink), fonts)),
          pw.Text('${c.items.length}', style: _small),
        ]),
      );

  pw.Widget _separator(Item next) => pw.Container(
        margin: const pw.EdgeInsets.symmetric(vertical: 16),
        height: 0.6,
        color: _C.rule,
      );

  // ---- shared pieces --------------------------------------------------------

  String _two(int n) => n.toString().padLeft(2, '0');

  String _date(Stamp? s, {bool withTime = true}) {
    if (s == null) return '';
    final utc = o.time == TimeDisplay.utc;
    final t = utc ? s.utc : s.wall;
    final d = '${_shortMonths[t.month - 1]} ${t.day}, ${t.year}';
    if (!withTime) return d;
    return '$d · ${_two(t.hour)}:${_two(t.minute)}${utc ? ' UTC' : ''}';
  }

  pw.Widget _avatar(String name, double d) {
    final initial = fonts.clean(name.trim().isEmpty ? '?' : String.fromCharCode(name.trim().runes.first).toUpperCase());
    final color = hexColor(_C.avatars[name.hashCode.abs() % _C.avatars.length]);
    return pw.Container(
      width: d,
      height: d,
      alignment: pw.Alignment.center,
      decoration: pw.BoxDecoration(color: color, shape: pw.BoxShape.circle),
      child: pw.Text(initial.isEmpty ? '?' : initial, style: pw.TextStyle(color: PdfColors.white, fontSize: d * 0.46, fontWeight: pw.FontWeight.bold)),
    );
  }

  pw.Widget _chip(String text) => pw.Container(
        padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: pw.BoxDecoration(color: _C.accentSoft, borderRadius: pw.BorderRadius.circular(8)),
        child: plain(text, _tiny.copyWith(color: _C.accent), fonts),
      );

  List<pw.Widget> _blocks(String html, {TextStyleSet? styles, int maxChars = 700}) =>
      htmlToBlocks(html, styles ?? _styles, fonts, maxChars: maxChars).map((b) => blockWidget(b)).toList();

  pw.Widget _gap(double h) => pw.SizedBox(height: h);

  pw.Widget _quote(pw.Widget w, {double bottom = 6}) => pw.Container(
        padding: pw.EdgeInsets.only(left: 12, bottom: bottom),
        decoration: pw.BoxDecoration(border: pw.Border(left: pw.BorderSide(color: _C.quote, width: 2.5))),
        child: w,
      );

  pw.Widget _indent(pw.Widget w, double left) => pw.Padding(padding: pw.EdgeInsets.only(left: left), child: w);

  // ---- media ----------------------------------------------------------------

  /// One media item sized to fit [maxW] × [maxH].
  pw.Widget _media(Media m, double maxW, double maxH, {bool cell = false}) {
    switch (m.kind) {
      case MediaKind.video:
        return _videoCard(m, maxW, maxH);
      case MediaKind.audio:
        return _audioCard(m, maxW);
      case MediaKind.image:
        break;
    }
    final key = _key(m);
    final img = key == null ? null : _images[key];
    if (img == null) return m.isLocal || m.isMissing ? _missing(m, maxW) : _remote(m, maxW);
    var w = maxW, h = maxW / img.aspect;
    if (h > maxH) {
      h = maxH;
      w = h * img.aspect;
    }
    pw.Widget picture;
    if (img.animated && img.frames.isNotEmpty) {
      final fw = (maxW - 6 * img.frames.length) / (img.frames.length + 1);
      final fh = (fw / img.aspect).clamp(10.0, maxH);
      picture = pw.Row(children: [
        for (final p in [img.provider, ...img.frames]) pw.Padding(padding: const pw.EdgeInsets.only(right: 6), child: pw.Image(p, width: fw, height: fh, fit: pw.BoxFit.contain)),
      ]);
    } else {
      picture = pw.Image(img.provider, width: w, height: h, fit: pw.BoxFit.contain);
    }
    final slot = m.isLocal
        ? _SlotWidget(_slots, img.animated ? 'gif' : 'image', m.path!, m.caption, child: picture)
        : picture;
    pw.Widget framed = slot;
    if (img.animated) {
      framed = pw.Stack(children: [
        slot,
        pw.Positioned(left: 6, top: 6, child: pw.Container(
          padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
          decoration: pw.BoxDecoration(color: PdfColor(0, 0, 0, 0.6), borderRadius: pw.BorderRadius.circular(3)),
          child: pw.Text('GIF', style: pw.TextStyle(color: PdfColors.white, fontSize: fs * 0.7, fontWeight: pw.FontWeight.bold)),
        )),
      ]);
    }
    if (cell) {
      framed = pw.Container(width: maxW, height: maxH, alignment: pw.Alignment.center, color: _C.card, child: framed);
    }
    if (m.linkUrl != null && !m.isLocal) framed = pw.UrlLink(destination: m.linkUrl!, child: framed);
    return framed;
  }

  pw.Widget _caption(Media m) => m.caption == null || m.caption!.trim().isEmpty
      ? pw.SizedBox()
      : pw.Padding(padding: const pw.EdgeInsets.only(top: 4), child: plain(m.caption!, _small, fonts));

  pw.Widget _missing(Media m, double maxW) => pw.Container(
        width: maxW,
        padding: const pw.EdgeInsets.all(10),
        decoration: pw.BoxDecoration(color: _C.card, borderRadius: pw.BorderRadius.circular(4), border: pw.Border.all(color: _C.rule, width: 0.6)),
        child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          // A library file goes missing when the user deletes it in the viewer.
          plain(m.isLocal ? 'Deleted' : 'This photo is not in the archive', _small, fonts),
          if ((m.ref ?? '').isNotEmpty) plain(Uri.decodeFull(m.ref!.split('/').last), _tiny, fonts, maxLines: 1),
        ]),
      );

  pw.Widget _remote(Media m, double maxW) {
    final url = m.remoteUrl ?? '';
    final host = Uri.tryParse(url)?.host ?? '';
    return pw.UrlLink(
      destination: url.isEmpty ? 'about:blank' : url,
      child: pw.Container(
        width: maxW,
        padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: pw.BoxDecoration(color: _C.card, borderRadius: pw.BorderRadius.circular(4)),
        child: pw.Row(children: [
          plain('🖼  ', _small, fonts),
          pw.Expanded(child: plain('Photo hosted online${host.isEmpty ? '' : ' at $host'}, not in the archive', _small, fonts, maxLines: 1)),
        ]),
      ),
    );
  }

  pw.Widget _videoCard(Media m, double maxW, double maxH) {
    final w = maxW;
    final h = (w * 9 / 16).clamp(80.0, maxH * 0.8);
    final name = m.path?.split('/').last ?? '';
    final label = m.caption ?? (m.isLocal ? name : 'Video');
    final card = pw.Container(
      width: w,
      height: h,
      decoration: pw.BoxDecoration(color: _C.dark, borderRadius: pw.BorderRadius.circular(6)),
      child: pw.Stack(children: [
        pw.Center(
          child: pw.Container(
            width: 46,
            height: 46,
            alignment: pw.Alignment.center,
            decoration: pw.BoxDecoration(color: PdfColor(1, 1, 1, 0.18), shape: pw.BoxShape.circle),
            child: plain('▶', pw.TextStyle(color: PdfColors.white, fontSize: 20), fonts),
          ),
        ),
        pw.Positioned(
          left: 12,
          right: 12,
          bottom: 10,
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            plain(label, pw.TextStyle(color: PdfColors.white, fontSize: fs * 0.86), fonts, maxLines: 2),
            plain(m.isLocal ? 'Video · ${_mb(m.size)} · plays in Google+ Archive Viewer' : 'Online video${m.linkUrl != null ? ' · ${Uri.tryParse(m.linkUrl!)?.host ?? ''}' : ''}', pw.TextStyle(color: PdfColor(1, 1, 1, 0.7), fontSize: fs * 0.72), fonts, maxLines: 1),
          ]),
        ),
      ]),
    );
    if (m.isLocal) return _SlotWidget(_slots, 'video', m.path!, m.caption, child: card);
    final link = m.linkUrl ?? m.remoteUrl;
    return link == null ? card : pw.UrlLink(destination: link, child: card);
  }

  pw.Widget _audioCard(Media m, double maxW) {
    final name = m.path?.split('/').last ?? m.remoteUrl ?? 'Audio';
    final card = pw.Container(
      width: maxW,
      height: 44,
      padding: const pw.EdgeInsets.symmetric(horizontal: 12),
      decoration: pw.BoxDecoration(color: _C.card, borderRadius: pw.BorderRadius.circular(22), border: pw.Border.all(color: _C.rule, width: 0.6)),
      child: pw.Row(children: [
        plain('♪', pw.TextStyle(fontSize: 16, color: _C.accent), fonts),
        pw.SizedBox(width: 10),
        pw.Expanded(child: plain(m.caption ?? name, _small, fonts, maxLines: 1)),
        if (m.isLocal) pw.Text(_mb(m.size), style: _tiny),
      ]),
    );
    return m.isLocal ? _SlotWidget(_slots, 'audio', m.path!, m.caption, child: card) : card;
  }

  String _mb(int b) => b >= 1 << 20 ? '${(b / (1 << 20)).toStringAsFixed(1)} MB' : '${(b / 1024).ceil()} KB';

  /// Rows of media for a post: one large, or a grid.
  List<pw.Widget> _mediaRows(List<Media> media, double width, {double? maxH}) {
    final out = <pw.Widget>[];
    final singleH = maxH ?? contentH * 0.62;
    final visual = media.where((m) => m.kind == MediaKind.image).toList();
    final others = media.where((m) => m.kind != MediaKind.image).toList();
    for (final m in others) {
      out.add(_gap(8));
      out.add(_media(m, width, singleH));
      out.add(_caption(m));
    }
    if (visual.isEmpty) return out;
    if (visual.length == 1 || o.albumLayout == AlbumLayout.fullWidth) {
      for (final m in visual) {
        out.add(_gap(8));
        out.add(_media(m, width, singleH));
        if (m.caption != null) out.add(_caption(m));
      }
      return out;
    }
    // First photo large, the rest two per row.
    var rest = visual;
    if (visual.length >= 3 && visual.length.isOdd) {
      out.add(_gap(8));
      out.add(_media(visual.first, width, singleH));
      rest = visual.sublist(1);
    }
    const gap = 6.0;
    final cw = (width - gap) / 2;
    final ch = (cw * 0.8).clamp(60.0, singleH);
    for (var i = 0; i < rest.length; i += 2) {
      out.add(_gap(i == 0 ? 8 : gap));
      out.add(pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [_media(rest[i], cw, ch, cell: true), _caption(rest[i])]),
        pw.SizedBox(width: gap),
        if (i + 1 < rest.length) pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [_media(rest[i + 1], cw, ch, cell: true), _caption(rest[i + 1])]),
      ]));
    }
    return out;
  }

  pw.Widget _linkCard(LinkCard l, double width) {
    final key = l.image == null ? null : _key(l.image!);
    final img = key == null ? null : _images[key];
    final host = Uri.tryParse(l.url)?.host ?? l.url;
    return pw.UrlLink(
      destination: l.url,
      child: pw.Container(
        width: width,
        padding: const pw.EdgeInsets.all(10),
        decoration: pw.BoxDecoration(borderRadius: pw.BorderRadius.circular(6), border: pw.Border.all(color: _C.rule, width: 0.7)),
        child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          if (img != null) ...[
            pw.Container(width: 64, height: 64, color: _C.card, child: pw.Image(img.provider, fit: pw.BoxFit.cover)),
            pw.SizedBox(width: 10),
          ],
          pw.Expanded(
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              plain(l.title ?? host, _name.copyWith(fontSize: fs * 0.92), fonts, maxLines: 2),
              if (l.description != null) ...[pw.SizedBox(height: 2), plain(l.description!, _small, fonts, maxLines: 3)],
              pw.SizedBox(height: 3),
              plain(host, _tiny.copyWith(color: _C.accent), fonts, maxLines: 1),
            ]),
          ),
        ]),
      ),
    );
  }

  pw.Widget _entityCard(EntityCard e, double width) {
    final key = e.cover == null ? null : _key(e.cover!);
    final img = key == null ? null : _images[key];
    final card = pw.Container(
      width: width,
      decoration: pw.BoxDecoration(borderRadius: pw.BorderRadius.circular(6), border: pw.Border.all(color: _C.rule, width: 0.7)),
      child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        if (img != null) pw.Image(img.provider, width: width, height: (width / img.aspect).clamp(40, 160), fit: pw.BoxFit.cover),
        pw.Padding(
          padding: const pw.EdgeInsets.all(10),
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            plain(e.title ?? '', _name, fonts, maxLines: 2),
            if (e.subtitle != null) plain(e.subtitle!, _small, fonts),
          ]),
        ),
      ]),
    );
    return e.url == null ? card : pw.UrlLink(destination: e.url!, child: card);
  }

  pw.Widget _place(Place p) {
    final row = pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      plain('📍 ', _small, fonts),
      pw.Expanded(
        child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          if (p.name != null) plain(p.name!, _small.copyWith(color: _C.ink), fonts),
          if (p.address != null) plain(p.address!, _tiny, fonts),
        ]),
      ),
    ]);
    return p.url == null ? row : pw.UrlLink(destination: p.url!, child: row);
  }

  List<pw.Widget> _poll(Poll poll, double width) {
    final out = <pw.Widget>[];
    if (poll.image != null) {
      out.add(_gap(6));
      out.add(_media(poll.image!, width, contentH * 0.4));
    }
    for (final c in poll.choices) {
      final pct = (c.percent ?? 0).clamp(0, 100) / 100;
      out.add(_gap(5));
      out.add(pw.Container(
        width: width,
        height: fs * 2.3,
        decoration: pw.BoxDecoration(borderRadius: pw.BorderRadius.circular(4), border: pw.Border.all(color: _C.rule, width: 0.6)),
        child: pw.Stack(children: [
          pw.Positioned(left: 0, top: 0, bottom: 0, child: pw.Container(width: width * pct, color: _C.accentSoft)),
          pw.Positioned.fill(
            child: pw.Padding(
              padding: const pw.EdgeInsets.symmetric(horizontal: 10),
              child: pw.Row(children: [
                if (c.selected) plain('✓ ', _body.copyWith(color: _C.accent), fonts),
                pw.Expanded(child: plain(c.text, _body, fonts, maxLines: 1)),
                pw.Text('${c.percent == null ? '' : '${c.percent!.round()}%'}${c.votes == null ? '' : '  ·  ${c.votes}'}', style: _small),
              ]),
            ),
          ),
        ]),
      ));
    }
    if (poll.totalVotes != null) {
      out.add(_gap(4));
      out.add(plain('${poll.totalVotes} votes in total', _tiny, fonts));
    }
    if (o.showPeople) {
      for (final c in poll.choices.where((c) => c.voters.isNotEmpty)) {
        out.add(_gap(3));
        out.addAll(htmlToBlocks('<b>${_esc(c.text)}:</b> ${_esc(c.voters.map((p) => p.name).join(', '))}', TextStyleSet(base: _tiny, link: _tiny, mention: _tiny), fonts).map(blockWidget));
      }
    }
    return out;
  }

  String _esc(String s) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');

  // ---- items ----------------------------------------------------------------

  List<pw.Widget> _item(Item i) {
    final w = switch (i) {
      PostItem p => _post(p),
      EventItem e => _event(e),
      ActivityItem a => _activity(a),
      CommunityItem c => _community(c),
      CollectionItem c => _collection(c),
      PhotoGroupItem g => _photoGroup(g),
      BookmarksItem b => _bookmarks(b),
      CircleItem c => _circle(c),
      _ => <pw.Widget>[],
    };
    if (w.isEmpty) return w;
    // Mark where the item starts, for "jump to post" in the viewer.
    w[0] = _SlotWidget(_slots, 'item', i.id, null, child: w[0]);
    return w;
  }

  pw.Widget _postHeader(Person author, Stamp? date, {String? url, String? sub, String? chip}) {
    final dateText = _date(date);
    final meta = [if (dateText.isNotEmpty) dateText, if (sub != null && sub.isNotEmpty) sub].join('  ·  ');
    return pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.center, children: [
      _avatar(author.name, 30),
      pw.SizedBox(width: 10),
      pw.Expanded(
        child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          plain(author.name, _name, fonts, maxLines: 1),
          pw.SizedBox(height: 1),
          plain(meta, _small, fonts, url: o.showLinks ? url : null, maxLines: 2),
        ]),
      ),
      if (chip != null) _chip(chip),
    ]);
  }

  List<pw.Widget> _post(PostItem p) {
    final out = <pw.Widget>[];
    final edited = p.updated != null && p.date != null && p.updated!.utc.difference(p.date!.utc).inMinutes.abs() > 2 ? 'edited ${_date(p.updated, withTime: false)}' : null;
    final sub = [if (o.showAudience) p.audience.bucket, if (edited != null) edited].join('  ·  ');
    final header = _postHeader(p.author, p.date, url: p.url, sub: sub, chip: p.type == 'Text' ? null : p.type);
    final blocks = _blocks(p.html);

    // Keep the header with the start of the text.
    if (blocks.isNotEmpty) {
      out.add(pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [header, _gap(10), blocks.first]));
      out.addAll(blocks.skip(1));
    } else {
      out.add(header);
    }
    if (p.kindNote != null) {
      out.add(_gap(4));
      out.add(plain(p.kindNote!, _small, fonts));
    }

    if (p.reshare != null) {
      final r = p.reshare!;
      out.add(_gap(10));
      final qw = contentW - 14.5;
      final inner = <pw.Widget>[
        plain('Reshared from ${r.author?.name ?? 'someone'}', _small.copyWith(color: _C.accent), fonts, url: o.showLinks ? r.url : null),
        _gap(4),
        ..._blocks(r.html),
        ..._mediaRows(r.media, qw, maxH: contentH * 0.55),
        if (r.link != null) ...[_gap(8), _linkCard(r.link!, qw)],
        if (r.entity != null) ...[_gap(8), _entityCard(r.entity!, qw)],
        if (r.place != null) ...[_gap(8), _place(r.place!)],
      ];
      for (var k = 0; k < inner.length; k++) {
        out.add(_quote(inner[k], bottom: k == inner.length - 1 ? 2 : 0));
      }
    }

    out.addAll(_mediaRows(p.media, contentW));
    if (p.link != null) out..add(_gap(10))..add(_linkCard(p.link!, contentW));
    if (p.entity != null) out..add(_gap(10))..add(_entityCard(p.entity!, contentW));
    if (p.poll != null) out.addAll(_poll(p.poll!, contentW));
    if (p.place != null) out..add(_gap(10))..add(_place(p.place!));

    // Engagement and audience.
    final counts = [
      if (p.plusOners.isNotEmpty) '+1  ${p.plusOners.length}',
      if (p.resharers.isNotEmpty) 'Reshared  ${p.resharers.length}',
      if (p.comments.isNotEmpty) 'Comments  ${p.comments.length}',
    ];
    if (counts.isNotEmpty) {
      out.add(_gap(10));
      out.add(plain(counts.join('     '), _small, fonts));
    }
    if (o.showPlusOnes && o.showPeople) {
      if (p.plusOners.isNotEmpty) out.addAll(_names('+1\'d by', p.plusOners));
      if (p.resharers.isNotEmpty) out.addAll(_names('Reshared by', p.resharers));
    }
    if (o.showAudience && o.showPeople) {
      final d = p.audience.describe();
      if (d.isNotEmpty) out.addAll(_names('Shared with', const [], text: d));
    }

    if (o.showComments && p.comments.isNotEmpty) {
      out.add(_gap(12));
      for (final c in p.comments) {
        out.addAll(_comment(c));
      }
    }
    return out;
  }

  List<pw.Widget> _names(String label, List<Person> people, {String? text}) {
    final t = text ?? people.map((p) => p.name).join(', ');
    return [
      _gap(3),
      ...htmlToBlocks('<b>${_esc(label)}</b>  ${_esc(t)}', TextStyleSet(base: _tiny, link: _tiny, mention: _tiny), fonts, maxChars: 900).map(blockWidget),
    ];
  }

  List<pw.Widget> _comment(Comment c, {double indent = 0}) {
    const av = 20.0, gap = 8.0;
    final blocks = htmlToBlocks(c.html, _smallStyles.copyWith(_C.ink), fonts, maxChars: 500).map(blockWidget).toList();
    final head = pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      _avatar(c.author.name, av),
      pw.SizedBox(width: gap),
      pw.Expanded(
        child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Row(children: [
            pw.Flexible(child: plain(c.author.name, _small.copyWith(color: _C.ink, fontWeight: pw.FontWeight.bold), fonts, maxLines: 1)),
            pw.SizedBox(width: 6),
            pw.Text(_date(c.time), style: _tiny),
          ]),
          if (blocks.isNotEmpty) ...[pw.SizedBox(height: 2), blocks.first],
        ]),
      ),
    ]);
    final out = <pw.Widget>[_gap(8), _indent(head, indent)];
    for (final b in blocks.skip(1)) {
      out.add(_indent(b, indent + av + gap));
    }
    final w = contentW - indent - av - gap;
    for (final r in _mediaRows(c.media, w, maxH: contentH * 0.35)) {
      out.add(_indent(r, indent + av + gap));
    }
    if (c.link != null) out..add(_gap(4))..add(_indent(_linkCard(c.link!, w), indent + av + gap));
    return out;
  }

  List<pw.Widget> _event(EventItem e) {
    final out = <pw.Widget>[];
    final cover = e.cover == null ? null : _images[_key(e.cover!)];
    out.add(pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      pw.Row(children: [_chip('Event'), if (e.visibility != null) ...[pw.SizedBox(width: 6), plain(e.visibility!, _tiny, fonts)]]),
      _gap(6),
      plain(e.name, pw.TextStyle(fontSize: fs * 1.35, fontWeight: pw.FontWeight.bold, color: _C.ink), fonts, url: o.showLinks ? e.url : null),
      _gap(4),
      plain('📅  ${_date(e.date)}', _small, fonts),
    ]));
    if (cover != null) {
      out.add(_gap(8));
      out.add(pw.Image(cover.provider, width: contentW, height: (contentW / cover.aspect).clamp(40, contentH * 0.4), fit: pw.BoxFit.cover));
    }
    if (e.place != null) out..add(_gap(6))..add(_place(e.place!));
    if (e.creator != null) {
      out.add(_gap(4));
      out.add(plain('Created by ${e.creator!.name}${e.created == null ? '' : ' on ${_date(e.created, withTime: false)}'}', _small, fonts));
    }
    if (e.descriptionHtml.isNotEmpty) {
      out.add(_gap(10));
      out.addAll(_blocks(e.descriptionHtml));
    }
    if (e.guests.isNotEmpty) {
      final byStatus = <String, List<Person>>{};
      for (final g in e.guests) {
        byStatus.putIfAbsent(g.status.isEmpty ? 'Guests' : g.status, () => []).add(g.person);
      }
      out.add(_gap(8));
      for (final s in byStatus.entries) {
        if (o.showPeople) {
          out.addAll(_names('${s.key} (${s.value.length})', s.value));
        } else {
          out.add(plain('${s.key}: ${s.value.length}', _tiny, fonts));
        }
      }
    }
    out.addAll(_mediaRows(e.photos, contentW));
    if (o.showComments && e.stream.isNotEmpty) {
      out.add(_gap(12));
      for (final c in e.stream) {
        out.addAll(_comment(c));
      }
    }
    return out;
  }

  List<pw.Widget> _activity(ActivityItem a) {
    final out = <pw.Widget>[
      pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Expanded(child: plain(a.heading, _small.copyWith(color: _C.ink, fontWeight: pw.FontWeight.bold), fonts, url: o.showLinks ? a.url : null)),
        pw.SizedBox(width: 8),
        pw.Text(_date(a.date), style: _tiny),
      ]),
    ];
    final blocks = htmlToBlocks(a.html, _smallStyles.copyWith(_C.ink), fonts, maxChars: 600).map(blockWidget);
    if (blocks.isNotEmpty) out.add(_gap(2));
    out.addAll(blocks);
    if (o.showAudience && a.audience != null && a.audience!.isNotEmpty && o.showPeople) {
      out.addAll(_names('Shared with', const [], text: a.audience));
    }
    return out;
  }

  List<pw.Widget> _facts(List<MapEntry<String, String>> facts) => [
        for (final f in facts) ...[
          _gap(2),
          plain(f.key.isEmpty ? f.value : '${f.key}:  ${f.value}', _small, fonts),
        ],
      ];

  List<pw.Widget> _community(CommunityItem c) {
    final out = <pw.Widget>[
      pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        _chip('Community'),
        _gap(6),
        plain(c.name, pw.TextStyle(fontSize: fs * 1.35, fontWeight: pw.FontWeight.bold, color: _C.ink), fonts, url: o.showLinks ? c.url : null),
      ]),
    ];
    if (c.banner != null) out.addAll(_mediaRows([c.banner!], contentW, maxH: contentH * 0.35));
    out.add(_gap(6));
    out.addAll(_facts(c.facts));
    if (c.categories.isNotEmpty) out..add(_gap(4))..add(plain('Categories:  ${c.categories.join(', ')}', _small, fonts));
    if (c.memberCounts.isNotEmpty) {
      out.add(_gap(4));
      out.add(plain(c.memberCounts.entries.map((e) => '${e.key} ${e.value}').join('   ·   '), _small, fonts));
    }
    if (c.postUrls.isNotEmpty) {
      out.add(_gap(10));
      out.add(plain('Posts in this community (${c.postUrls.length} links)', _small.copyWith(color: _C.ink, fontWeight: pw.FontWeight.bold), fonts));
      for (final u in c.postUrls) {
        out.add(plain(u, _tiny.copyWith(color: _C.accent), fonts, url: o.showLinks ? u : null, maxLines: 1));
      }
    }
    return out;
  }

  List<pw.Widget> _collection(CollectionItem c) {
    final out = <pw.Widget>[
      pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        _chip('Collection'),
        _gap(6),
        plain(c.name, pw.TextStyle(fontSize: fs * 1.35, fontWeight: pw.FontWeight.bold, color: _C.ink), fonts, url: o.showLinks ? c.url : null),
        if (c.audience != null) ...[_gap(2), plain('Shared with ${c.audience}', _small, fonts)],
      ]),
    ];
    if (c.cover != null) out.addAll(_mediaRows([c.cover!], contentW, maxH: contentH * 0.35));
    out.addAll(_facts(c.facts));
    return out;
  }

  List<pw.Widget> _photoGroup(PhotoGroupItem g) {
    final out = <pw.Widget>[
      pw.Row(children: [
        pw.Expanded(child: plain(g.album, _name.copyWith(fontSize: fs * 1.15), fonts)),
        pw.Text('${g.photos.length} ${g.photos.length == 1 ? 'file' : 'files'}${g.date == null ? '' : '  ·  ${_date(g.date, withTime: false)}'}', style: _small),
      ]),
    ];
    out.addAll(_mediaRows(g.photos, contentW));
    return out;
  }

  List<pw.Widget> _bookmarks(BookmarksItem b) => [
        plain(b.name, _name.copyWith(fontSize: fs * 1.15), fonts),
        for (final m in b.bookmarks) ...[
          _gap(5),
          pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Expanded(
              child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                plain(m.title, _small.copyWith(color: _C.ink), fonts, url: m.url),
                plain(m.url, _tiny.copyWith(color: _C.accent), fonts, url: m.url, maxLines: 1),
              ]),
            ),
            if (m.added != null) pw.Text(_date(m.added, withTime: false), style: _tiny),
          ]),
        ],
      ];

  List<pw.Widget> _circle(CircleItem c) => [
        pw.Row(children: [
          pw.Expanded(child: plain(c.name, _name.copyWith(fontSize: fs * 1.15), fonts)),
          pw.Text('${c.members.length} people', style: _small),
        ]),
        if (o.showPeople && c.members.isNotEmpty) ..._names('', c.members),
      ];
}

class _Chunk {
  _Chunk(this.key, this.label, this.year, this.month);
  final String key;
  final String? label;
  final int? year;
  final int? month;
  final items = <Item>[];
}

extension on TextStyleSet {
  TextStyleSet copyWith(PdfColor color) => TextStyleSet(base: base.copyWith(color: color), link: link, mention: mention);
}
