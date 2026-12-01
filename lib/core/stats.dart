// Statistics over an archive: activity over time, rhythms, peaks, engagement,
// people, words, links, media, places, events.

import 'dart:math' as math;

import 'model.dart';
import '../l10n/l10n.dart';

enum Metric {
  posts('Posts'),
  commentsElsewhere('My comments on others\' posts'),
  commentsReceived('Comments received'),
  plusOnes('+1s received'),
  reshares('Reshares received'),
  photos('Photos and videos posted'),
  characters('Characters written'),
  activity('All my activity');

  const Metric(this.english);
  final String english;

  /// In the app's language.
  String get label => switch (this) {
        Metric.posts => tr.mPosts,
        Metric.commentsElsewhere => tr.mCommentsElsewhere,
        Metric.commentsReceived => tr.commentsReceived,
        Metric.plusOnes => tr.plusOnesReceived,
        Metric.reshares => tr.resharesReceived,
        Metric.photos => tr.mPhotos,
        Metric.characters => tr.charactersWritten,
        Metric.activity => tr.mActivity,
      };
}

enum Grouping {
  day('Day'),
  week('Week'),
  month('Month'),
  quarter('Quarter'),
  year('Year');

  const Grouping(this.english);
  final String english;

  /// In the app's language.
  String get label => switch (this) {
        Grouping.day => tr.gDay,
        Grouping.week => tr.gWeek,
        Grouping.month => tr.gMonth,
        Grouping.quarter => tr.gQuarter,
        Grouping.year => tr.gYear,
      };
}

class StatsFilter {
  StatsFilter({this.fromYear, this.toYear, this.includeHidden = false, this.hidden = const {}, this.excludeReshares = false});
  final int? fromYear;
  final int? toYear;
  final bool includeHidden;
  final Set<String> hidden;
  final bool excludeReshares;
}

/// What happened on one calendar day (in the poster's local time).
class DayStat {
  int posts = 0;
  int commentsElsewhere = 0;
  int commentsReceived = 0;
  int plusOnes = 0;
  int reshares = 0;
  int media = 0;
  int characters = 0;
  final items = <Item>[];

  int value(Metric m) => switch (m) {
        Metric.posts => posts,
        Metric.commentsElsewhere => commentsElsewhere,
        Metric.commentsReceived => commentsReceived,
        Metric.plusOnes => plusOnes,
        Metric.reshares => reshares,
        Metric.photos => media,
        Metric.characters => characters,
        Metric.activity => posts + commentsElsewhere,
      };
}

class Count {
  Count(this.key, this.value);
  final String key;
  int value;
}

class Peak {
  Peak(this.day, this.value, this.zScore, this.items, this.topWords, {this.usual = 0});
  final DateTime day;
  final int value;
  final double zScore;

  /// The average of an active day, for "9× your usual day".
  final double usual;
  final List<Item> items;
  final List<String> topWords;
}

class Streak {
  Streak(this.start, this.end);
  final DateTime start;
  final DateTime end;
  int get days => end.difference(start).inDays + 1;
}

class PlaceCount {
  PlaceCount(this.name, this.lat, this.lng, this.count);
  final String name;
  final double lat, lng;
  int count;
}

class ArchiveStats {
  // Totals
  int posts = 0, commentsReceived = 0, commentsByOwnerOnOwnPosts = 0, commentsElsewhere = 0;
  int plusOnesReceived = 0, resharesReceived = 0, photos = 0, videos = 0, gifs = 0, links = 0, polls = 0, checkIns = 0, events = 0;
  int characters = 0, words = 0;
  int plusOnesGiven = 0, pollVotes = 0;
  DateTime? first, last;

  final days = <DateTime, DayStat>{};
  final punch = List.generate(7, (_) => List.filled(24, 0)); // [weekday 0=Mon][hour]
  final punchElsewhere = List.generate(7, (_) => List.filled(24, 0));
  final types = <String, int>{};
  final audiences = <String, int>{};
  final typesByYear = <int, Map<String, int>>{};
  final audienceByYear = <int, Map<String, int>>{};
  final mediaByYear = <int, List<int>>{}; // [photos, videos, gifs]
  final charsByYear = <int, List<int>>{}; // [sum, count]
  final lengthHistogram = List.filled(12, 0); // 0-50, 50-100, … ≥ 2000
  final eventsByYear = <int, int>{};
  final rsvp = <String, int>{};

