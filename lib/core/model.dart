// The parsed archive: plain Dart objects, so they can be sent between isolates.

import '../l10n/l10n.dart';

class Person {
  const Person(this.name, [this.url]);
  final String name;
  final String? url;
}

/// A moment as recorded by Google+: an instant plus the UTC offset it was
/// written with, so it can be shown in the poster's local time.
class Stamp implements Comparable<Stamp> {
  Stamp(this.utc, this.offsetMinutes, {this.hasOffset = true});
  final DateTime utc;
  final int offsetMinutes;
  final bool hasOffset;

  /// Wall-clock time where it was posted (fields read as local time).
  DateTime get wall => utc.add(Duration(minutes: offsetMinutes));

  int get year => wall.year;
  int get month => wall.month;

  @override
  int compareTo(Stamp other) => utc.compareTo(other.utc);

  /// Parses `2014-07-30 01:47:35+1200`, `2012-06-28T14:00+0800`,
  /// `2013-03-15T07:35+0000`, ISO-8601 with `Z`, and `20190228T122310+1300`.
  static Stamp? parse(String? s) {
    if (s == null) return null;
    final t = s.trim();
    final m = RegExp(
            r'^(\d{4})-?(\d{2})-?(\d{2})(?:[ T](\d{2}):?(\d{2})(?::?(\d{2})(?:\.\d+)?)?)?\s*(Z|[+-]\d{2}:?\d{2})?')
        .firstMatch(t);
    if (m == null) return null;
    final y = int.parse(m[1]!), mo = int.parse(m[2]!), d = int.parse(m[3]!);
    final h = int.tryParse(m[4] ?? '') ?? 0;
    final mi = int.tryParse(m[5] ?? '') ?? 0;
    final se = int.tryParse(m[6] ?? '') ?? 0;
    var off = 0;
    var hasOff = false;
    final z = m[7];
    if (z != null) {
      hasOff = true;
      if (z != 'Z') {
        final digits = z.replaceAll(':', '');
        final sign = digits.startsWith('-') ? -1 : 1;
        off = sign * (int.parse(digits.substring(1, 3)) * 60 + int.parse(digits.substring(3, 5)));
      }
    }
    final wall = DateTime.utc(y, mo, d, h, mi, se);
    return Stamp(wall.subtract(Duration(minutes: off)), off, hasOffset: hasOff);
  }
}

enum MediaKind { image, video, audio }

class Media {
  Media({
    required this.kind,
    this.path,
    this.remoteUrl,
    this.linkUrl,
    this.caption,
    this.ref,
    this.size = 0,
  });

  final MediaKind kind;

  /// Path of the file inside the export when it was found there.
  String? path;

  /// Online address when the file is not in the export (often gone now).
  final String? remoteUrl;

  /// Where the media linked to (YouTube page, full-size photo, …).
  final String? linkUrl;
  String? caption;

  /// The reference as written in the export, kept to report missing files.
  final String? ref;
  int size;

  /// Pixel size as displayed (after EXIF rotation), when known.
  int? width;
  int? height;

  bool get isLocal => path != null;

  /// A local reference whose file is in none of the sources.
  bool get isMissing => path == null && remoteUrl == null;
}

class LinkCard {
  LinkCard({required this.url, this.title, this.image, this.description});
  final String url;
  final String? title;
  final Media? image;
  final String? description;
}

class Place {
  Place({this.name, this.address, this.lat, this.lng, this.url});
  final String? name;
  final String? address;
  final double? lat;
  final double? lng;
  final String? url;
}

class PollChoice {
  PollChoice({required this.text, this.percent, this.votes, this.voters = const [], this.image, this.selected = false});
  final String text;
  final double? percent;
  final int? votes;
  final List<Person> voters;
  final Media? image;
  final bool selected;
}

class Poll {
  Poll({required this.choices, this.totalVotes, this.image});
  final List<PollChoice> choices;
  final int? totalVotes;
  final Media? image;
}

/// A card for a Google+ community, collection or profile embedded in a post.
class EntityCard {
  EntityCard({this.title, this.subtitle, this.url, this.cover});
  final String? title;
  final String? subtitle;
  final String? url;
  final Media? cover;
}

class Comment {
  Comment({required this.author, this.time, required this.html, this.media = const [], this.link});
  final Person author;
  final Stamp? time;
  final String html;
  final List<Media> media;
  final LinkCard? link;
}

class Audience {
  Audience({this.labels = const [], this.people = const [], this.isPublic = false, this.community, this.collection});

  /// Circles and other audience names, as written (e.g. "Public", "Friends").
  final List<String> labels;
  final List<Person> people;
  final bool isPublic;
  final String? community;
  final String? collection;

  /// One bucket used to group posts by audience.
  String get bucket {
    if (collection != null) return 'Collection: $collection';
    if (community != null) return community!.isEmpty ? 'Community' : 'Community: $community';
    if (isPublic) return 'Public';
    if (labels.isNotEmpty) return labels.first;
    if (people.isNotEmpty) return 'Specific people';
    return 'Private';
  }

