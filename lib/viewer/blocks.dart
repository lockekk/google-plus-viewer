// Items as a flat list of layout blocks. Text blocks can break across pages
// at line boundaries; every other block is a fixed-size box.

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../core/model.dart';
import '../core/options.dart';
import '../core/planner.dart';
import '../core/rich.dart';
import 'media_tiles.dart';
import 'style.dart';

/// What a block needs while it is on screen.
abstract class ViewerScope {
  VStyle get style;
  String diskPath(String archivePath);
  GestureRecognizer link(String url);
  void openMedia(Media m, List<Media> siblings);
  bool isHidden(String itemId);
  void toggleHidden(String itemId);
  bool isDeleted(String archivePath);
  double get zoom;

  /// A tap recognizer that runs [f] (kept alive with the page).
  GestureRecognizer tap(VoidCallback f);

  /// Opens search for everything [name] was part of.
  void findPerson(String name);

  /// Opens a content search for [text].
  void findText(String text);

  /// Folds or unfolds a long post.
  void toggleFold(String itemId);
}

abstract class VBlock {
  VBlock({this.indent = 0, this.quote = false, this.keepWithNext = false});
  double indent;
  bool quote;
  bool keepWithNext;

  /// Set on the first block of an item.
  String? itemId;
  double get height;
}

class VGap extends VBlock {
  VGap(this.h, {super.quote});
  final double h;
  @override
  double get height => h;
}

class VBox extends VBlock {
  VBox(this.h, this.build, {super.indent, super.quote, super.keepWithNext});
  final double h;
  final Widget Function(ViewerScope s) build;
  @override
  double get height => h;
}

class VText extends VBlock {
  VText(this.runs, this.base, this.width, {super.indent, super.quote, super.keepWithNext, this.maxLines}) {
    _painter = TextPainter(text: span(null), textDirection: TextDirection.ltr, textScaler: TextScaler.noScaling, maxLines: maxLines, ellipsis: maxLines == null ? null : '…')..layout(maxWidth: width);
    var acc = 0.0;
    for (final l in _painter.computeLineMetrics()) {
      acc += l.height;
      lineBottoms.add(acc);
    }
    _h = _painter.height;
    _painter.dispose();
  }

  final List<RichRun> runs;
  final TextStyle base;
  final double width;
  final int? maxLines;
  late final TextPainter _painter;
  late final double _h;
  final lineBottoms = <double>[];

  @override
  double get height => _h;

  /// Height of the most lines that fit in [space], or 0.
  double fitLines(double from, double space) {
    var best = 0.0;
    for (final b in lineBottoms) {
      if (b <= from) continue;
      if (b - from <= space + 0.01) {
        best = b - from;
      } else {
        break;
      }
    }
    return best;
  }

  InlineSpan span(ViewerScope? scope) => TextSpan(
        style: base,
        children: [
          for (final r in runs)
            TextSpan(
              text: r.text,
              style: TextStyle(
                fontWeight: r.bold ? FontWeight.w700 : null,
                fontStyle: r.italic ? FontStyle.italic : null,
                decoration: r.strike ? TextDecoration.lineThrough : (r.underline ? TextDecoration.underline : null),
                color: r.url != null || r.mention || r.person != null ? VStyle.accent : null,
              ),
              recognizer: scope == null
                  ? null
                  : r.person != null && r.person!.isNotEmpty
                      ? scope.tap(() => scope.findPerson(r.person!))
                      : r.tag != null && r.tag!.isNotEmpty
                          ? scope.tap(() => scope.findText('#${r.tag}'))
                          : r.url != null && r.url!.isNotEmpty
                              ? scope.link(r.url!)
                              : null,
              mouseCursor: r.url != null || r.person != null || r.tag != null ? SystemMouseCursors.click : null,
            ),
        ],
      );
}

// ---------------------------------------------------------------------------

String _two(int n) => n.toString().padLeft(2, '0');
const _shortMonths = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// Post text longer than this many lines is folded (when folding is on)...
const foldOver = 20;

/// ...to its first this many lines, with "Show more" under it.
const foldTo = 10;

class BlockBuilder {
  BlockBuilder(this.st, this.o, {required this.hidden, required this.showHidden, this.folded});
  final VStyle st;
  final ConvertOptions o;
  final Set<String> hidden;

  /// Show hidden posts as a slim bar (true) or leave them out (false).
  final bool showHidden;

  /// Whether a long post is folded; null never folds.
  final bool Function(String id)? folded;

  /// Posts with text long enough to fold, as found while building.
  final long = <String>{};

  double get w => st.contentW;
  double get maxMediaH => st.availH * 0.62;