  final commenters = <String, int>{};
  final plusOners = <String, int>{};
  final resharers = <String, int>{};
  final mentioned = <String, int>{};
  final commentedOn = <String, int>{};
  final peopleByYear = <int, Map<String, int>>{};

  final hashtags = <String, int>{};
  final wordCounts = <String, int>{};
  final domains = <String, int>{};
  final places = <String, PlaceCount>{};

  final topByPlusOnes = <PostItem>[];
  final topByComments = <PostItem>[];
  final topByReshares = <PostItem>[];

  final responseMinutes = <int>[];
  List<Peak> peaks = [];
  Streak? longestStreak;
  Streak? longestGap;
  int activeDays = 0;

  final circleSizes = <String, int>{};
  final communitySizes = <String, int>{};

  /// Years that have any dated item.
  List<int> get years => days.keys.map((d) => d.year).toSet().toList()..sort();

  // ---------------------------------------------------------------------------

  static ArchiveStats compute(ArchiveScan scan, StatsFilter f) {
    final s = ArchiveStats();
    final owner = scan.ownerName;
    bool inRange(Stamp? d) => d != null && (f.fromYear == null || d.year >= f.fromYear!) && (f.toYear == null || d.year <= f.toYear!);
    DayStat dayOf(Stamp d) {
      final w = d.wall;
      return s.days.putIfAbsent(DateTime.utc(w.year, w.month, w.day), DayStat.new);
    }

    void person(Map<String, int> m, String name) {
      if (name == owner) return;
      m[name] = (m[name] ?? 0) + 1;
    }

    void yearPerson(int y, String name) {
      if (name == owner) return;
      final m = s.peopleByYear.putIfAbsent(y, () => {});
      m[name] = (m[name] ?? 0) + 1;
    }

    final posts = <PostItem>[];
    for (final it in scan.items) {
      switch (it) {
        case PostItem p:
          if (!inRange(p.date)) continue;
          if (!f.includeHidden && f.hidden.contains(p.id)) continue;
          if (f.excludeReshares && p.reshare != null) continue;
          posts.add(p);
          final d = p.date!;
          final w = d.wall;
          final day = dayOf(d);
          day.posts++;
          day.items.add(p);
          s.posts++;
          s.first = s.first == null || w.isBefore(s.first!) ? w : s.first;
          s.last = s.last == null || w.isAfter(s.last!) ? w : s.last;
          s.punch[w.weekday - 1][w.hour]++;
          s.types[p.type] = (s.types[p.type] ?? 0) + 1;
          final ty = s.typesByYear.putIfAbsent(w.year, () => {});
          ty[p.type] = (ty[p.type] ?? 0) + 1;
          final aud = p.audience.bucket;
          s.audiences[aud] = (s.audiences[aud] ?? 0) + 1;
          final ay = s.audienceByYear.putIfAbsent(w.year, () => {});
          ay[aud] = (ay[aud] ?? 0) + 1;

          final text = p.plainText;
          s.characters += text.runes.length;
          day.characters += text.runes.length;
          final cy = s.charsByYear.putIfAbsent(w.year, () => [0, 0]);
          cy[0] += text.runes.length;
          cy[1]++;
          final bucket = text.runes.length >= 2000 ? 11 : math.min(10, text.runes.length ~/ 50 < 10 ? text.runes.length ~/ 50 : 10);
          s.lengthHistogram[bucket]++;
          _words(text, s.wordCounts, (n) => s.words += n);
          for (final m in RegExp(r'#([\p{L}\p{N}_]+)', unicode: true).allMatches(text)) {
            final h = '#${m[1]}';
            s.hashtags[h] = (s.hashtags[h] ?? 0) + 1;
          }
          for (final m in RegExp(r'\+([^\s+,，。:：]{2,30})').allMatches(text)) {
            person(s.mentioned, m[1]!);
          }

          final media = [...p.media, ...?p.reshare?.media];
          final my = s.mediaByYear.putIfAbsent(w.year, () => [0, 0, 0]);
          for (final m in media.where((m) => m.isLocal)) {
            day.media++;
            if (m.kind == MediaKind.video) {
              s.videos++;
              my[1]++;
            } else if ((m.path ?? '').toLowerCase().endsWith('.gif')) {
              s.gifs++;
              my[2]++;
            } else {
              s.photos++;
              my[0]++;
            }
          }
          for (final l in [p.link, p.reshare?.link]) {
            if (l == null) continue;
            s.links++;
            final host = _host(l.url);
            if (host != null) s.domains[host] = (s.domains[host] ?? 0) + 1;
          }
          for (final m in RegExp(r'https?://[^\s<>"]+').allMatches(text)) {
            final host = _host(m[0]!);
            if (host != null) s.domains[host] = (s.domains[host] ?? 0) + 1;
          }
          if (p.poll != null) s.polls++;
          final pl = p.place;
          if (pl != null) {
            s.checkIns++;
            if (pl.lat != null && pl.lng != null) {
              final k = pl.name ?? '${pl.lat},${pl.lng}';
              s.places.putIfAbsent(k, () => PlaceCount(k, pl.lat!, pl.lng!, 0)).count++;
            }
          }

          s.plusOnesReceived += p.plusOners.length;
          s.resharesReceived += p.resharers.length;
          day.plusOnes += p.plusOners.length;
          day.reshares += p.resharers.length;
          for (final x in p.plusOners) {
            person(s.plusOners, x.name);
            yearPerson(w.year, x.name);
          }
          for (final x in p.resharers) {
            person(s.resharers, x.name);
          }
          Stamp? firstOther;
          for (final c in p.comments) {
            if (c.author.name == owner) {
              s.commentsByOwnerOnOwnPosts++;
              continue;
            }
            s.commentsReceived++;
            day.commentsReceived++;
            person(s.commenters, c.author.name);
            yearPerson(w.year, c.author.name);
            final t = c.time;
            if (t != null && (firstOther == null || t.compareTo(firstOther) < 0)) firstOther = t;
          }
          if (firstOther != null) {
            final mins = firstOther.utc.difference(d.utc).inMinutes;
            if (mins >= 0) s.responseMinutes.add(mins);
          }
        case ActivityItem a:
          if (!inRange(a.date)) continue;
          if (a.type == 'Comment on a post') {
            s.commentsElsewhere++;
            final day = dayOf(a.date!);
            day.commentsElsewhere++;
            day.items.add(a);
            final w = a.date!.wall;
            s.punchElsewhere[w.weekday - 1][w.hour]++;
            final m = RegExp(r'(?:by|von|de|par|di)\s+(.+)$').firstMatch(a.heading);
            final target = m != null ? m[1]!.trim() : a.heading;
            s.commentedOn[target] = (s.commentedOn[target] ?? 0) + 1;
          } else if (a.type.startsWith('+1')) {
            s.plusOnesGiven++;
          } else if (a.type == 'Poll vote') {
            s.pollVotes++;
          }
        case EventItem e:
          if (!inRange(e.date)) continue;
          s.events++;
          s.eventsByYear[e.date!.year] = (s.eventsByYear[e.date!.year] ?? 0) + 1;
          dayOf(e.date!).items.add(e);
          for (final g in e.guests) {
            if (g.person.name == owner) s.rsvp[g.status.isEmpty ? 'Invited' : g.status] = (s.rsvp[g.status.isEmpty ? 'Invited' : g.status] ?? 0) + 1;
          }
        case CircleItem c:
          s.circleSizes[c.name] = c.members.length;
        case CommunityItem c:
          s.communitySizes[c.name] = c.memberCounts.values.fold(0, (a, b) => a + b);
        default:
          break;
      }
    }

    s.topByPlusOnes.addAll((List.of(posts)..sort((a, b) => b.plusOners.length - a.plusOners.length)).take(25));
    s.topByComments.addAll((List.of(posts)..sort((a, b) => b.comments.length - a.comments.length)).take(25));
    s.topByReshares.addAll((List.of(posts)..sort((a, b) => b.resharers.length - a.resharers.length)).take(25));
    s.responseMinutes.sort();

    // Streaks and gaps over days with posts or comments.
    final active = s.days.entries.where((e) => e.value.posts + e.value.commentsElsewhere > 0).map((e) => e.key).toList()..sort();
    s.activeDays = active.length;
    if (active.isNotEmpty) {
      var start = active.first, prev = active.first;
      Streak best = Streak(start, start);
      Streak? gap;
      for (final d in active.skip(1)) {
        final diff = d.difference(prev).inDays;
        if (diff == 1) {
          prev = d;
        } else {
          if (Streak(start, prev).days > best.days) best = Streak(start, prev);
          if (gap == null || diff - 1 > gap.days) gap = Streak(prev.add(const Duration(days: 1)), d.subtract(const Duration(days: 1)));
          start = d;
          prev = d;
        }
      }
      if (Streak(start, prev).days > best.days) best = Streak(start, prev);
      s.longestStreak = best;
      s.longestGap = gap;
    }
    s.peaks = s.findPeaks(Metric.activity);
    return s;
  }

