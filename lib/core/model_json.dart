// JSON form of the scanned archive, saved in the library so an imported
// archive opens instantly instead of being parsed again.

import 'model.dart';

/// Bump when parsing changes what is stored; older indexes are rebuilt.
const indexFormatVersion = 2;

Map<String, Object?> _p(Person p) => {'n': p.name, if (p.url != null) 'u': p.url};
Person _pp(Object? j) {
  final m = j as Map;
  return Person(m['n'] as String, m['u'] as String?);
}

List<Object?> _ps(List<Person> l) => l.map(_p).toList();
List<Person> _pps(Object? j) => j == null ? const [] : (j as List).map(_pp).toList();

Object? _s(Stamp? s) => s == null ? null : [s.utc.millisecondsSinceEpoch, s.offsetMinutes, if (!s.hasOffset) 0];
Stamp? _ss(Object? j) {
  if (j == null) return null;
  final l = j as List;
  return Stamp(DateTime.fromMillisecondsSinceEpoch((l[0] as num).toInt(), isUtc: true), (l[1] as num).toInt(), hasOffset: l.length < 3);
}

Map<String, Object?> mediaToJson(Media m) => {
      'k': m.kind.index,
      if (m.path != null) 'p': m.path,
      if (m.remoteUrl != null) 'r': m.remoteUrl,
      if (m.linkUrl != null) 'l': m.linkUrl,
      if (m.caption != null) 'c': m.caption,
      if (m.ref != null) 'f': m.ref,
      if (m.size != 0) 's': m.size,
      if (m.width != null) 'w': m.width,
      if (m.height != null) 'h': m.height,
    };

Media mediaFromJson(Object? j) {
  final m = j as Map;
  return Media(
    kind: MediaKind.values[(m['k'] as num).toInt()],
    path: m['p'] as String?,
    remoteUrl: m['r'] as String?,
    linkUrl: m['l'] as String?,
    caption: m['c'] as String?,
    ref: m['f'] as String?,
    size: (m['s'] as num?)?.toInt() ?? 0,
  )
    ..width = (m['w'] as num?)?.toInt()
    ..height = (m['h'] as num?)?.toInt();
}

Object? _m(Media? m) => m == null ? null : mediaToJson(m);
Media? _mm(Object? j) => j == null ? null : mediaFromJson(j);
List<Object?> _ms(List<Media> l) => l.map(mediaToJson).toList();
List<Media> _mms(Object? j) => j == null ? [] : (j as List).map(mediaFromJson).toList();

Object? _link(LinkCard? l) => l == null ? null : {'u': l.url, 't': l.title, 'i': _m(l.image), 'd': l.description};
LinkCard? _linkJ(Object? j) {
  if (j == null) return null;
  final m = j as Map;
  return LinkCard(url: m['u'] as String, title: m['t'] as String?, image: _mm(m['i']), description: m['d'] as String?);
}

Object? _place(Place? p) => p == null ? null : {'n': p.name, 'a': p.address, 'la': p.lat, 'lo': p.lng, 'u': p.url};
Place? _placeJ(Object? j) {
  if (j == null) return null;
  final m = j as Map;
  return Place(name: m['n'] as String?, address: m['a'] as String?, lat: (m['la'] as num?)?.toDouble(), lng: (m['lo'] as num?)?.toDouble(), url: m['u'] as String?);
}

Object? _ent(EntityCard? e) => e == null ? null : {'t': e.title, 's': e.subtitle, 'u': e.url, 'c': _m(e.cover)};
EntityCard? _entJ(Object? j) {
  if (j == null) return null;
  final m = j as Map;
  return EntityCard(title: m['t'] as String?, subtitle: m['s'] as String?, url: m['u'] as String?, cover: _mm(m['c']));
}

Object? _poll(Poll? p) => p == null
    ? null
    : {
        't': p.totalVotes,
        'i': _m(p.image),
        'c': [
          for (final c in p.choices) {'t': c.text, 'p': c.percent, 'v': c.votes, 'vs': _ps(c.voters), 'i': _m(c.image), 's': c.selected},
        ],
      };
Poll? _pollJ(Object? j) {
  if (j == null) return null;
  final m = j as Map;
  return Poll(
    totalVotes: (m['t'] as num?)?.toInt(),
    image: _mm(m['i']),
    choices: [
      for (final c in m['c'] as List)
        PollChoice(
          text: (c as Map)['t'] as String,
          percent: (c['p'] as num?)?.toDouble(),
          votes: (c['v'] as num?)?.toInt(),
          voters: _pps(c['vs']),
          image: _mm(c['i']),
          selected: c['s'] == true,
        ),
    ],
  );
}

