// Search across an archive: by content (any text a post, event or activity
// shows) or by person (posts they wrote, commented on, +1'd, reshared, were
// shared with or invited to), within a time range, in a chosen order.

import 'model.dart';
import '../l10n/l10n.dart';

enum SearchBy {
  content('Content'),
  person('Person');

  const SearchBy(this.english);
  final String english;

  /// In the app's language.
  String get label => switch (this) {
        SearchBy.content => tr.byContent,
        SearchBy.person => tr.byPerson,
      };
}

enum SearchOrder {
  newest('Newest first'),
  oldest('Oldest first'),
  relevance('Most matches'),
  comments('Most comments'),
  plusOnes('Most +1s');

  const SearchOrder(this.english);
  final String english;

  /// In the app's language.
  String get label => switch (this) {
        SearchOrder.newest => tr.orderNewest,
        SearchOrder.oldest => tr.orderOldest,
        SearchOrder.relevance => tr.orderRelevance,
        SearchOrder.comments => tr.orderComments,
        SearchOrder.plusOnes => tr.orderPlusOnes,
      };
}

class SearchQuery {
  SearchQuery({required this.text, this.by = SearchBy.content, this.from, this.to, this.order = SearchOrder.newest, DateTime? at}) : at = at ?? DateTime.now();

  final String text;
  final SearchBy by;

  /// Inclusive day range on the post's own (wall clock) date.
  final DateTime? from;
  final DateTime? to;
  final SearchOrder order;

  /// When the search was run, for the history table.
  final DateTime at;

  /// How many results it had when last run.
  int? count;

  /// Two searches are the same when everything but [at] matches.
  String get key => '${by.name}|${text.trim().toLowerCase()}|${from?.toIso8601String()}|${to?.toIso8601String()}|${order.name}';

  Map<String, Object?> toJson() => {
        'text': text,
        'by': by.name,
        if (from != null) 'from': from!.toIso8601String(),
        if (to != null) 'to': to!.toIso8601String(),
        'order': order.name,
        'at': at.toIso8601String(),
        if (count != null) 'count': count,
      };

  static SearchQuery? fromJson(Map<String, Object?> j) {
    final text = j['text'];
    if (text is! String) return null;
    DateTime? d(Object? v) => v is String ? DateTime.tryParse(v) : null;
    return SearchQuery(
      text: text,
      by: SearchBy.values.firstWhere((b) => b.name == j['by'], orElse: () => SearchBy.content),
      from: d(j['from']),
      to: d(j['to']),
      order: SearchOrder.values.firstWhere((o) => o.name == j['order'], orElse: () => SearchOrder.newest),
      at: d(j['at']),
    )..count = (j['count'] as num?)?.toInt();
  }
}

class SearchHit {
  SearchHit(this.item, this.roles, this.snippet, this.matches);
  final Item item;

  /// For person searches: how the person is involved ("Wrote", "Commented", …).
  final List<String> roles;

  /// Text around the first match (or the start of the item).
  final String snippet;
  final int matches;

  int get comments => switch (item) { PostItem p => p.comments.length, EventItem e => e.stream.length, _ => 0 };
  int get plusOnes => item is PostItem ? (item as PostItem).plusOners.length : 0;
}

/// Everything an item shows as text, for content search.
String contentText(Item it) {
  final parts = <String>[it.searchText];
  void place(Place? p) {
    if (p != null) parts.addAll([p.name ?? '', p.address ?? '']);
  }

  void link(LinkCard? l) {
    if (l != null) parts.addAll([l.title ?? '', l.description ?? '', l.url]);
  }

  void media(Iterable<Media> ms) {
    for (final m in ms) {
      if (m.caption != null) parts.add(m.caption!);
    }
  }

  switch (it) {
    case PostItem p:
      place(p.place);
      link(p.link);
      media(p.media);
      parts.addAll(p.tags.map((t) => '#$t'));
      if (p.poll != null) parts.addAll(p.poll!.choices.map((c) => c.text));
      if (p.entity != null) parts.addAll([p.entity!.title ?? '', p.entity!.subtitle ?? '']);
      if (p.reshare != null) {
        place(p.reshare!.place);
        link(p.reshare!.link);
        media(p.reshare!.media);
      }
      for (final c in p.comments) {
        link(c.link);
      }
    case EventItem e:
      place(e.place);
    case CommunityItem c:
      parts.addAll(c.categories);
      parts.addAll(c.facts.map((f) => '${f.key} ${f.value}'));
    case CollectionItem c:
      parts.addAll(c.facts.map((f) => '${f.key} ${f.value}'));
    default:
      break;
  }
  return parts.where((s) => s.isNotEmpty).join(' ').replaceAll(RegExp(r'\s+'), ' ');
}

