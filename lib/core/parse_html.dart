// Parsers for the HTML files in a Google+ Takeout export.
//
// The class names Google used (main-content, reshare-attribution, …) are the
// same in every language, so parsing keys on them; visible labels such as
// "Shared with:" or "Updated:" are localized and only ever stripped, never
// matched.

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as hp;
import 'package:path/path.dart' as p;

import 'media_resolver.dart';
import 'model.dart';

final _dateRe = RegExp(r'\d{4}-\d{2}-\d{2}[ T]\d{2}:\d{2}(?::\d{2})?(?:Z|[+-]\d{2}:?\d{2})?');
final _numRe = RegExp(r'\d[\d,.\s]*');

const _publicLabels = {
  'public', '公开', '公開', 'öffentlich', 'público', 'publico', 'pubblico', 'openbaar', 'publiczny',
  'публичный', 'общедоступно', 'publik', 'công khai', '공개', 'herkese açık', 'offentlig', 'julkinen',
  'veřejné', 'nyilvános', 'δημόσιο', 'עם', 'عام', 'สาธารณะ', 'umum', 'publiek',
};

bool hasClass(dom.Element e, String c) => e.classes.contains(c);

Iterable<dom.Element> _childEls(dom.Node n) => n.nodes.whereType<dom.Element>();

dom.Element? _first(dom.Element root, String selector) {
  try {
    return root.querySelector(selector);
  } on Object {
    return null;
  }
}