  /// Days whose value is far above normal (z-score over active days ≥ 2.5),
  /// with what was posted that day.
  List<Peak> findPeaks(Metric m, {int max = 40, double z = 2.5}) {
    final vals = days.values.map((d) => d.value(m)).where((v) => v > 0).toList();
    if (vals.length < 5) return [];
    final mean = vals.reduce((a, b) => a + b) / vals.length;
    final sd = math.sqrt(vals.map((v) => (v - mean) * (v - mean)).reduce((a, b) => a + b) / vals.length);
    if (sd == 0) return [];
    final out = <Peak>[];
    for (final e in days.entries) {
      final v = e.value.value(m);
      final score = (v - mean) / sd;
      if (score < z) continue;
      final words = <String, int>{};
      for (final it in e.value.items) {
        final t = switch (it) {
          PostItem p => p.plainText,
          ActivityItem a => plainTextOf(a.html),
          _ => it.title,
        };
        _words(t, words, (_) {});
        for (final h in RegExp(r'#([\p{L}\p{N}_]+)', unicode: true).allMatches(t)) {
          words['#${h[1]}'] = (words['#${h[1]}'] ?? 0) + 3;
        }
      }
      final top = (words.entries.toList()..sort((a, b) => b.value - a.value)).take(6).map((e) => e.key).toList();
      out.add(Peak(e.key, v, score, e.value.items, top, usual: mean));
    }
    out.sort((a, b) => b.value - a.value);
    return out.take(max).toList();
  }