  String describe() {
    final parts = <String>[...labels];
    if (people.isNotEmpty) parts.add(people.map((p) => p.name).join(', '));
    return parts.join(', ');
  }
}

/// The content shared from someone else's post.
class Reshare {
  Reshare({this.author, this.url, required this.html, this.media = const [], this.link, this.entity, this.place});
  final Person? author;
  final String? url;
  final String html;
  final List<Media> media;
  final LinkCard? link;
  final EntityCard? entity;
  final Place? place;
}

// ---------------------------------------------------------------------------
// Items: everything that becomes content in a PDF.

enum Section {
  posts('Posts'),
  events('Events'),
  activity('Activity'),
  communities('Communities'),
  collections('Collections'),
  photos('Photos not in posts'),
  bookmarks('+1s on websites'),
  circles('Circles');

  const Section(this.english);
  final String english;

  /// In the app's language.
  String get label => switch (this) {
        Section.posts => tr.secPosts,
        Section.events => tr.secEvents,
        Section.activity => tr.secActivity,
        Section.communities => tr.secCommunities,
        Section.collections => tr.secCollections,
        Section.photos => tr.secPhotos,
        Section.bookmarks => tr.secBookmarks,
        Section.circles => tr.secCircles,
      };
}

abstract class Item {
  Item({required this.id, required this.section, required this.type, this.date, required this.sourcePath});

  /// Stable id (the Google+ URL when there is one, else the source path).
  final String id;
  final Section section;

  /// Type label used for filtering and splitting, e.g. "Photo", "Reshare".
  final String type;
  final Stamp? date;
  final String sourcePath;

  /// Short title for previews, bookmarks and the post browser.
  String get title;

  /// Plain text used by search in the post browser.
  String get searchText => title;

  Iterable<Media> get allMedia => const [];

  int get mediaBytes => allMedia.fold(0, (s, m) => s + (m.isLocal ? m.size : 0));
}

class PostItem extends Item {
  PostItem({
    required super.id,
    required super.type,
    super.date,
    required super.sourcePath,
    this.url,
    required this.author,
    this.updated,
    required this.html,
    this.media = const [],
    this.link,
    this.place,
    this.poll,
    this.entity,
    this.reshare,
    required this.audience,
    this.plusOners = const [],
    this.resharers = const [],
    this.comments = const [],
    this.tags = const {},
    this.plainText = '',
    this.kindNote,
    super.section = Section.posts,
  });

  final String? url;
  final Person author;
  final Stamp? updated;
  final String html;
  final List<Media> media;
  final LinkCard? link;
  final Place? place;
  final Poll? poll;
  final EntityCard? entity;
  final Reshare? reshare;
  final Audience audience;
  final List<Person> plusOners;
  final List<Person> resharers;
  final List<Comment> comments;

  /// Every type that applies (a reshared album is both "Reshare" and "Album").
  final Set<String> tags;
  final String plainText;

  /// Extra line Google+ wrote for some posts (e.g. "Added photos to …").
  final String? kindNote;

  @override
  String get title {
    final t = plainText.trim().isNotEmpty ? plainText.trim() : (reshare != null ? _plain(reshare!.html) : '');
    if (t.isNotEmpty) return t.length > 80 ? '${t.substring(0, 80)}…' : t;
    if (link?.title != null) return link!.title!;
    return type;
  }

  @override
  String get searchText => '$plainText ${reshare != null ? _plain(reshare!.html) : ''} ${link?.title ?? ''} ${comments.map((c) => _plain(c.html)).join(' ')}';

  @override
  Iterable<Media> get allMedia sync* {
    yield* media;
    if (link?.image != null) yield link!.image!;
    if (entity?.cover != null) yield entity!.cover!;
    if (poll?.image != null) yield poll!.image!;
    for (final c in poll?.choices ?? const <PollChoice>[]) {
      if (c.image != null) yield c.image!;
    }
    if (reshare != null) {
      yield* reshare!.media;
      if (reshare!.link?.image != null) yield reshare!.link!.image!;
      if (reshare!.entity?.cover != null) yield reshare!.entity!.cover!;
    }
    for (final c in comments) {
      yield* c.media;
    }
  }
}

class Guest {
  Guest(this.person, this.status);
  final Person person;
  final String status; // the section header, e.g. "Yes (12)" → "Yes"
}

class EventItem extends Item {
  EventItem({
    required super.id,
    super.date,
    required super.sourcePath,
    required this.name,
    this.url,
    this.cover,
    this.creator,
    this.created,
    this.visibility,
    this.place,
    this.descriptionHtml = '',
    this.guests = const [],
    this.stream = const [],
    this.photos = const [],
  }) : super(section: Section.events, type: 'Event');

  final String name;
  final String? url;
  final Media? cover;
  final Person? creator;
  final Stamp? created;
  final String? visibility;
  final Place? place;
  final String descriptionHtml;
  final List<Guest> guests;

