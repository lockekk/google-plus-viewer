import 'model.dart';
import '../l10n/l10n.dart';

enum SplitBy {
  none('Nothing'),
  section('Section'),
  year('Year'),
  month('Month'),
  type('Post type'),
  audience('Audience');

  const SplitBy(this.english);
  final String english;

  /// In the app's language.
  String get label => switch (this) {
        SplitBy.none => tr.splitNone,
        SplitBy.section => tr.splitSection,
        SplitBy.year => tr.splitYear,
        SplitBy.month => tr.splitMonth,
        SplitBy.type => tr.splitType,
        SplitBy.audience => tr.splitAudience,
      };
}

enum ImageQuality {
  original('Original', 'Embeds every photo exactly as it is in the archive.'),
  high('High', 'Photos larger than 2400 px are scaled down (JPEG quality 90).'),
  compact('Compact', 'Photos larger than 1600 px are scaled down (JPEG quality 80). Much smaller files.');

  const ImageQuality(this.english, this.englishHelp);
  final String english;
  final String englishHelp;

  /// In the app's language.
  String get label => switch (this) {
        ImageQuality.original => tr.qOriginal,
        ImageQuality.high => tr.qHigh,
        ImageQuality.compact => tr.qCompact,
      };

  String get help => switch (this) {
        ImageQuality.original => tr.qOriginalHelp,
        ImageQuality.high => tr.qHighHelp,
        ImageQuality.compact => tr.qCompactHelp,
      };
}

enum GifMode {
  firstFrame('First frame'),
  frameStrip('Strip of frames');

  const GifMode(this.english);
  final String english;

  /// In the app's language.
  String get label => switch (this) {
        GifMode.firstFrame => tr.gifFirst,
        GifMode.frameStrip => tr.gifStrip,
      };
}

enum PaperSize {
  a4('A4', 595.28, 841.89),
  letter('US Letter', 612, 792),
  a5('A5', 419.53, 595.28);

  const PaperSize(this.label, this.width, this.height);
  final String label;
  final double width;
  final double height;
}

enum AlbumLayout {
  grid('Grid'),
  fullWidth('One photo per row');

  const AlbumLayout(this.english);
  final String english;

  /// In the app's language.
  String get label => switch (this) {
        AlbumLayout.grid => tr.layoutGrid,
        AlbumLayout.fullWidth => tr.layoutRows,
      };
}

enum TimeDisplay {
  asPosted('Time where it was posted'),
  utc('UTC');

  const TimeDisplay(this.english);
  final String english;

  /// In the app's language.
  String get label => switch (this) {
        TimeDisplay.asPosted => tr.timeAsPosted,
        TimeDisplay.utc => tr.timeUtc,
      };
}

/// Everything the user can choose. Plain data so it can be sent to an isolate
/// and saved between runs.
class ConvertOptions {
  ConvertOptions();

  // What to include
  Set<Section> sections = {Section.posts, Section.events, Section.activity, Section.communities, Section.collections, Section.photos};
  Set<String> excludedTypes = {'+1 on a post', '+1 on a comment'};
  Set<String> excludedAudiences = {};
  DateTime? from;
  DateTime? to;
  Set<String> excludedIds = {};

  // How to split
  SplitBy split1 = SplitBy.section;
  SplitBy split2 = SplitBy.year;

  /// Start a new part when a file would grow past this (0 = no limit).
  int maxFileMB = 500;

  // Layout
  PaperSize paper = PaperSize.a4;
  double fontSize = 10.5;
  ImageQuality quality = ImageQuality.original;
  AlbumLayout albumLayout = AlbumLayout.grid;
  GifMode gifMode = GifMode.firstFrame;
  TimeDisplay time = TimeDisplay.asPosted;
  bool newestFirst = false;
  bool coverPage = true;
  bool tableOfContents = true;
  bool showComments = true;
  bool showPlusOnes = true;
  bool showPeople = true;
  bool showAudience = true;
  bool showLinks = true;
  bool onePostPerPage = false;