  /// Top days by a metric.
  List<MapEntry<DateTime, DayStat>> topDays(Metric m, {int n = 15}) =>
      (days.entries.where((e) => e.value.value(m) > 0).toList()..sort((a, b) => b.value.value(m) - a.value.value(m))).take(n).toList();

  /// A time series of [m], grouped, with empty periods filled in.
  List<MapEntry<DateTime, int>> series(Metric m, Grouping g) {
    if (days.isEmpty) return [];
    final out = <DateTime, int>{};
    DateTime key(DateTime d) => switch (g) {
          Grouping.day => d,
          Grouping.week => d.subtract(Duration(days: d.weekday - 1)),
          Grouping.month => DateTime.utc(d.year, d.month),
          Grouping.quarter => DateTime.utc(d.year, ((d.month - 1) ~/ 3) * 3 + 1),
          Grouping.year => DateTime.utc(d.year),
        };
    for (final e in days.entries) {
      final k = key(e.key);
      out[k] = (out[k] ?? 0) + e.value.value(m);
    }
    final keys = out.keys.toList()..sort();
    // Fill gaps so quiet periods show as zero.
    final filled = <MapEntry<DateTime, int>>[];
    var k = keys.first;
    final end = keys.last;
    var guard = 0;
    while (!k.isAfter(end) && guard++ < 20000) {
      filled.add(MapEntry(k, out[k] ?? 0));
      k = switch (g) {
        Grouping.day => k.add(const Duration(days: 1)),
        Grouping.week => k.add(const Duration(days: 7)),
        Grouping.month => DateTime.utc(k.year, k.month + 1),
        Grouping.quarter => DateTime.utc(k.year, k.month + 3),
        Grouping.year => DateTime.utc(k.year + 1),
      };
    }
    return filled;
  }