  String date(Stamp? s, {bool time = true}) {
    if (s == null) return '';
    final utc = o.time == TimeDisplay.utc;
    final t = utc ? s.utc : s.wall;
    final d = '${_shortMonths[t.month - 1]} ${t.day}, ${t.year}';
    return time ? '$d · ${_two(t.hour)}:${_two(t.minute)}${utc ? ' UTC' : ''}' : d;
  }

  List<RichRun> _plain(String s, {bool bold = false, String? url}) => [RichRun(s, bold: bold, url: url)];

  VText text(String html, {TextStyle? style, double indent = 0, bool quote = false, double? width}) =>
      VText(parseRich(html), style ?? st.body, width ?? (w - indent - (quote ? 14 : 0)), indent: indent + (quote ? 14 : 0), quote: quote);

  VText line(String s, TextStyle style, {double indent = 0, bool quote = false, int? maxLines, String? url}) =>
      VText(_plain(s, url: url), style, w - indent - (quote ? 14 : 0), indent: indent + (quote ? 14 : 0), quote: quote, maxLines: maxLines);

  /// "Label  Name, Name, …" where each name searches for that person.
  VText names(String label, List<Person> people, {List<String> before = const [], double indent = 0}) => VText([
        RichRun('$label  ', bold: true),
        for (final (i, t) in before.indexed) RichRun(i == 0 ? t : ', $t'),
        for (final (i, p) in people.indexed) ...[
          if (i > 0 || before.isNotEmpty) RichRun(', '),
          RichRun(p.name, person: p.name),
        ],
      ], st.tiny, w - indent, indent: indent);

  /// [prefix] followed by a name that searches for that person.
  VText personLine(String prefix, Person p, TextStyle style, {String suffix = '', bool quote = false}) =>
      VText([RichRun(prefix), RichRun(p.name, person: p.name), if (suffix.isNotEmpty) RichRun(suffix)], style, w - (quote ? 14 : 0), indent: quote ? 14 : 0, quote: quote);