/// How [needle] (lower case) is involved in [it], or empty if not at all.
List<String> personRoles(Item it, String needle) {
  bool m(Person? p) => p != null && p.name.toLowerCase().contains(needle);
  final roles = <String>[];
  switch (it) {
    case PostItem p:
      if (m(p.author)) roles.add(tr.roleWrote);
      if (p.comments.any((c) => m(c.author))) roles.add(tr.roleCommented);
      if (p.plusOners.any(m)) roles.add('+1');
      if (p.resharers.any(m)) roles.add(tr.roleReshared);
      if (p.reshare != null && m(p.reshare!.author)) roles.add(tr.roleOriginal);
      if (p.audience.people.any(m)) roles.add(tr.roleSharedWith);
      if (p.poll != null && p.poll!.choices.any((c) => c.voters.any(m))) roles.add(tr.roleVoted);
      if (roles.isEmpty && p.plainText.toLowerCase().contains('+$needle')) roles.add(tr.roleMentioned);
    case EventItem e:
      if (m(e.creator)) roles.add(tr.roleCreated);
      if (e.guests.any((g) => m(g.person))) roles.add(tr.roleGuest);
      if (e.stream.any((c) => m(c.author))) roles.add(tr.rolePosted);
    case ActivityItem a:
      if (a.heading.toLowerCase().contains(needle)) roles.add(tr.roleActivity);
    default:
      break;
  }
  return roles;
}

/// About [width] characters of [text] around the search words: the window
/// that holds the most of them, starting a little before the first.
String _snippet(String text, List<String> words, {int width = 160}) {
  if (text.isEmpty) return '';
  final lower = text.toLowerCase();
  final hits = <int>[];
  for (final w in words) {
    if (w.isEmpty) continue;
    for (var i = lower.indexOf(w); i >= 0 && hits.length < 400; i = lower.indexOf(w, i + w.length)) {
      hits.add(i);
    }
  }
  if (hits.isEmpty) return text.length <= width ? text : '${text.substring(0, width)}…';
  hits.sort();
  // The start whose window [start, start+width) covers the most distinct words.
  var best = hits.first, bestScore = -1;
  for (final h in hits) {
    final end = h + width;
    final score = words.where((w) {
      final j = lower.indexOf(w, h);
      return j >= 0 && j + w.length <= end;
    }).length;
    if (score > bestScore) {
      best = h;
      bestScore = score;
    }
  }
  final start = (best - 24).clamp(0, text.length);
  final end = (start + width).clamp(0, text.length);
  return '${start > 0 ? '…' : ''}${text.substring(start, end)}${end < text.length ? '…' : ''}';
}

int _count(String hay, String needle) {
  if (needle.isEmpty) return 0;
  var n = 0, i = 0;
  while ((i = hay.indexOf(needle, i)) >= 0) {
    n++;
    i += needle.length;
  }
  return n;
}

final _postId = RegExp(r'/posts/([A-Za-z0-9_-]+)');

/// Which post a hit belongs to, so hits about the same post (the post itself,
/// your comments and +1s on it in the activity log) can be folded together.
/// Post links name the author differently (+Name or a number), so only the
/// post's own id is used.
String postKey(Item it) {
  final url = switch (it) { PostItem p => p.url ?? p.id, ActivityItem a => a.url ?? a.id, _ => it.id };
  final m = _postId.firstMatch(url);
  return m == null ? it.id : 'post:${m[1]}';
}

class HitGroup {
  HitGroup(this.key, this.hits);
  final String key;
  final List<SearchHit> hits;

  /// The post itself when it is among the hits, else the first hit.
  SearchHit get lead => hits.firstWhere((h) => h.item is PostItem, orElse: () => hits.first);
}

