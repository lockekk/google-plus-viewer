// Parser for Google+ posts exported in Takeout's JSON format (the alternative
// to HTML that Takeout offered for the Google+ Stream). Field names follow
// that export; every field is optional so partial or older files still work.

import 'dart:convert';

import 'package:path/path.dart' as p;

import 'media_resolver.dart';
import 'model.dart';

bool looksLikeJsonPost(Object? j) =>
    j is Map && (j.containsKey('creationTime') || j.containsKey('content')) && (j.containsKey('author') || j.containsKey('url'));

PostItem? parsePostJson(String text, String path, MediaResolver r) {
  Object? j;
  try {
    j = jsonDecode(text);
  } on FormatException {
    return null;
  }
  if (!looksLikeJsonPost(j)) return null;
  final m = (j as Map).cast<String, Object?>();
  final dir = p.posix.dirname(path);

  Person person(Object? o) {
    if (o is! Map) return const Person('Unknown');
    return Person((o['displayName'] ?? 'Unknown').toString(), o['profilePageUrl']?.toString());
  }

  List<Person> people(Object? list, String key) => list is List
      ? list.map((e) => e is Map ? person(e[key] ?? e) : null).whereType<Person>().toList()
      : const [];

  Media mediaFrom(Object? o) {
    final mm = (o as Map).cast<String, Object?>();
    final type = (mm['contentType'] ?? '').toString();
    final kind = type.startsWith('video') ? MediaKind.video : MediaKind.image;
    final local = (mm['localFilePath'] ?? mm['localFile'] ?? '').toString();
    final url = (mm['url'] ?? '').toString();
    final caption = (mm['description'] ?? mm['caption'])?.toString();
    if (local.isNotEmpty) return r.media(local, dir, kind: kind, caption: caption, linkUrl: url.isEmpty ? null : url);
    // Some exports only have the URL; its last segment is often the file name.
    final byName = url.isEmpty ? null : r.lookup(Uri.tryParse(url)?.pathSegments.lastOrNull ?? '', dir);
    if (byName != null) return r.fileMedia(byName, caption: caption);
    return r.media(url, dir, kind: kind, caption: caption);
  }

  List<Media> mediaOf(Map<String, Object?> o) {
    final out = <Media>[];
    if (o['media'] is Map) out.add(mediaFrom(o["media"]));
    final album = o['album'];
    if (album is Map && album['media'] is List) {
      for (final x in album['media'] as List) {
        if (x is Map) out.add(mediaFrom(x));
      }
    }
    return out;
  }

  LinkCard? linkOf(Object? o) {
    if (o is! Map) return null;
    final url = (o['url'] ?? '').toString();
    if (url.isEmpty) return null;
    final img = o['imageUrl']?.toString();
    return LinkCard(
      url: url,
      title: o['title']?.toString(),
      image: img == null || img.isEmpty ? null : r.media(img, dir),
      description: o['description']?.toString(),
    );
  }

  Place? placeOf(Object? o) {
    if (o is! Map) return null;
    return Place(
      name: o['displayName']?.toString(),
      address: o['physicalAddress']?.toString(),
      lat: (o['latitude'] as num?)?.toDouble(),
      lng: (o['longitude'] as num?)?.toDouble(),
    );
  }

  Poll? pollOf(Object? o) {
    if (o is! Map || o['choices'] is! List) return null;
    final total = (o['totalVotes'] as num?)?.toInt();
    final choices = <PollChoice>[];
    for (final c in o['choices'] as List) {
      if (c is! Map) continue;
      final votes = (c['voteCount'] as num?)?.toInt();
      final img = c['imageUrl']?.toString();
      choices.add(PollChoice(
        text: (c['description'] ?? '').toString(),
        votes: votes,
        percent: total != null && total > 0 && votes != null ? votes * 100 / total : null,
        voters: people(c['votes'], 'voter'),
        image: img == null || img.isEmpty ? null : r.media(img, dir),
      ));
    }
    final img = o['imageUrl']?.toString();
    return Poll(choices: choices, totalVotes: total, image: img == null || img.isEmpty ? null : r.media(img, dir));
  }

  Audience audienceOf(Object? acl) {
    if (acl is! Map) return Audience();
    final labels = <String>[];
    final ppl = <Person>[];
    var isPublic = acl['isPublic'] == true;
    String? community, collection;
    final std = acl['visibleToStandardAcl'];
    if (std is Map) {
      for (final c in (std['circles'] as List?) ?? const []) {
        if (c is! Map) continue;
        final type = (c['type'] ?? '').toString();
        if (type.contains('PUBLIC')) {
          isPublic = true;
        } else if (type.contains('EXTENDED')) {
          labels.add('Your extended circles');
        } else if (type.contains('YOUR_CIRCLES')) {
          labels.add('Your circles');
        } else if (c['displayName'] != null) {
          labels.add(c['displayName'].toString());
        }
      }
      for (final u in (std['users'] as List?) ?? const []) {
        if (u is Map) ppl.add(person(u));
      }
    }
    final comm = acl['communityAcl'];
    if (comm is Map && comm['community'] is Map) community = (comm['community'] as Map)['displayName']?.toString();
    final coll = acl['collectionAcl'];
    if (coll is Map && coll['collection'] is Map) collection = (coll['collection'] as Map)['displayName']?.toString();
    if (isPublic) labels.insert(0, 'Public');
    return Audience(labels: labels, people: ppl, isPublic: isPublic, community: community, collection: collection);
  }

  final reshareMap = m['resharedPost'];
  Reshare? reshare;
  if (reshareMap is Map) {
    final rm = reshareMap.cast<String, Object?>();
    reshare = Reshare(
      author: rm['author'] == null ? null : person(rm['author']),
      url: rm['url']?.toString(),
      html: (rm['content'] ?? '').toString(),
      media: mediaOf(rm),
      link: linkOf(rm['link']),
      place: placeOf(rm['location']),
    );
  }

  final html = (m['content'] ?? '').toString();
  final plain = plainTextOf(html);
  final media = mediaOf(m);
  final link = linkOf(m['link']);
  final place = placeOf(m['location']);
  final poll = pollOf(m['poll']);
  final comments = <Comment>[];
  for (final c in (m['comments'] as List?) ?? const []) {
    if (c is! Map) continue;
    final cm = c.cast<String, Object?>();
    comments.add(Comment(
      author: person(cm['author']),
      time: Stamp.parse(cm['creationTime']?.toString()),
      html: (cm['content'] ?? '').toString(),
      media: mediaOf(cm),
      link: linkOf(cm['link']),
    ));
  }

  final tags = <String>{};
  final all = [...media, ...?reshare?.media];
  final images = all.where((x) => x.kind == MediaKind.image).length;
  if (reshare != null) tags.add('Reshare');
  if (poll != null) tags.add('Poll');
  if (all.any((x) => x.kind == MediaKind.video)) tags.add('Video');
  if (images >= 2) tags.add('Album');
  if (images == 1) tags.add('Photo');
  if (link != null || reshare?.link != null) tags.add('Link');
  if (place != null) tags.add('Check-in');
  if (tags.isEmpty || plain.isNotEmpty) tags.add('Text');
  const order = ['Reshare', 'Poll', 'Video', 'Album', 'Photo', 'Link', 'Check-in', 'Text'];

  final url = m['url']?.toString();
  return PostItem(
    id: url ?? path,
    type: order.firstWhere(tags.contains),
    date: Stamp.parse(m['creationTime']?.toString()),
    updated: Stamp.parse(m['updateTime']?.toString()),
    sourcePath: path,
    url: url,
    author: person(m['author']),
    html: html,
    media: media,
    link: link,
    place: place,
    poll: poll,
    reshare: reshare,
    audience: audienceOf(m['postAcl']),
    plusOners: people(m['plusOnes'], 'plusOner'),
    resharers: people(m['reshares'], 'resharer'),
    comments: comments,
    tags: tags,
    plainText: plain,
  );
}