Map<String, Object?> _comment(Comment c) => {'a': _p(c.author), 't': _s(c.time), 'h': c.html, if (c.media.isNotEmpty) 'm': _ms(c.media), if (c.link != null) 'l': _link(c.link)};
Comment _commentJ(Object? j) {
  final m = j as Map;
  return Comment(author: _pp(m['a']), time: _ss(m['t']), html: m['h'] as String, media: _mms(m['m']), link: _linkJ(m['l']));
}

Object? _aud(Audience a) => {'l': a.labels, 'p': _ps(a.people), 'pub': a.isPublic, 'cm': a.community, 'co': a.collection};
Audience _audJ(Object? j) {
  final m = j as Map;
  return Audience(
    labels: (m['l'] as List).cast<String>(),
    people: _pps(m['p']),
    isPublic: m['pub'] == true,
    community: m['cm'] as String?,
    collection: m['co'] as String?,
  );
}

Map<String, Object?> itemToJson(Item i) {
  final base = <String, Object?>{'id': i.id, 'ty': i.type, 'd': _s(i.date), 'sp': i.sourcePath};
  switch (i) {
    case PostItem p:
      return base
        ..addAll({
          'K': 'post',
          'u': p.url,
          'a': _p(p.author),
          'up': _s(p.updated),
          'h': p.html,
          'm': _ms(p.media),
          'l': _link(p.link),
          'pl': _place(p.place),
          'po': _poll(p.poll),
          'e': _ent(p.entity),
          if (p.reshare != null)
            'r': {
              'a': p.reshare!.author == null ? null : _p(p.reshare!.author!),
              'u': p.reshare!.url,
              'h': p.reshare!.html,
              'm': _ms(p.reshare!.media),
              'l': _link(p.reshare!.link),
              'e': _ent(p.reshare!.entity),
              'pl': _place(p.reshare!.place),
            },
          'au': _aud(p.audience),
          'po1': _ps(p.plusOners),
          'rs': _ps(p.resharers),
          'c': p.comments.map(_comment).toList(),
          'tg': p.tags.toList(),
          'pt': p.plainText,
          'kn': p.kindNote,
        });
    case EventItem e:
      return base
        ..addAll({
          'K': 'event',
          'n': e.name,
          'u': e.url,
          'cv': _m(e.cover),
          'cr': e.creator == null ? null : _p(e.creator!),
          'ca': _s(e.created),
          'v': e.visibility,
          'pl': _place(e.place),
          'h': e.descriptionHtml,
          'g': [for (final g in e.guests) [_p(g.person), g.status]],
          's': e.stream.map(_comment).toList(),
          'ph': _ms(e.photos),
        });
    case ActivityItem a:
      return base..addAll({'K': 'act', 'hd': a.heading, 'u': a.url, 'h': a.html, 'au': a.audience, 'th': _m(a.thumb)});
    case CommunityItem c:
      return base
        ..addAll({
          'K': 'comm',
          'n': c.name,
          'u': c.url,
          'b': _m(c.banner),
          'f': [for (final f in c.facts) [f.key, f.value]],
          'cat': c.categories,
          'pu': c.postUrls,
          'mc': c.memberCounts,
        });
    case CollectionItem c:
      return base
        ..addAll({
          'K': 'coll',
          'n': c.name,
          'u': c.url,
          'au': c.audience,
          'cv': _m(c.cover),
          'f': [for (final f in c.facts) [f.key, f.value]],
        });
    case PhotoGroupItem g:
      return base..addAll({'K': 'photos', 'al': g.album, 'ph': _ms(g.photos)});
    case BookmarksItem b:
      return base
        ..addAll({
          'K': 'bm',
          'n': b.name,
          'b': [for (final m in b.bookmarks) [m.title, m.url, _s(m.added)]],
        });
    case CircleItem c:
      return base..addAll({'K': 'circle', 'n': c.name, 'm': _ps(c.members)});
  }
  throw ArgumentError('Unknown item ${i.runtimeType}');
}