  /// A month or section heading with "44 posts" (or events, entries, items).
  List<VBlock> opener(String label, int count, {String unit = 'items'}) => [
        VBox(56, (s) => Container(
              alignment: Alignment.bottomLeft,
              padding: const EdgeInsets.only(bottom: 8),
              margin: const EdgeInsets.only(bottom: 14),
              decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: VStyle.ink, width: 1.2))),
              child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Expanded(child: Text(label, style: st.opener, maxLines: 1, overflow: TextOverflow.ellipsis)),
                Text('$count ${count == 1 ? unit.replaceFirst(RegExp(r's$'), '') : unit}', style: st.small),
              ]),
            ), keepWithNext: true),
      ];

  VBlock separator() => VBox(33, (s) => Center(child: Container(height: 0.6, color: VStyle.rule)));

  List<VBlock> item(Item i) {
    if (i is PostItem && hidden.contains(i.id)) {
      if (!showHidden) return const [];
      final b = VBox(30, (s) => HiddenBar(item: i, date: date(i.date, time: false), scope: s));
      return [b..itemId = i.id];
    }
    final out = switch (i) {
      PostItem p => _post(p),
      EventItem e => _event(e),
      ActivityItem a => _activity(a),
      CommunityItem c => _community(c),
      CollectionItem c => _collection(c),
      PhotoGroupItem g => _photos(g),
      BookmarksItem b => _bookmarks(b),
      CircleItem c => _circle(c),
      _ => <VBlock>[],
    };
    if (out.isNotEmpty) out.first.itemId = i.id;
    return out;
  }

  // ---- media ----------------------------------------------------------------

  double _aspect(Media m) {
    if (m.width != null && m.height != null && m.width! > 0 && m.height! > 0) return m.width! / m.height!;
    return m.kind == MediaKind.video ? 16 / 9 : 4 / 3;
  }

  List<VBlock> media(List<Media> list, {double indent = 0, bool quote = false, double? maxH}) {
    final out = <VBlock>[];
    final width = w - indent - (quote ? 14 : 0);
    final ind = indent + (quote ? 14 : 0);
    final mh = maxH ?? maxMediaH;
    final visual = list.where((m) => m.kind == MediaKind.image).toList();
    for (final m in list.where((m) => m.kind != MediaKind.image)) {
      out.add(VGap(8, quote: quote));
      if (m.kind == MediaKind.audio) {
        out.add(VBox(44, (s) => AudioTile(media: m, scope: s), indent: ind, quote: quote));
      } else {
        final h = (width / _aspect(m)).clamp(80.0, mh);
        out.add(VBox(h, (s) => VideoTile(media: m, width: width, height: h, scope: s), indent: ind, quote: quote));
      }
      if (m.caption != null) out.add(line(m.caption!, st.small, indent: indent, quote: quote));
    }
    if (visual.isEmpty) return out;

    VBox single(Media m) {
      final a = _aspect(m);
      var iw = width, ih = width / a;
      if (ih > mh) {
        ih = mh;
        iw = ih * a;
      }
      if (!m.isLocal) ih = 34;
      return VBox(ih, (s) => Align(alignment: Alignment.topLeft, child: MediaTile(media: m, siblings: visual, width: m.isLocal ? iw : width, height: ih, scope: s)), indent: ind, quote: quote);
    }

    if (visual.length == 1 || o.albumLayout == AlbumLayout.fullWidth) {
      for (final m in visual) {
        out.add(VGap(8, quote: quote));
        out.add(single(m));
        if (m.caption != null) out..add(VGap(4, quote: quote))..add(line(m.caption!, st.small, indent: indent, quote: quote));
      }
      return out;
    }
    var rest = visual;
    if (visual.length >= 3 && visual.length.isOdd) {
      out.add(VGap(8, quote: quote));
      out.add(single(visual.first));
      rest = visual.sublist(1);
    }
    const gap = 6.0;
    final cw = (width - gap) / 2;
    final ch = (cw * 0.8).clamp(60.0, mh);
    for (var k = 0; k < rest.length; k += 2) {
      out.add(VGap(k == 0 ? 8 : gap, quote: quote));
      final a = rest[k];
      final b = k + 1 < rest.length ? rest[k + 1] : null;
      out.add(VBox(ch, (s) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            MediaTile(media: a, siblings: visual, width: cw, height: ch, scope: s, cell: true),
            const SizedBox(width: gap),
            if (b != null) MediaTile(media: b, siblings: visual, width: cw, height: ch, scope: s, cell: true),
          ]), indent: ind, quote: quote));
    }
    return out;
  }

  VBlock linkCard(LinkCard l, {double indent = 0, bool quote = false}) {
    final width = w - indent - (quote ? 14 : 0);
    return VBox(l.description == null ? 70 : 88, (s) => LinkCardTile(card: l, width: width, scope: s), indent: indent + (quote ? 14 : 0), quote: quote);
  }

  VBlock entityCard(EntityCard e, {bool quote = false}) {
    final width = w - (quote ? 14 : 0);
    final hasImg = e.cover?.isLocal ?? false;
    return VBox(hasImg ? 210 : 64, (s) => EntityTile(card: e, width: width, scope: s), indent: quote ? 14 : 0, quote: quote);
  }

  VBlock place(Place p, {bool quote = false}) =>
      VBox(p.address == null ? 22 : 36, (s) => PlaceTile(place: p, scope: s), indent: quote ? 14 : 0, quote: quote);

  // ---- posts ----------------------------------------------------------------

  VBlock header(Person author, Stamp? d, {String? sub, String? chip, String? url, String? hideId}) => VBox(
        42,
        (s) => PostHeader(author: author.name, onAuthor: () => s.findPerson(author.name), meta: [date(d), if (sub != null && sub.isNotEmpty) sub].join('  ·  '), chip: chip, url: o.showLinks ? url : null, scope: s, hideId: hideId),
        keepWithNext: true,
      );

  List<VBlock> _post(PostItem p) {
    final out = <VBlock>[];
    final edited = p.updated != null && p.date != null && p.updated!.utc.difference(p.date!.utc).inMinutes.abs() > 2 ? 'edited ${date(p.updated, time: false)}' : null;
    out.add(header(p.author, p.date, sub: [if (o.showAudience) p.audience.bucket, if (edited != null) edited].join('  ·  '), chip: p.type == 'Text' ? null : p.type, url: p.url, hideId: p.id));
    final body = text(p.html);
    if (body.runs.isNotEmpty) {
      out.add(VGap(8));
      out.addAll(_foldable(body, p.id));
    }
    if (p.kindNote != null) out..add(VGap(4))..add(line(p.kindNote!, st.small));

    final r = p.reshare;
    if (r != null) {
      out.add(VGap(10));
      out.add(r.author == null
          ? line('Reshared from someone', st.small.copyWith(color: VStyle.accent), quote: true, url: o.showLinks ? r.url : null)
          : personLine('Reshared from ', r.author!, st.small.copyWith(color: VStyle.accent), quote: true));
      out.add(VGap(4, quote: true));
      final t = text(r.html, quote: true);
      if (t.runs.isNotEmpty) out.addAll(_foldable(t, p.id, quote: true));
      out.addAll(media(r.media, quote: true, maxH: st.availH * 0.55));
      if (r.link != null) out..add(VGap(8, quote: true))..add(linkCard(r.link!, quote: true));
      if (r.entity != null) out..add(VGap(8, quote: true))..add(entityCard(r.entity!, quote: true));
      if (r.place != null) out..add(VGap(8, quote: true))..add(place(r.place!, quote: true));
    }
    out.addAll(media(p.media));
    if (p.link != null) out..add(VGap(10))..add(linkCard(p.link!));
    if (p.entity != null) out..add(VGap(10))..add(entityCard(p.entity!));
    if (p.poll != null) out.addAll(_poll(p.poll!));
    if (p.place != null) out..add(VGap(10))..add(place(p.place!));

    final counts = [
      if (p.plusOners.isNotEmpty) '+1  ${p.plusOners.length}',
      if (p.resharers.isNotEmpty) 'Reshared  ${p.resharers.length}',
      if (p.comments.isNotEmpty) 'Comments  ${p.comments.length}',
    ];
    if (counts.isNotEmpty) out..add(VGap(10))..add(line(counts.join('     '), st.small));
    if (o.showPlusOnes && o.showPeople) {
      if (p.plusOners.isNotEmpty) out..add(VGap(2))..add(names('+1\'d by', p.plusOners));
      if (p.resharers.isNotEmpty) out..add(VGap(2))..add(names('Reshared by', p.resharers));
    }
    if (o.showAudience && o.showPeople) {
      final a = p.audience;
      if (a.labels.isNotEmpty || a.people.isNotEmpty) out..add(VGap(2))..add(names('Shared with', a.people, before: a.labels));
    }
    if (o.showComments && p.comments.isNotEmpty) {
      out.add(VGap(6));
      for (final c in p.comments) {
        out.addAll(comment(c));
      }
    }
    return out;
  }

  /// [t] as it is, or, when longer than [foldOver] lines, folded to its first
  /// [foldTo] lines with "Show more" (or whole with "Show less").
  List<VBlock> _foldable(VText t, String id, {bool quote = false}) {
    final n = t.lineBottoms.length;
    if (folded == null || n <= foldOver) return [t];
    long.add(id);
    final isFolded = folded!(id);
    return [
      if (isFolded) VText(t.runs, t.base, t.width, indent: t.indent, quote: quote, maxLines: foldTo) else t,
      VBox(28, (s) => FoldBar(folded: isFolded, more: n - foldTo, style: st, onTap: () => s.toggleFold(id)), indent: t.indent, quote: quote),
    ];
  }

  List<VBlock> comment(Comment c) {
    const ind = 28.0;
    final out = <VBlock>[
      VGap(10),
      VBox(20, (s) => CommentHeader(name: c.author.name, time: date(c.time), style: st, onName: () => s.findPerson(c.author.name)), keepWithNext: true),
    ];
    final t = text(c.html, style: st.smallInk, indent: ind);
    if (t.runs.isNotEmpty) out.add(t);
    out.addAll(media(c.media, indent: ind, maxH: st.availH * 0.35));
    if (c.link != null) out..add(VGap(4))..add(linkCard(c.link!, indent: ind));
    return out;
  }

  List<VBlock> _poll(Poll poll) {
    final out = <VBlock>[];
    if (poll.image != null) out.addAll(media([poll.image!], maxH: st.availH * 0.4));
    for (final c in poll.choices) {
      out.add(VGap(5));
      out.add(VBox(st.fs * 2.4, (s) => PollBar(choice: c, style: st)));
    }
    if (poll.totalVotes != null) out..add(VGap(4))..add(line('${poll.totalVotes} votes in total', st.tiny));
    if (o.showPeople) {
      for (final c in poll.choices.where((c) => c.voters.isNotEmpty)) {
        out..add(VGap(2))..add(names('${c.text}:', c.voters));
      }
    }
    return out;
  }

  // ---- other items ----------------------------------------------------------

  VBlock _titleBox(String chip, String title, {String? url, String? sub}) => VBox(
        sub == null ? 54 : 72,
        (s) => TitleBlock(chip: chip, title: title, sub: sub, url: o.showLinks ? url : null, style: st, scope: s),
        keepWithNext: true,
      );

  List<VBlock> _event(EventItem e) {
    final out = <VBlock>[_titleBox('Event', e.name, url: e.url, sub: '📅  ${date(e.date)}${e.visibility == null ? '' : '  ·  ${e.visibility}'}')];
    if (e.cover != null && e.cover!.isLocal) out.addAll(media([e.cover!], maxH: st.availH * 0.4));
    if (e.place != null) out..add(VGap(6))..add(place(e.place!));
    if (e.creator != null) out..add(VGap(4))..add(personLine('Created by ', e.creator!, st.small, suffix: e.created == null ? '' : ' on ${date(e.created, time: false)}'));
    if (e.descriptionHtml.isNotEmpty) out..add(VGap(10))..add(text(e.descriptionHtml));
    if (e.guests.isNotEmpty) {
      final by = <String, List<Person>>{};
      for (final g in e.guests) {
        by.putIfAbsent(g.status.isEmpty ? 'Guests' : g.status, () => []).add(g.person);
      }
      out.add(VGap(8));
      for (final s in by.entries) {
        out.add(o.showPeople ? names('${s.key} (${s.value.length})', s.value) : line('${s.key}: ${s.value.length}', st.tiny));
      }
    }
    out.addAll(media(e.photos));
    if (o.showComments && e.stream.isNotEmpty) {
      out.add(VGap(6));
      for (final c in e.stream) {
        out.addAll(comment(c));
      }
    }
    return out;
  }

  List<VBlock> _activity(ActivityItem a) {
    final out = <VBlock>[
      VBox(20, (s) => ActivityHeader(heading: a.heading, time: date(a.date), url: o.showLinks ? a.url : null, style: st, scope: s), keepWithNext: a.html.isNotEmpty),
    ];
    final t = text(a.html, style: st.smallInk);
    if (t.runs.isNotEmpty) out.add(t);
    if (o.showAudience && o.showPeople && (a.audience ?? '').isNotEmpty) out.add(names('Shared with', const [], before: [a.audience!]));
    return out;
  }

  List<VBlock> _facts(List<MapEntry<String, String>> facts) => [
        for (final f in facts) line(f.key.isEmpty ? f.value : '${f.key}:  ${f.value}', st.small),
      ];

  List<VBlock> _community(CommunityItem c) {
    final out = <VBlock>[_titleBox('Community', c.name, url: c.url)];
    if (c.banner != null) out.addAll(media([c.banner!], maxH: st.availH * 0.35));
    out.add(VGap(6));
    out.addAll(_facts(c.facts));
    if (c.categories.isNotEmpty) out.add(line('Categories:  ${c.categories.join(', ')}', st.small));
    if (c.memberCounts.isNotEmpty) out.add(line(c.memberCounts.entries.map((e) => '${e.key} ${e.value}').join('   ·   '), st.small));
    if (c.postUrls.isNotEmpty) {
      out..add(VGap(10))..add(line('Posts in this community (${c.postUrls.length} links)', st.smallInk.copyWith(fontWeight: FontWeight.w700)));
      for (final u in c.postUrls) {
        out.add(line(u, st.tiny.copyWith(color: VStyle.accent), maxLines: 1, url: u));
      }
    }
    return out;
  }

  List<VBlock> _collection(CollectionItem c) => [
        _titleBox('Collection', c.name, url: c.url, sub: c.audience == null ? null : 'Shared with ${c.audience}'),
        if (c.cover != null && c.cover!.isLocal) ...media([c.cover!], maxH: st.availH * 0.35),
        ..._facts(c.facts),
      ];

  List<VBlock> _photos(PhotoGroupItem g) => [
        VBox(24, (s) => Row(children: [
              Expanded(child: Text(g.album, style: st.name.copyWith(fontSize: st.fs * 1.15))),
              Text('${g.photos.length} ${g.photos.length == 1 ? 'file' : 'files'}${g.date == null ? '' : '  ·  ${date(g.date, time: false)}'}', style: st.small),
            ]), keepWithNext: true),
        ...media(g.photos),
      ];

  List<VBlock> _bookmarks(BookmarksItem b) => [
        line(b.name, st.name.copyWith(fontSize: st.fs * 1.15)),
        for (final m in b.bookmarks) ...[
          VGap(5),
          line(m.title, st.smallInk, url: m.url),
          line('${m.url}${m.added == null ? '' : '   ·   ${date(m.added, time: false)}'}', st.tiny, maxLines: 1, url: m.url),
        ],
      ];

  List<VBlock> _circle(CircleItem c) => [
        line('${c.name}  ·  ${c.members.length} people', st.name.copyWith(fontSize: st.fs * 1.15)),
        if (o.showPeople && c.members.isNotEmpty) names('', c.members),
      ];

  /// Section label used for the month openers.
  static String chunkLabel(Item i) {
    final d = i.date;
    final dated = d != null && const {Section.posts, Section.events, Section.activity, Section.photos}.contains(i.section);
    return dated ? '${monthName(d.month)} ${d.year}' : i.section.label;
  }
}