  /// Average +1s and comments per post, by month.
  List<(DateTime, double, double)> engagementByMonth() {
    final sums = <DateTime, List<int>>{};
    for (final e in days.entries) {
      if (e.value.posts == 0) continue;
      final k = DateTime.utc(e.key.year, e.key.month);
      final s = sums.putIfAbsent(k, () => [0, 0, 0]);
      s[0] += e.value.posts;
      s[1] += e.value.plusOnes;
      s[2] += e.value.commentsReceived;
    }
    final keys = sums.keys.toList()..sort();
    return [for (final k in keys) (k, sums[k]![1] / sums[k]![0], sums[k]![2] / sums[k]![0])];
  }

  int? get medianResponseMinutes => responseMinutes.isEmpty ? null : responseMinutes[responseMinutes.length ~/ 2];

  MapEntry<DateTime, int>? get busiestMonth {
    final s = series(Metric.posts, Grouping.month);
    if (s.isEmpty) return null;
    return s.reduce((a, b) => b.value > a.value ? b : a);
  }

  static List<Count> top(Map<String, int> m, [int n = 20]) =>
      (m.entries.map((e) => Count(e.key, e.value)).toList()..sort((a, b) => b.value - a.value)).take(n).toList();
}

String? _host(String url) {
  final h = Uri.tryParse(url)?.host.toLowerCase();
  if (h == null || h.isEmpty) return null;
  return h.startsWith('www.') ? h.substring(4) : h;
}

const _stop = {
  'the', 'and', 'for', 'that', 'this', 'with', 'you', 'are', 'was', 'but', 'not', 'have', 'has', 'had', 'from', 'they', 'his', 'her', 'she', 'him', 'our',
  'your', 'all', 'can', 'will', 'just', 'what', 'when', 'who', 'how', 'out', 'about', 'there', 'their', 'them', 'one', 'would', 'been', 'more', 'some',
  'than', 'then', 'into', 'its', 'also', 'like', 'get', 'got', 'very', 'any', 'which', 'were', 'only', 'over', 'such', 'here', 'http', 'https', 'www',
  'com', 'html', 'htm', 'php', 'amp', 'nbsp', 'quot',
};

/// Chinese characters so common that pairs containing them say little.
const _cjkStop = '的了是在我你他她它们这那有和就不也都而及与着或个之吧吗呢啊哈呀么么一上下中到说要去会能对没很还把被让给从向以为所其于';

bool _isCjk(int c) => (c >= 0x4e00 && c <= 0x9fff) || (c >= 0x3400 && c <= 0x4dbf) || (c >= 0x3040 && c <= 0x30ff) || (c >= 0xac00 && c <= 0xd7af);

/// Latin words (3+ letters, no stop words) and CJK character pairs.
void _words(String text, Map<String, int> into, void Function(int) countWords) {
  var n = 0;
  final t = text.replaceAll(RegExp(r'https?://\S+'), ' ');
  for (final m in RegExp(r"[A-Za-zÀ-ÿ][A-Za-zÀ-ÿ'’-]{2,}").allMatches(t)) {
    n++;
    final w = m[0]!.toLowerCase();
    if (_stop.contains(w)) continue;
    into[w] = (into[w] ?? 0) + 1;
  }
  final runes = t.runes.toList();
  for (var i = 0; i < runes.length; i++) {
    if (!_isCjk(runes[i])) continue;
    n++;
    if (i + 1 < runes.length && _isCjk(runes[i + 1])) {
      final a = String.fromCharCode(runes[i]), b = String.fromCharCode(runes[i + 1]);
      if (_cjkStop.contains(a) || _cjkStop.contains(b)) continue;
      final w = '$a$b';
      into[w] = (into[w] ?? 0) + 1;
    }
  }
  countWords(n);
}