String _text(dom.Element? e) => (e?.text ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();

Person? _person(dom.Element? a) {
  if (a == null) return null;
  final name = _text(a);
  if (name.isEmpty) return null;
  final href = a.attributes['href'];
  return Person(name, href == null || href.isEmpty ? null : href);
}

List<Person> _people(dom.Element? e) =>
    e == null ? const [] : e.querySelectorAll('a').map(_person).whereType<Person>().toList();

String _outer(Iterable<dom.Node> nodes) {
  final b = StringBuffer();
  for (final n in nodes) {
    if (n is dom.Element) {
      b.write(n.outerHtml);
    } else if (n is dom.Text) {
      b.write(_escape(n.text));
    }
  }
  return b.toString().trim();
}

String _escape(String s) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');

/// Strips a localized "Label:" prefix ("Shared with:", "Address:", "地址：").
String _stripLabel(String s) {
  final m = RegExp(r'^[^:：]{1,30}[:：]\s*').firstMatch(s);
  return m == null ? s.trim() : s.substring(m.end).trim();
}

// ---------------------------------------------------------------------------
// Shared blocks

Place? parsePlace(dom.Element? a) {
  if (a == null) return null;
  final title = a.attributes['title'] ?? '';
  double? lat, lng;
  final m = RegExp(r'(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)').firstMatch(title);
  if (m != null) {
    lat = double.tryParse(m[1]!);
    lng = double.tryParse(m[2]!);
  }
  final span = _first(a, 'span');
  final lines = <String>[];
  if (span != null) {
    final html = span.innerHtml.split(RegExp(r'<br\s*/?>', caseSensitive: false));
    for (final h in html) {
      final t = plainTextOf(h);
      if (t.isNotEmpty) lines.add(t);
    }
  }
  return Place(
    name: lines.isNotEmpty ? lines.first : (title.isNotEmpty ? title : null),
    address: lines.length > 1 ? _stripLabel(lines.sublist(1).join(', ')) : null,
    lat: lat,
    lng: lng,
    url: a.attributes['href'],
  );
}

LinkCard? parseLinkCard(dom.Element a, String dir, MediaResolver r) {
  final url = a.attributes['href'] ?? '';
  if (url.isEmpty) return null;
  final title = _text(_first(a, 'h3') ?? _first(a, '.link-title') ?? _first(a, 'h2'));
  final img = _first(a, 'img');
  final src = img?.attributes['src'];
  final desc = _text(_first(a, 'p'));
  return LinkCard(
    url: url,
    title: title.isEmpty ? null : title,
    image: src == null || src.isEmpty ? null : r.media(src, dir),
    description: desc.isEmpty ? null : desc,
  );
}

EntityCard parseEntity(dom.Element a, String dir, MediaResolver r) {
  final img = _first(a, 'img');
  final src = img?.attributes['src'];
  final title = _text(_first(a, 'h2'));
  final sub = _text(_first(a, 'p'));
  final href = a.attributes['href'];
  return EntityCard(
    title: title.isEmpty ? null : title,
    subtitle: sub.isEmpty ? null : sub,
    url: href == null || href.isEmpty ? null : href,
    cover: src == null || src.isEmpty ? null : r.media(src, dir),
  );
}

Media parseMediaLink(dom.Element a, String dir, MediaResolver r, {String? postText}) {
  final href = a.attributes['href'];
  final img = _first(a, 'img');
  final video = _first(a, '.video-placeholder');
  final videoTag = _first(a, 'video');
  var caption = _text(_first(a, 'p'));
  if (caption.isEmpty) caption = (video?.attributes['title'] ?? '').trim();
  if (postText != null && caption.isNotEmpty) {
    final pt = postText.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (pt.startsWith(caption.replaceAll('…', '').replaceAll('...', '').trim()) || caption == pt) {
      caption = '';
    }
  }
  final cap = caption.isEmpty ? null : caption;
  final audioTag = _first(a, 'audio');
  if (audioTag != null || (href != null && audioExts.contains(extOf(href)))) {
    final src = audioTag?.attributes['src'] ?? _first(a, 'source')?.attributes['src'] ?? href;
    if (src != null && !MediaResolver.isRemote(src)) return r.media(src, dir, kind: MediaKind.audio, caption: cap);
    return Media(kind: MediaKind.audio, remoteUrl: src, linkUrl: href, caption: cap, ref: src);
  }
  if (video != null || videoTag != null || (href != null && videoExts.contains(extOf(href)))) {
    final src = videoTag?.attributes['src'] ?? _first(a, 'source')?.attributes['src'] ?? href;
    if (src != null && !MediaResolver.isRemote(src)) {
      return r.media(src, dir, kind: MediaKind.video, caption: cap);
    }
    return Media(kind: MediaKind.video, remoteUrl: src, linkUrl: href, caption: cap, ref: src);
  }
  final src = img?.attributes['src'] ?? href;
  final linkUrl = href != null && href != src ? href : null;
  return r.media(src, dir, kind: MediaKind.image, linkUrl: linkUrl, caption: cap);
}

/// Splits the nodes of a post body into inline content and attachments.
class _Body {
  final inline = <dom.Node>[];
  final media = <Media>[];
  LinkCard? link;
  EntityCard? entity;
  Place? place;
  Poll? poll;
  Reshare? reshare;
}

_Body _collect(Iterable<dom.Node> nodes, String dir, MediaResolver r, {String? postText}) {
  final b = _Body();
  final list = nodes.toList();
  for (var i = 0; i < list.length; i++) {
    final n = list[i];
    if (n is! dom.Element) {
      b.inline.add(n);
      continue;
    }
    if (hasClass(n, 'media-link')) {
      b.media.add(parseMediaLink(n, dir, r, postText: postText));
    } else if (hasClass(n, 'album')) {
      for (final a in n.querySelectorAll('.media-link')) {
        b.media.add(parseMediaLink(a, dir, r, postText: postText));
      }
    } else if (hasClass(n, 'link-embed') || hasClass(n, 'inline-link-embed')) {
      b.link ??= parseLinkCard(n, dir, r);
    } else if (hasClass(n, 'plus-entity-embed')) {
      b.entity ??= parseEntity(n, dir, r);
    } else if (hasClass(n, 'location')) {
      b.place ??= parsePlace(n);
    } else if (hasClass(n, 'poll-image')) {
      final src = n.attributes['src'] ?? _first(n, 'img')?.attributes['src'];
      if (src != null) b.poll = Poll(choices: b.poll?.choices ?? [], totalVotes: b.poll?.totalVotes, image: r.media(src, dir));
    } else if (n.localName == 'img' && hasClass(n, 'media')) {
      b.media.add(r.media(n.attributes['src'], dir));
    } else if (n.querySelector('.reshare-attribution') != null || hasClass(n, 'reshare-attribution')) {
      b.reshare = _parseReshare(n, dir, r);
    } else if (n.querySelector('.poll-choice') != null) {
      // Poll wrapper: choices, then "Total votes: N" text and voters.
      final votes = <dom.Element>[];
      String totalText = '';
      for (var j = i + 1; j < list.length; j++) {
        final s = list[j];
        if (s is dom.Text) {
          totalText += s.text;
        } else if (s is dom.Element && hasClass(s, 'poll-choice-votes')) {
          votes.add(s);
        } else {
          break;
        }
        i = j;
      }
      b.poll = _parsePoll(n, totalText, votes, dir, r, b.poll?.image);
    } else if (hasClass(n, 'poll-choice-votes')) {
      // handled with the poll
    } else if (n.localName == 'div' && _childEls(n).any((c) => hasClass(c, 'media-link') || hasClass(c, 'album') || hasClass(c, 'link-embed'))) {
      final inner = _collect(n.nodes, dir, r, postText: postText);
      b.inline.addAll(inner.inline);
      b.media.addAll(inner.media);
      b.link ??= inner.link;
      b.entity ??= inner.entity;
      b.place ??= inner.place;
      b.poll ??= inner.poll;
      b.reshare ??= inner.reshare;
    } else {
      // Inline markup: keep it, but pull out a location link inside it.
      final loc = n.querySelector('a.location');
      if (loc != null) {
        b.place ??= parsePlace(loc);
        loc.remove();
      }
      b.inline.add(n);
    }
  }
  return b;
}

Reshare _parseReshare(dom.Element wrapper, String dir, MediaResolver r) {
  final attr = wrapper.querySelector('.reshare-attribution');
  Person? author;
  String? url;
  if (attr != null) {
    url = attr.attributes['href'];
    // "Originally shared by Name" in any language: the name is not marked up,
    // so take the text after the last known prefix word.
    final t = _text(attr);
    final m = RegExp(r'^(?:Originally shared by|Ursprünglich geteilt von|Partagé à l.origine par|Compartido originalmente por|最初分享者[:：]?|原始分享者[:：]?|最初由)\s*(.+?)(?:\s*分享)?$').firstMatch(t);
    author = Person(m != null ? m[1]!.trim() : t, null);
    attr.remove();
  }
  final body = _collect(wrapper.nodes, dir, r);
  return Reshare(
    author: author,
    url: url,
    html: _outer(body.inline),
    media: body.media,
    link: body.link,
    entity: body.entity,
    place: body.place,
  );
}

Poll _parsePoll(dom.Element wrapper, String totalText, List<dom.Element> voteEls, String dir, MediaResolver r, Media? image) {
  // Voters: "<br>Choice: <a>…</a>, <a>…</a><br>Other: …"
  final votersByChoice = <String, List<Person>>{};
  for (final v in voteEls) {
    for (final part in v.innerHtml.split(RegExp(r'<br\s*/?>', caseSensitive: false))) {
      final frag = hp.parseFragment(part);
      final text = frag.text ?? '';
      final idx = text.indexOf(':');
      if (idx <= 0) continue;
      final label = text.substring(0, idx).trim();
      votersByChoice[label] = frag.querySelectorAll('a').map(_person).whereType<Person>().toList();
    }
  }
  final choices = <PollChoice>[];
  for (final c in wrapper.querySelectorAll('.poll-choice')) {
    final style = _first(c, '.poll-choice-percentage')?.attributes['style'] ?? '';
    final pm = RegExp(r'width:\s*([\d.]+)%').firstMatch(style);
    final desc = _text(_first(c, '.poll-choice-description'));
    final results = _first(c, '.poll-choice-results');
    int? votes;
    if (results != null) {
      for (final d in _childEls(results)) {
        if (d.classes.isEmpty) {
          final m = _numRe.firstMatch(_text(d));
          if (m != null) votes = int.tryParse(m[0]!.replaceAll(RegExp(r'[^\d]'), ''));
        }
      }
    }
    final img = _first(c, '.poll-choice-image img');
    choices.add(PollChoice(
      text: desc,
      percent: pm == null ? null : double.tryParse(pm[1]!),
      votes: votes,
      voters: votersByChoice[desc] ?? const [],
      image: img?.attributes['src'] == null ? null : r.media(img!.attributes['src'], dir),
      selected: c.querySelector('.poll-choice-selected') != null,
    ));
  }
  final tm = _numRe.firstMatch(totalText);
  return Poll(
    choices: choices,
    totalVotes: tm == null ? null : int.tryParse(tm[0]!.replaceAll(RegExp(r'[^\d]'), '')),
    image: image,
  );
}

Audience parseAudience(dom.Element? vis) {
  if (vis == null) return Audience();
  final labels = <String>[];
  final people = <Person>[];
  String? community, collection;
  var isPublic = false;
  var first = true;
  for (final n in vis.nodes) {
    if (n is dom.Text) {
      var t = n.text;
      if (first) {
        t = _stripLabel(t);
        first = false;
      }
      for (final part in t.split(RegExp(r'[,，、]'))) {
        final s = part.trim();
        if (s.isEmpty) continue;
        if (_publicLabels.contains(s.toLowerCase())) isPublic = true;
        labels.add(s);
      }
    } else if (n is dom.Element && n.localName == 'a') {
      first = false;
      final href = n.attributes['href'] ?? '';
      final name = _text(n);
      if (href.contains('/communities/')) {
        community = name;
      } else if (href.contains('/collection/')) {
        collection = name;
      } else if (href.contains('/circles/')) {
        labels.add(name);
      } else {
        people.add(Person(name, href));
      }
    }
  }
  if (isPublic) {
    labels.removeWhere((l) => _publicLabels.contains(l.toLowerCase()));
    labels.insert(0, 'Public');
  }
  return Audience(labels: labels, people: people, isPublic: isPublic, community: community, collection: collection);
}

Comment parseComment(dom.Element c, String dir, MediaResolver r) {
  final author = _person(_childEls(c).firstWhere((e) => hasClass(e, 'author'), orElse: () => dom.Element.tag('a'))) ??
      const Person('Unknown');
  final time = _dateRe.firstMatch(_text(_first(c, '.time')));
  final content = _first(c, '.comment-content');
  final media = <Media>[];
  LinkCard? link;
  for (final e in _childEls(c)) {
    if (hasClass(e, 'media-link')) media.add(parseMediaLink(e, dir, r));
    if (hasClass(e, 'link-embed') || hasClass(e, 'inline-link-embed')) link ??= parseLinkCard(e, dir, r);
  }
  return Comment(author: author, time: Stamp.parse(time?[0]), html: content?.innerHtml.trim() ?? '', media: media, link: link);
}

// ---------------------------------------------------------------------------
// Posts

bool looksLikePost(String html) => html.contains('class="main-content"') && html.contains('author');

PostItem? parsePostHtml(String html, String path, MediaResolver r) {
  final doc = hp.parse(html);
  final body = doc.body;
  if (body == null) return null;
  final dir = p.posix.dirname(path);
  final main = body.querySelector('.main-content');
  if (main == null) return null;
  final wrapper = main.parent!;
  final header = _childEls(wrapper).first;

  final author = _person(header.querySelector('.author')) ?? const Person('Unknown');
  String? url;
  Stamp? created, updated;
  for (final a in header.querySelectorAll('a')) {
    final m = _dateRe.firstMatch(_text(a));
    if (m != null) {
      created = Stamp.parse(m[0]);
      url = a.attributes['href'];
      break;
    }
  }
  for (final s in header.querySelectorAll('span')) {
    if (s.querySelector('a') != null) continue;
    final m = _dateRe.firstMatch(_text(s));
    if (m != null) updated = Stamp.parse(m[0]);
  }
  created ??= _dateFromFileName(path);

  final plain = plainTextOf(main.innerHtml);
  final mainBody = _collect(main.nodes, dir, r, postText: plain);
  final rest = _collect(wrapper.nodes.where((n) => n != header && n != main), dir, r, postText: plain);

  final media = [...mainBody.media, ...rest.media];
  final link = mainBody.link ?? rest.link;
  final place = mainBody.place ?? rest.place;
  final poll = mainBody.poll ?? rest.poll;
  final entity = mainBody.entity ?? rest.entity;
  final reshare = mainBody.reshare ?? rest.reshare;
  // Text outside main-content that isn't an attachment (rare) is appended.
  var contentHtml = _outer(mainBody.inline);
  final extra = _outer(rest.inline);
  if (extra.isNotEmpty && plainTextOf(extra).isNotEmpty) contentHtml = '$contentHtml<br>$extra';

  final audience = parseAudience(body.querySelector('.visibility'));
  final activity = body.querySelector('.post-activity');
  final comments = body.querySelectorAll('.comments > .comment').map((c) => parseComment(c, dir, r)).toList();
  final kind = _text(body.querySelector('.post-kind-desc'));

  final tags = <String>{};
  final allMedia = [...media, ...?reshare?.media];
  final images = allMedia.where((m) => m.kind == MediaKind.image).length;
  if (reshare != null) tags.add('Reshare');
  if (poll != null) tags.add('Poll');
  if (allMedia.any((m) => m.kind == MediaKind.video)) tags.add('Video');
  if (images >= 2) tags.add('Album');
  if (images == 1) tags.add('Photo');
  if (link != null || reshare?.link != null) tags.add('Link');
  if (entity != null || reshare?.entity != null) tags.add('Community/Collection card');
  if (place != null) tags.add('Check-in');
  if (tags.isEmpty || plain.isNotEmpty) tags.add('Text');
  const order = ['Reshare', 'Poll', 'Video', 'Album', 'Photo', 'Link', 'Community/Collection card', 'Check-in', 'Text'];
  final primary = order.firstWhere(tags.contains);

  return PostItem(
    id: url ?? path,
    type: primary,
    date: created,
    sourcePath: path,
    url: url,
    author: author,
    updated: updated,
    html: contentHtml,
    media: media,
    link: link,
    place: place,
    poll: poll,
    entity: entity,
    reshare: reshare,
    audience: audience,
    plusOners: _people(activity?.querySelector('.plus-oners')),
    resharers: _people(activity?.querySelector('.resharers')),
    comments: comments,
    tags: tags,
    plainText: plain,
    kindNote: kind.isEmpty ? null : kind,
  );
}

Stamp? _dateFromFileName(String path) {
  final m = RegExp(r'(?:^|/)(\d{4})(\d{2})(\d{2})\b').firstMatch(path);
  if (m == null) return null;
  return Stamp(DateTime.utc(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!), 12), 0, hasOffset: false);
}