Item itemFromJson(Map<String, Object?> j) {
  final id = j['id'] as String, type = j['ty'] as String, date = _ss(j['d']), sp = j['sp'] as String;
  List<MapEntry<String, String>> facts(Object? f) => [for (final e in (f as List? ?? const [])) MapEntry((e as List)[0] as String, e[1] as String)];
  switch (j['K']) {
    case 'post':
      final r = j['r'] as Map?;
      return PostItem(
        id: id,
        type: type,
        date: date,
        sourcePath: sp,
        url: j['u'] as String?,
        author: _pp(j['a']),
        updated: _ss(j['up']),
        html: j['h'] as String,
        media: _mms(j['m']),
        link: _linkJ(j['l']),
        place: _placeJ(j['pl']),
        poll: _pollJ(j['po']),
        entity: _entJ(j['e']),
        reshare: r == null
            ? null
            : Reshare(
                author: r['a'] == null ? null : _pp(r['a']),
                url: r['u'] as String?,
                html: r['h'] as String,
                media: _mms(r['m']),
                link: _linkJ(r['l']),
                entity: _entJ(r['e']),
                place: _placeJ(r['pl']),
              ),
        audience: _audJ(j['au']),
        plusOners: _pps(j['po1']),
        resharers: _pps(j['rs']),
        comments: (j['c'] as List).map(_commentJ).toList(),
        tags: (j['tg'] as List).cast<String>().toSet(),
        plainText: j['pt'] as String? ?? '',
        kindNote: j['kn'] as String?,
      );
    case 'event':
      return EventItem(
        id: id,
        date: date,
        sourcePath: sp,
        name: j['n'] as String,
        url: j['u'] as String?,
        cover: _mm(j['cv']),
        creator: j['cr'] == null ? null : _pp(j['cr']),
        created: _ss(j['ca']),
        visibility: j['v'] as String?,
        place: _placeJ(j['pl']),
        descriptionHtml: j['h'] as String? ?? '',
        guests: [for (final g in j['g'] as List) Guest(_pp((g as List)[0]), g[1] as String)],
        stream: (j['s'] as List).map(_commentJ).toList(),
      )..photos = _mms(j['ph']);
    case 'act':
      return ActivityItem(id: id, type: type, date: date, sourcePath: sp, heading: j['hd'] as String, url: j['u'] as String?, html: j['h'] as String? ?? '', audience: j['au'] as String?, thumb: _mm(j['th']));
    case 'comm':
      return CommunityItem(
        id: id,
        sourcePath: sp,
        name: j['n'] as String,
        url: j['u'] as String?,
        banner: _mm(j['b']),
        facts: facts(j['f']),
        categories: (j['cat'] as List).cast<String>(),
        postUrls: (j['pu'] as List).cast<String>(),
        memberCounts: (j['mc'] as Map).map((k, v) => MapEntry(k as String, (v as num).toInt())),
      );
    case 'coll':
      return CollectionItem(id: id, sourcePath: sp, name: j['n'] as String, url: j['u'] as String?, audience: j['au'] as String?, cover: _mm(j['cv']), facts: facts(j['f']));
    case 'photos':
      return PhotoGroupItem(id: id, date: date, sourcePath: sp, album: j['al'] as String, photos: _mms(j['ph']));
    case 'bm':
      return BookmarksItem(
        id: id,
        sourcePath: sp,
        name: j['n'] as String,
        bookmarks: [for (final b in j['b'] as List) Bookmark((b as List)[0] as String, b[1] as String, _ss(b[2]))],
      );
    case 'circle':
      return CircleItem(id: id, sourcePath: sp, name: j['n'] as String, members: _pps(j['m']));
  }
  throw FormatException('Unknown item kind ${j['K']}');
}

Map<String, Object?> scanToJson(ArchiveScan s) => {
      'v': indexFormatVersion,
      'sources': s.sourcePaths,
      'owner': s.ownerName,
      'fileCount': s.fileCount,
      'totalBytes': s.totalBytes,
      'mediaFound': s.mediaFound,
      'mediaMissing': s.mediaMissing,
      'mediaRemote': s.mediaRemote,
      'missingRefs': s.missingRefs,
      'unknownFiles': s.unknownFiles,
      'cjk': s.cjkRatio,
      'issues': [for (final i in s.issues) [i.path, i.message]],
      'items': s.items.map(itemToJson).toList(),
    };

ArchiveScan scanFromJson(Map<String, Object?> j) {
  if ((j['v'] as num?)?.toInt() != indexFormatVersion) throw const IndexVersionException();
  return ArchiveScan(
    sourcePaths: (j['sources'] as List).cast<String>(),
    items: [for (final i in j['items'] as List) itemFromJson((i as Map).cast<String, Object?>())],
    issues: [for (final i in j['issues'] as List) ScanIssue((i as List)[0] as String, i[1] as String)],
    ownerName: j['owner'] as String?,
    fileCount: (j['fileCount'] as num).toInt(),
    totalBytes: (j['totalBytes'] as num).toInt(),
    mediaFound: (j['mediaFound'] as num).toInt(),
    mediaMissing: (j['mediaMissing'] as num).toInt(),
    mediaRemote: (j['mediaRemote'] as num).toInt(),
    missingRefs: (j['missingRefs'] as List).cast<String>(),
    unknownFiles: (j['unknownFiles'] as num).toInt(),
    cjkRatio: (j['cjk'] as num).toDouble(),
  );
}

class IndexVersionException implements Exception {
  const IndexVersionException();
  @override
  String toString() => 'The library index was made by another version of the app';
}