  /// Copy videos (and animated GIFs) next to the PDFs and link to them.
  bool copyMedia = true;

  /// Try to download images that are not in the archive (most are gone).
  bool fetchRemote = false;

  String titlePrefix = 'Google+';

  ConvertOptions copy() => ConvertOptions.fromJson(toJson());

  Map<String, Object?> toJson() => {
        'sections': sections.map((s) => s.name).toList(),
        'excludedTypes': excludedTypes.toList(),
        'excludedAudiences': excludedAudiences.toList(),
        'from': from?.toIso8601String(),
        'to': to?.toIso8601String(),
        'excludedIds': excludedIds.toList(),
        'split1': split1.name,
        'split2': split2.name,
        'maxFileMB': maxFileMB,
        'paper': paper.name,
        'fontSize': fontSize,
        'quality': quality.name,
        'albumLayout': albumLayout.name,
        'gifMode': gifMode.name,
        'time': time.name,
        'newestFirst': newestFirst,
        'coverPage': coverPage,
        'tableOfContents': tableOfContents,
        'showComments': showComments,
        'showPlusOnes': showPlusOnes,
        'showPeople': showPeople,
        'showAudience': showAudience,
        'showLinks': showLinks,
        'onePostPerPage': onePostPerPage,
        'copyMedia': copyMedia,
        'fetchRemote': fetchRemote,
        'titlePrefix': titlePrefix,
      };

  factory ConvertOptions.fromJson(Map<String, Object?> j) {
    T pick<T extends Enum>(List<T> values, Object? name, T fallback) =>
        values.firstWhere((v) => v.name == name, orElse: () => fallback);
    final o = ConvertOptions();
    List<String> strs(Object? v) => v is List ? v.map((e) => e.toString()).toList() : const [];
    if (j['sections'] != null) {
      o.sections = strs(j['sections']).map((n) => pick(Section.values, n, Section.posts)).toSet();
    }
    if (j['excludedTypes'] != null) o.excludedTypes = strs(j['excludedTypes']).toSet();
    o.excludedAudiences = strs(j['excludedAudiences']).toSet();
    o.from = DateTime.tryParse((j['from'] ?? '').toString());
    o.to = DateTime.tryParse((j['to'] ?? '').toString());
    o.excludedIds = strs(j['excludedIds']).toSet();
    o.split1 = pick(SplitBy.values, j['split1'], o.split1);
    o.split2 = pick(SplitBy.values, j['split2'], o.split2);
    o.maxFileMB = (j['maxFileMB'] as num?)?.toInt() ?? o.maxFileMB;
    o.paper = pick(PaperSize.values, j['paper'], o.paper);
    o.fontSize = (j['fontSize'] as num?)?.toDouble() ?? o.fontSize;
    o.quality = pick(ImageQuality.values, j['quality'], o.quality);
    o.albumLayout = pick(AlbumLayout.values, j['albumLayout'], o.albumLayout);
    o.gifMode = pick(GifMode.values, j['gifMode'], o.gifMode);
    o.time = pick(TimeDisplay.values, j['time'], o.time);
    bool b(String k, bool d) => j[k] is bool ? j[k] as bool : d;
    o.newestFirst = b('newestFirst', o.newestFirst);
    o.coverPage = b('coverPage', o.coverPage);
    o.tableOfContents = b('tableOfContents', o.tableOfContents);
    o.showComments = b('showComments', o.showComments);
    o.showPlusOnes = b('showPlusOnes', o.showPlusOnes);
    o.showPeople = b('showPeople', o.showPeople);
    o.showAudience = b('showAudience', o.showAudience);
    o.showLinks = b('showLinks', o.showLinks);
    o.onePostPerPage = b('onePostPerPage', o.onePostPerPage);
    o.copyMedia = b('copyMedia', o.copyMedia);
    o.fetchRemote = b('fetchRemote', o.fetchRemote);
    o.titlePrefix = (j['titlePrefix'] ?? o.titlePrefix).toString();
    return o;
  }
}