// ---------------------------------------------------------------------------
// Events

bool looksLikeEvent(String html) =>
    html.contains('class="guest-list-header"') || (html.contains('class="cover-photo"') && html.contains('class="byline"'));

EventItem? parseEventHtml(String html, String path, MediaResolver r, {Map<String, String>? ics}) {
  final doc = hp.parse(html);
  final body = doc.body;
  if (body == null) return null;
  final dir = p.posix.dirname(path);
  final name = _text(body.querySelector('header h1')).isNotEmpty
      ? _text(body.querySelector('header h1'))
      : (ics?['SUMMARY'] ?? p.posix.basenameWithoutExtension(path));
  final coverSrc = body.querySelector('header img.cover-photo')?.attributes['src'];
  final byline = body.querySelector('.byline');
  final creator = _person(byline?.querySelector('a.creator') ?? byline?.querySelector('a'));
  final created = Stamp.parse(byline?.querySelector('span[title]')?.attributes['title']);
  String? visibility;
  if (byline != null) {
    final spans = _childEls(byline).where((e) => e.localName == 'span').toList();
    if (spans.length > 1) visibility = _text(spans.last);
  }
  final timeEl = body.querySelector('p.time');
  final start = Stamp.parse(timeEl?.attributes['title']) ?? Stamp.parse(ics?['DTSTART']) ?? _dateFromFileName(path);
  final place = parsePlace(body.querySelector('.sidebar a.location') ?? body.querySelector('a.location'));
  final descParts = <String>[];
  final firstCard = body.querySelector('.sidebar .card');
  if (firstCard != null) {
    for (final e in _childEls(firstCard)) {
      if (e.localName == 'p' && e.classes.isEmpty) descParts.add(e.innerHtml.trim());
    }
  }
  if (descParts.isEmpty && ics?['DESCRIPTION'] != null) descParts.add(ics!['DESCRIPTION']!);

  final guests = <Guest>[];
  var status = '';
  for (final e in body.querySelectorAll('.guest-list-section-header, .guest')) {
    if (hasClass(e, 'guest-list-section-header')) {
      status = _text(e).replaceAll(RegExp(r'\s*\(\d+\)\s*$'), '');
    } else {
      final person = _person(e.querySelector('a'));
      if (person != null) guests.add(Guest(person, status));
    }
  }

  final stream = <Comment>[];
  for (final card in body.querySelectorAll('.stream > .card')) {
    final header = card.querySelector('header');
    final author = Person(_text(header?.querySelector('.author')).isEmpty ? 'Unknown' : _text(header?.querySelector('.author')));
    final time = Stamp.parse(header?.querySelector('.timestamp')?.attributes['title']);
    final media = <Media>[];
    final inline = <dom.Node>[];
    for (final n in card.nodes) {
      if (n == header) continue;
      if (n is dom.Element && (hasClass(n, 'photo-link') || hasClass(n, 'media-link'))) {
        final img = n.querySelector('img');
        media.add(r.media(img?.attributes['src'] ?? n.attributes['href'], dir));
      } else if (n is dom.Element && n.localName == 'img') {
        media.add(r.media(n.attributes['src'], dir));
      } else {
        inline.add(n);
      }
    }
    stream.add(Comment(author: author, time: time, html: _outer(inline), media: media));
  }

  return EventItem(
    id: ics?['URL'] ?? path,
    date: start,
    sourcePath: path,
    name: name,
    url: ics?['URL'],
    cover: coverSrc == null || coverSrc.isEmpty ? null : r.media(coverSrc, dir),
    creator: creator,
    created: created,
    visibility: visibility,
    place: place,
    descriptionHtml: descParts.join('<br><br>'),
    guests: guests,
    stream: stream,
  );
}