/// Groups [hits] by post, keeping the order of each group's first hit.
List<HitGroup> groupHits(List<SearchHit> hits) {
  final by = <String, HitGroup>{};
  final out = <HitGroup>[];
  for (final h in hits) {
    final k = postKey(h.item);
    final g = by[k];
    if (g == null) {
      final n = HitGroup(k, [h]);
      by[k] = n;
      out.add(n);
    } else {
      g.hits.add(h);
    }
  }
  return out;
}

/// Each person's Google+ profile link, by name (the first one seen).
Map<String, String> profileUrls(List<Item> items) {
  final out = <String, String>{};
  void add(Person? p) {
    final u = p?.url;
    if (p != null && u != null && u.isNotEmpty) out.putIfAbsent(p.name.trim(), () => u);
  }

  for (final it in items) {
    switch (it) {
      case PostItem p:
        add(p.author);
        add(p.reshare?.author);
        for (final c in p.comments) {
          add(c.author);
        }
        p.plusOners.forEach(add);
        p.resharers.forEach(add);
        p.audience.people.forEach(add);
      case EventItem e:
        add(e.creator);
        for (final g in e.guests) {
          add(g.person);
        }
      default:
        break;
    }
  }
  return out;
}

/// Names of everyone in the archive, most often seen first.
List<String> peopleNames(List<Item> items) {
  final n = <String, int>{};
  void add(Person? p) {
    final k = p?.name.trim() ?? '';
    if (k.isNotEmpty) n[k] = (n[k] ?? 0) + 1;
  }

  for (final it in items) {
    switch (it) {
      case PostItem p:
        add(p.author);
        for (final c in p.comments) {
          add(c.author);
        }
        p.plusOners.forEach(add);
        p.resharers.forEach(add);
        p.audience.people.forEach(add);
      case EventItem e:
        add(e.creator);
        for (final g in e.guests) {
          add(g.person);
        }
        for (final c in e.stream) {
          add(c.author);
        }
      default:
        break;
    }
  }
  return (n.entries.toList()..sort((a, b) => b.value - a.value)).map((e) => e.key).toList();
}

/// Runs [q] over [items]. Content search needs every word of the query
/// (in any order); person search matches part of a name.
List<SearchHit> runSearch(List<Item> items, SearchQuery q) {
  final text = q.text.trim().toLowerCase();
  if (text.isEmpty) return [];
  final words = text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  final from = q.from == null ? null : DateTime.utc(q.from!.year, q.from!.month, q.from!.day);
  final to = q.to == null ? null : DateTime.utc(q.to!.year, q.to!.month, q.to!.day + 1);
  final hits = <SearchHit>[];
  for (final it in items) {
    if (from != null || to != null) {
      final d = it.date?.wall;
      if (d == null) continue;
      if (from != null && d.isBefore(from)) continue;
      if (to != null && !d.isBefore(to)) continue;
    }
    if (q.by == SearchBy.person) {
      final roles = personRoles(it, text);
      if (roles.isEmpty) continue;
      hits.add(SearchHit(it, roles, _snippet(it.searchText.replaceAll(RegExp(r'\s+'), ' ').trim(), const []), roles.length));
    } else {
      final body = contentText(it);
      final lower = body.toLowerCase();
      if (!words.every(lower.contains)) continue;
      final n = words.fold(0, (s, w) => s + _count(lower, w));
      hits.add(SearchHit(it, const [], _snippet(body, words), n));
    }
  }
  // Items without a date go last either way.
  int byDate(SearchHit a, SearchHit b, {bool newest = true}) {
    final da = a.item.date, db = b.item.date;
    if (da == null || db == null) return da == null ? (db == null ? 0 : 1) : -1;
    return newest ? db.compareTo(da) : da.compareTo(db);
  }

  switch (q.order) {
    case SearchOrder.newest:
      hits.sort(byDate);
    case SearchOrder.oldest:
      hits.sort((a, b) => byDate(a, b, newest: false));
    case SearchOrder.relevance:
      hits.sort((a, b) => b.matches != a.matches ? b.matches - a.matches : byDate(a, b));
    case SearchOrder.comments:
      hits.sort((a, b) => b.comments != a.comments ? b.comments - a.comments : byDate(a, b));
    case SearchOrder.plusOnes:
      hits.sort((a, b) => b.plusOnes != a.plusOnes ? b.plusOnes - a.plusOnes : byDate(a, b));
  }
  q.count = hits.length;
  return hits;
}
