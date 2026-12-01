// The app's languages: Simplified Chinese by default, Traditional Chinese and
// English on request, and every string present in each.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:google_plus_viewer/core/model.dart';
import 'package:google_plus_viewer/l10n/l10n.dart';

import '../tool/gen_strings.dart' as gen;

void main() {
  tearDown(() => useLanguage(defaultLanguage));

  test('Simplified Chinese is the default', () {
    expect(defaultLanguage, 'zh');
    useLanguage('xx'); // unknown → default
    expect(languageCode, 'zh');
    expect(tr.search, '搜索');
    expect(Section.posts.label, '帖子');
    expect(shortDate(2015, 1, 5), '2015年1月5日');
    expect(monthYear(2015, 12), '2015年12月');
    expect(tr.countPosts(44), '44 篇帖子');
  });

  test('Traditional Chinese and English', () {
    useLanguage('zh_TW');
    expect(tr.search, '搜尋');
    expect(Section.posts.label, '貼文');
    expect(typeLabel('Photo'), '相片');
    expect(audienceLabel('Public'), '公開');
    useLanguage('en');
    expect(shortDate(2015, 1, 5), 'Jan 5, 2015');
    expect(monthYear(2015, 12), 'December 2015');
    expect(tr.countPosts(1), '1 post');
    expect(tr.countPosts(44), '44 posts');
    // Stored values stay English whatever the language.
    expect(typeLabel('Some heading from the archive'), 'Some heading from the archive');
  });

  test('every language has every string', () {
    Map<String, Object?> arb(String n) => (jsonDecode(File('lib/l10n/app_$n.arb').readAsStringSync()) as Map).cast();
    Set<String> keys(Map<String, Object?> m) => m.keys.where((k) => !k.startsWith('@')).toSet();
    final en = keys(arb('en'));
    for (final n in ['zh', 'zh_TW']) {
      final other = arb(n);
      expect(keys(other), en, reason: n);
      for (final k in en) {
        expect((other[k] as String).trim(), isNotEmpty, reason: '$n $k');
      }
    }
  });

  test('strings.dart is up to date with the .arb files', () {
    expect(File('lib/l10n/strings.dart').readAsStringSync(), gen.generate('lib/l10n'), reason: 'run: dart run tool/gen_strings.dart');
  });

  test('command-line tools follow LANG', () {
    expect(languageForLocale('zh_CN.UTF-8'), 'zh');
    expect(languageForLocale('zh_TW.UTF-8'), 'zh_TW');
    expect(languageForLocale('zh_HK'), 'zh_TW');
    expect(languageForLocale('en_US.UTF-8'), 'en');
    expect(languageForLocale(null), 'en');
  });
}