/// Minimal iCalendar reader: the first VEVENT's properties, unfolded.
Map<String, String> parseIcs(String text) {
  final out = <String, String>{};
  final unfolded = text.replaceAll(RegExp(r'\r?\n[ \t]'), '');
  var inEvent = false;
  for (final line in unfolded.split(RegExp(r'\r?\n'))) {
    if (line == 'BEGIN:VEVENT') inEvent = true;
    if (line == 'END:VEVENT') break;
    if (!inEvent) continue;
    final i = line.indexOf(':');
    if (i <= 0) continue;
    final key = line.substring(0, i).split(';').first.toUpperCase();
    final value = line
        .substring(i + 1)
        .replaceAll(r'\n', '\n')
        .replaceAll(r'\,', ',')
        .replaceAll(r'\;', ';')
        .replaceAll(r'\\', r'\');
    out.putIfAbsent(key, () => value);
  }
  return out;
}

EventItem eventFromIcs(Map<String, String> ics, String path) {
  return EventItem(
    id: ics['URL'] ?? ics['UID'] ?? path,
    date: Stamp.parse(ics['DTSTART']) ?? _dateFromFileName(path),
    sourcePath: path,
    name: ics['SUMMARY'] ?? p.posix.basenameWithoutExtension(path),
    url: ics['URL'],
    created: Stamp.parse(ics['CREATED']),
    place: ics['LOCATION'] == null ? null : Place(name: ics['LOCATION']),
    descriptionHtml: ics['DESCRIPTION'] ?? '',
  );
}

// ---------------------------------------------------------------------------
// Activity logs (comments on other people's posts, +1s, poll votes)

bool looksLikeActivityLog(String head) => head.contains('<div class="log">');

/// Parses an activity log item by item, without building one DOM for the
/// whole file (these files reach tens of megabytes).
List<ActivityItem> parseActivityLog(String html, String path, MediaResolver r) {
  final h1 = RegExp(r'<h1>(.*?)</h1>', dotAll: true).firstMatch(html);
  final heading = h1 == null ? p.posix.basenameWithoutExtension(path) : plainTextOf(h1[1]!);
  final type = _activityType(heading, p.posix.basenameWithoutExtension(path));
  final dir = p.posix.dirname(path);
  final out = <ActivityItem>[];
  const marker = '<div class="item">';
  var start = html.indexOf(marker);
  var n = 0;
  while (start >= 0) {
    final next = html.indexOf(marker, start + marker.length);
    final chunk = html.substring(start, next < 0 ? html.length : next);
    start = next;
    final frag = hp.parseFragment(chunk);
    final item = frag.querySelector('.item');
    if (item == null) continue;
    final titleA = item.querySelector('.item-title');
    final footer = item.querySelector('.footer');
    final timeEl = footer?.querySelector('.time');
    final vis = footer?.querySelector('.visibility');
    final thumbImg = item.querySelector('.media-link img') ?? item.querySelector('img.media');
    final text = item.querySelector('.text');
    final inline = <dom.Node>[];
    if (text != null) {
      for (final c in text.nodes) {
        if (c == titleA || c == footer) continue;
        inline.add(c);
      }
    }
    n++;
    out.add(ActivityItem(
      id: '$path#$n',
      type: type,
      date: Stamp.parse(timeEl?.attributes['title']),
      sourcePath: path,
      heading: _text(titleA).isEmpty ? heading : _text(titleA),
      url: titleA?.attributes['href'],
      html: _outer(inline),
      audience: vis == null ? null : parseAudience(vis).describe(),
      thumb: thumbImg?.attributes['src'] == null ? null : r.media(thumbImg!.attributes['src'], dir),
    ));
  }
  return out;
}

String _activityType(String heading, String fileName) {
  final s = '$heading $fileName'.toLowerCase();
  if (s.contains('poll')) return 'Poll vote';
  if (s.contains('+1') && s.contains('comment')) return '+1 on a comment';
  if (s.contains('+1')) return '+1 on a post';
  if (s.contains('comment')) return 'Comment on a post';
  return heading;
}

// ---------------------------------------------------------------------------
// Communities, collections, bookmarks, circles

CommunityItem parseCommunity(String html, String path, MediaResolver r, {List<String> postUrls = const [], Map<String, int> roles = const {}}) {
  final doc = hp.parse(html);
  final body = doc.body!;
  final dir = p.posix.dirname(path);
  final folderName = p.posix.basename(dir);
  final link = body.querySelectorAll('a').map((a) => a.attributes['href'] ?? '').firstWhere((h) => h.contains('/communities/'), orElse: () => '');
  final img = body.querySelector('img');
  final facts = <MapEntry<String, String>>[];
  for (final pEl in body.querySelectorAll('p')) {
    final b = pEl.querySelector('b');
    final t = _text(pEl);
    if (b != null) {
      final label = t.split(RegExp(r'[:：]')).first.trim();
      facts.add(MapEntry(label, _text(b)));
    } else {
      final i = pEl.querySelector('i');
      if (i != null) facts.add(MapEntry('', _text(i)));
    }
  }
  return CommunityItem(
    id: link.isEmpty ? path : link,
    sourcePath: path,
    name: folderName,
    url: link.isEmpty ? null : link,
    banner: img?.attributes['src'] == null || img!.attributes['src']!.isEmpty ? null : r.media(img.attributes['src'], dir),
    facts: facts,
    categories: body.querySelectorAll('ul li').map(_text).where((s) => s.isNotEmpty).toList(),
    postUrls: postUrls,
    memberCounts: roles,
  );
}

List<String> parseLinkList(String html) =>
    hp.parse(html).querySelectorAll('li a').map((a) => a.attributes['href'] ?? '').where((h) => h.isNotEmpty).toList();

CollectionItem parseCollection(String html, String path, MediaResolver r) {
  final doc = hp.parse(html);
  final body = doc.body!;
  final dir = p.posix.dirname(path);
  final link = body.querySelectorAll('a').map((a) => a.attributes['href'] ?? '').firstWhere((h) => h.contains('/collection'), orElse: () => '');
  final img = body.querySelector('figure img') ?? body.querySelector('img');
  final facts = <MapEntry<String, String>>[];
  for (final tr in body.querySelectorAll('tr')) {
    final th = _text(tr.querySelector('th')).replaceAll(RegExp(r'[:：]\s*$'), '');
    final td = _text(tr.querySelector('td'));
    if (th.isNotEmpty || td.isNotEmpty) facts.add(MapEntry(th, td));
  }
  String? audience;
  for (final pEl in body.querySelectorAll('p')) {
    if (pEl.querySelector('figure, img') != null) continue;
    final t = _text(pEl);
    if (t.isNotEmpty) {
      audience = _stripLabel(t);
      break;
    }
  }
  final src = img?.attributes['src'];
  return CollectionItem(
    id: link.isEmpty ? path : link,
    sourcePath: path,
    name: p.posix.basename(dir),
    url: link.isEmpty ? null : link,
    audience: audience,
    cover: src == null || src.isEmpty ? null : r.media(src, dir),
    facts: facts,
  );
}

bool looksLikeBookmarks(String head) => head.contains('NETSCAPE-Bookmark-file');

BookmarksItem parseBookmarks(String html, String path) {
  final doc = hp.parse(html);
  final marks = <Bookmark>[];
  for (final a in doc.querySelectorAll('a')) {
    final href = a.attributes['href'] ?? '';
    if (href.isEmpty) continue;
    final added = int.tryParse(a.attributes['add_date'] ?? '');
    marks.add(Bookmark(
      _text(a).isEmpty ? href : _text(a),
      href,
      added == null ? null : Stamp(DateTime.fromMillisecondsSinceEpoch(added * 1000, isUtc: true), 0, hasOffset: false),
    ));
  }
  return BookmarksItem(id: path, sourcePath: path, name: p.posix.basenameWithoutExtension(path), bookmarks: marks);
}

/// People in a vCard file (Google+ wrote one per circle).
List<Person> parseVcf(String text) {
  final out = <Person>[];
  String? name, url;
  final unfolded = text.replaceAll(RegExp(r'\r?\n[ \t]'), '');
  for (final line in unfolded.split(RegExp(r'\r?\n'))) {
    if (line.startsWith('BEGIN:VCARD')) {
      name = null;
      url = null;
    } else if (line.startsWith('FN')) {
      name = line.substring(line.indexOf(':') + 1).replaceAll(r'\,', ',');
    } else if (line.startsWith('URL')) {
      url = line.substring(line.indexOf(':') + 1).replaceAll(r'\:', ':');
    } else if (line.startsWith('END:VCARD')) {
      if (name != null && name.isNotEmpty) out.add(Person(name, url));
    }
  }
  return out;
}
