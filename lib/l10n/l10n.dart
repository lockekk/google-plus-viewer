// The app's language. Strings live in the .arb files next to this one
// (app_en, app_zh = 简体中文, app_zh_TW = 繁體中文); `dart run
// tool/gen_strings.dart` makes strings.dart from them.
//
// Plain Dart: [tr] is global, not looked up from a BuildContext, so page
// layout, the statistics, the planner, the PDF export isolate and the
// command-line tools use it too. The language is chosen on the library
// screen; switching rebuilds every widget.

import 'strings.dart';

export 'strings.dart' show Strings;

/// Languages offered, in menu order: code → its own name.
const languages = {'zh': '简体中文', 'zh_TW': '繁體中文', 'en': 'English'};

/// Simplified Chinese unless the user picks another.
const defaultLanguage = 'zh';

String languageCode = defaultLanguage;
Strings tr = stringsFor(defaultLanguage);

/// Switches [tr] (and [languageCode]) to [code]; unknown codes mean the default.
void useLanguage(String code) {
  languageCode = languages.containsKey(code) ? code : defaultLanguage;
  tr = stringsFor(languageCode);
}

/// "January" / "1月".
String monthName(int m) => tr.monthNames.split(',')[m - 1];

/// "January 2015" / "2015年1月".
String monthYear(int year, int month) => tr.monthYear(monthName(month), year.toString());

/// "Jan 5, 2015" / "2015年1月5日".
String shortDate(int year, int month, int day) => tr.shortDate(tr.monthShort.split(',')[month - 1], day.toString(), year.toString());

/// The shown name of an item type. Types are stored in English (View options
/// filter on them), so only the display is translated.
String typeLabel(String type) => switch (type) {
  'Text' => tr.typeText,
  'Photo' => tr.typePhoto,
  'Album' => tr.typeAlbum,
  'Video' => tr.typeVideo,
  'Link' => tr.typeLink,
  'Reshare' => tr.typeReshare,
  'Poll' => tr.typePoll,
  'Community/Collection card' => tr.typeCommunityCollectioncard,
  'Check-in' => tr.typeCheckin,
  'Poll vote' => tr.typePollvote,
  '+1 on a comment' => tr.typePlusonacomment,
  '+1 on a post' => tr.typePlusonapost,
  'Comment on a post' => tr.typeCommentonapost,
  'Event' => tr.typeEvent,
  'Community' => tr.typeCommunity,
  'Collection' => tr.typeCollection,
  'Photos' => tr.typePhotos,
  'Bookmarks' => tr.typeBookmarks,
  'Circle' => tr.typeCircle,
  _ => type,
};

/// The shown name of an audience bucket (stored in English, like types).
String audienceLabel(String bucket) {
  if (bucket.startsWith('Collection: ')) return tr.audCollection(bucket.substring(12));
  if (bucket.startsWith('Community: ')) return tr.audCommunityNamed(bucket.substring(11));
  return switch (bucket) {
    'Community' => tr.audCommunity,
    'Public' => tr.audPublic,
    'Specific people' => tr.audSpecific,
    'Private' => tr.audPrivate,
    _ => bucket,
  };
}

/// The language for a POSIX locale such as `zh_TW.UTF-8` (the command-line
/// tools follow `LANG`): Traditional Chinese for Taiwan, Hong Kong and Macau,
/// Simplified for other Chinese, English otherwise.
String languageForLocale(String? locale) {
  final l = (locale ?? '').toLowerCase().replaceAll('-', '_');
  if (!l.startsWith('zh')) return 'en';
  return RegExp(r'^zh_(tw|hk|mo|hant)').hasMatch(l) ? 'zh_TW' : 'zh';
}