  /// Posts on the event's page.
  final List<Comment> stream;

  /// Photos in the event's folder that its page doesn't show itself.
  List<Media> photos;

  @override
  String get title => name;

  @override
  String get searchText => '$name ${_plain(descriptionHtml)} ${stream.map((c) => _plain(c.html)).join(' ')}';

  @override
  Iterable<Media> get allMedia sync* {
    if (cover != null) yield cover!;
    yield* photos;
    for (final c in stream) {
      yield* c.media;
    }
  }
}

/// One entry of an activity log: a comment on someone else's post, a +1, a
/// poll vote, …
class ActivityItem extends Item {
  ActivityItem({
    required super.id,
    required super.type,
    super.date,
    required super.sourcePath,
    required this.heading,
    this.url,
    this.html = '',
    this.audience,
    this.thumb,
  }) : super(section: Section.activity);

  final String heading;
  final String? url;
  final String html;
  final String? audience;
  final Media? thumb;

  @override
  String get title => heading;

  @override
  String get searchText => '$heading ${_plain(html)}';

  @override
  Iterable<Media> get allMedia sync* {
    if (thumb != null) yield thumb!;
  }
}

class CommunityItem extends Item {
  CommunityItem({
    required super.id,
    required super.sourcePath,
    required this.name,
    this.url,
    this.banner,
    this.facts = const [],
    this.categories = const [],
    this.postUrls = const [],
    this.memberCounts = const {},
  }) : super(section: Section.communities, type: 'Community');

  final String name;
  final String? url;
  final Media? banner;

  /// Label/value pairs such as "Community access" / "Anyone can join".
  final List<MapEntry<String, String>> facts;
  final List<String> categories;
  final List<String> postUrls;

  /// Role → number of people (Owners, Moderators, Members, …).
  final Map<String, int> memberCounts;

  @override
  String get title => name;

  @override
  Iterable<Media> get allMedia sync* {
    if (banner != null) yield banner!;
  }
}

class CollectionItem extends Item {
  CollectionItem({
    required super.id,
    required super.sourcePath,
    required this.name,
    this.url,
    this.audience,
    this.cover,
    this.facts = const [],
  }) : super(section: Section.collections, type: 'Collection');

  final String name;
  final String? url;
  final String? audience;
  final Media? cover;
  final List<MapEntry<String, String>> facts;

  @override
  String get title => name;

  @override
  Iterable<Media> get allMedia sync* {
    if (cover != null) yield cover!;
  }
}

/// Photos in the export that no post, event or comment shows, by album folder.
class PhotoGroupItem extends Item {
  PhotoGroupItem({
    required super.id,
    super.date,
    required super.sourcePath,
    required this.album,
    required this.photos,
  }) : super(section: Section.photos, type: 'Photos');

  final String album;
  final List<Media> photos;

  @override
  String get title => '$album (${photos.length})';

  @override
  Iterable<Media> get allMedia => photos;
}

class Bookmark {
  Bookmark(this.title, this.url, this.added);
  final String title;
  final String url;
  final Stamp? added;
}

class BookmarksItem extends Item {
  BookmarksItem({required super.id, required super.sourcePath, required this.name, required this.bookmarks})
      : super(section: Section.bookmarks, type: 'Bookmarks');
  final String name;
  final List<Bookmark> bookmarks;
  @override
  String get title => '$name (${bookmarks.length})';
}

class CircleItem extends Item {
  CircleItem({required super.id, required super.sourcePath, required this.name, required this.members})
      : super(section: Section.circles, type: 'Circle');
  final String name;
  final List<Person> members;
  @override
  String get title => '$name (${members.length})';
}

String _plain(String html) => plainTextOf(html);

/// Cheap HTML-to-text for titles and search (not for rendering).
String plainTextOf(String html) {
  final s = html
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), ' ')
      .replaceAll(RegExp(r'<[^>]+>'), '')
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&amp;', '&');
  return s.replaceAll(RegExp(r'\s+'), ' ').trim();
}

// ---------------------------------------------------------------------------

class ScanIssue {
  ScanIssue(this.path, this.message);
  final String path;
  final String message;
}

class ArchiveScan {
  ArchiveScan({
    required this.sourcePaths,
    required this.items,
    required this.issues,
    required this.ownerName,
    required this.fileCount,
    required this.totalBytes,
    required this.mediaFound,
    required this.mediaMissing,
    required this.mediaRemote,
    required this.missingRefs,
    required this.unknownFiles,
    required this.cjkRatio,
  });

  final List<String> sourcePaths;
  final List<Item> items;
  final List<ScanIssue> issues;

  /// The account owner, guessed from the most common post author.
  final String? ownerName;
  final int fileCount;
  final int totalBytes;
  final int mediaFound;
  final int mediaMissing;
  final int mediaRemote;
  final List<String> missingRefs;

  /// Files that are not recognized as anything (counted in the overview).
  final int unknownFiles;

  /// Share of letters that are CJK, to pick the main font.
  final double cjkRatio;
}
