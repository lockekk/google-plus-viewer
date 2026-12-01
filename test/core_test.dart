// Tests for the archive reader, parsers and planner, using small synthetic
// files (never a real Takeout export).

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:google_plus_viewer/app/background.dart';
import 'package:google_plus_viewer/app/import_screen.dart' show scanJob, importJob;
import 'package:google_plus_viewer/app/migrate.dart' show moveAppData;
import 'package:google_plus_viewer/core/crc32.dart';
import 'package:google_plus_viewer/core/library.dart';
import 'package:google_plus_viewer/core/media_resolver.dart';
import 'package:google_plus_viewer/core/model.dart';
import 'package:google_plus_viewer/core/model_json.dart';
import 'package:google_plus_viewer/core/options.dart';
import 'package:google_plus_viewer/core/parse_html.dart';
import 'package:google_plus_viewer/core/parse_json.dart';
import 'package:google_plus_viewer/core/planner.dart';
import 'package:google_plus_viewer/core/render/text.dart';
import 'package:google_plus_viewer/core/rich.dart';
import 'package:google_plus_viewer/core/scanner.dart';
import 'package:google_plus_viewer/core/sources.dart';
import 'package:google_plus_viewer/core/stats.dart';
import 'package:google_plus_viewer/core/zip_reader.dart';
import 'package:google_plus_viewer/l10n/l10n.dart';

const postHtml = '''<html><head><meta charset="utf-8"></head><body><div style="margin-bottom:1em;"><div style="display:flex; align-items:center"><span><img class="author-photo" src="https://example.com/a.jpg" alt="Ada Example"><a href="https://plus.google.com/+Ada" class="author">Ada Example</a></span> - <a href="https://plus.google.com/+Ada/posts/abc">2014-07-30 01:47:35+1200</a><span> - Updated: 2014-07-30 02:00:00+1200</span></div><div class="main-content">你好，世界 #hello<br>Second line <a class="proflink" href="https://plus.google.com/1">Bob</a></div><div class="album"><a href="../Photos/Photos%20from%20posts/2014-07-30/p1.jpg" class="media-link"><img src="../Photos/Photos%20from%20posts/2014-07-30/p1.jpg" class="media"></a><a href="../Photos/Photos%20from%20posts/WRONG/p2.png" class="media-link"><img src="../Photos/Photos%20from%20posts/WRONG/p2.png" class="media"></a></div></div><div class="visibility">Shared with: Public, <a href="https://plus.google.com/circles/x">Friends</a>, <a href="https://plus.google.com/2">Carol</a></div><div class="post-activity"><div class="plus-oners">+1'd by: <a href="https://plus.google.com/3">Dan</a>, <a href="https://plus.google.com/4">Eve</a></div></div><div class="comments"><div class="comment"><a href="https://plus.google.com/3" class="author">Dan</a><span class="time"> - 2014-07-30 01:50:00+1200</span><div class="comment-content">Nice!</div></div></div></body></html>''';

/// A stored (uncompressed) zip built by hand.
Uint8List storedZip(Map<String, List<int>> files) {
  final out = BytesBuilder();
  final central = BytesBuilder();
  void u16(BytesBuilder b, int v) => b.add([v & 0xff, v >> 8 & 0xff]);
  void u32(BytesBuilder b, int v) => b.add([v & 0xff, v >> 8 & 0xff, v >> 16 & 0xff, v >> 24 & 0xff]);
  for (final e in files.entries) {
    final name = e.key.codeUnits;
    final crc = Crc32.of(e.value);
    final off = out.length;
    u32(out, 0x04034b50);
    u16(out, 20);
    u16(out, 0x800);
    u16(out, 0);
    u32(out, 0);
    u32(out, crc);
    u32(out, e.value.length);
    u32(out, e.value.length);
    u16(out, name.length);
    u16(out, 0);
    out.add(name);
    out.add(e.value);
    u32(central, 0x02014b50);
    u16(central, 20);
    u16(central, 20);
    u16(central, 0x800);
    u16(central, 0);
    u32(central, 0);
    u32(central, crc);
    u32(central, e.value.length);
    u32(central, e.value.length);
    u16(central, name.length);
    u16(central, 0);
    u16(central, 0);
    u16(central, 0);
    u16(central, 0);
    u32(central, 0);
    u32(central, off);
    central.add(name);
  }
  final cdOff = out.length;
  final cd = central.toBytes();
  out.add(cd);
  u32(out, 0x06054b50);
  u16(out, 0);
  u16(out, 0);
  u16(out, files.length);
  u16(out, files.length);
  u32(out, cd.length);
  u32(out, cdOff);
  u16(out, 0);
  return out.toBytes();
}

void main() {
  // These tests check the English text; l10n_test covers the other languages.
  setUpAll(() => useLanguage('en'));
  test('Stamp parses Takeout dates and keeps the local offset', () {
    final s = Stamp.parse('2014-07-30 01:47:35+1200')!;
    expect(s.utc, DateTime.utc(2014, 7, 29, 13, 47, 35));
    expect(s.wall.hour, 1);
    expect(Stamp.parse('2012-06-28T14:00+0800')!.wall.hour, 14);
    expect(Stamp.parse('20190228T122310+1300')!.year, 2019);
  });

  test('post HTML parses text, album, audience, +1s and comments', () {
    final r = MediaResolver({});
    final p = parsePostHtml(postHtml, 'Takeout/Google+ Stream/Posts/x.html', r)!;
    expect(p.author.name, 'Ada Example');
    expect(p.url, 'https://plus.google.com/+Ada/posts/abc');
    expect(p.plainText, contains('你好'));
    expect(p.media, hasLength(2));
    expect(p.type, 'Album');
    expect(p.audience.isPublic, isTrue);
    expect(p.audience.labels, containsAll(['Public', 'Friends']));
    expect(p.audience.people.single.name, 'Carol');
    expect(p.plusOners.map((e) => e.name), ['Dan', 'Eve']);
    expect(p.comments.single.html, 'Nice!');
    expect(p.updated, isNotNull);
  });

  test('media found by id when Takeout renamed the folder', () {
    final files = {
      'Takeout/Google+ Stream/Photos/Photos from posts/7-30-14/p2.png': VFile('Takeout/Google+ Stream/Photos/Photos from posts/7-30-14/p2.png', 10, 0),
    };
    final r = MediaResolver(files);
    final m = r.media('../Photos/Photos%20from%20posts/WRONG/p2.png', 'Takeout/Google+ Stream/Posts');
    expect(m.isLocal, isTrue);
    expect(r.media('../Photos/nothing.jpg', 'Takeout/Google+ Stream/Posts').isMissing, isTrue);
  });

  test('JSON posts parse', () {
    final p = parsePostJson('{"url":"u","creationTime":"2015-01-02 03:04:05+0000","author":{"displayName":"Ada"},"content":"Hi <b>there</b>","postAcl":{"visibleToStandardAcl":{"circles":[{"type":"CIRCLE_TYPE_PUBLIC"}]}},"comments":[{"author":{"displayName":"Bob"},"content":"yo"}],"plusOnes":[{"plusOner":{"displayName":"Cy"}}]}', 'x.json', MediaResolver({}))!;
    expect(p.audience.isPublic, isTrue);
    expect(p.comments.single.author.name, 'Bob');
    expect(p.plusOners.single.name, 'Cy');
  });

  test('zip reader reads entries, checks CRC and never writes', () async {
    final dir = await Directory.systemTemp.createTemp('gp2p');
    final zip = File('${dir.path}/t.zip');
    await zip.writeAsBytes(storedZip({
      'Takeout/Google+ Stream/Posts/20140730 - Hello.html': postHtml.codeUnits.map((c) => c & 0xff).toList(),
      'Takeout/Google+ Stream/Photos/Photos from posts/7-30-14/p2.png': [1, 2, 3],
    }));
    final before = await zip.stat();
    final z = await ZipReader.open(zip.path);
    expect(z.entries, hasLength(2));
    expect(await z.read(z.entries[1]), [1, 2, 3]);
    await z.close();
    final src = await SourceSet.open([zip.path]);
    final scan = await Scanner(src).scan();
    expect(scan.items.whereType<PostItem>(), hasLength(1));
    expect(await src.verifyUnchanged(), isEmpty);
    await src.close();
    final after = await zip.stat();
    expect(after.modified, before.modified);
    expect(after.size, before.size);
    await dir.delete(recursive: true);
  });

  test('a Takeout split into several zips imports as one archive', () async {
    final dir = await Directory.systemTemp.createTemp('gp2p');
    final post = postHtml.codeUnits.map((c) => c & 0xff).toList();
    // Part 1: the post. Part 2: its photo, plus the same post again (overlapping parts).
    final a = File('${dir.path}/takeout-20190101T000000Z-001.zip');
    final b = File('${dir.path}/takeout-20190101T000000Z-002.zip');
    await a.writeAsBytes(storedZip({'Takeout/Google+ Stream/Posts/20140730 - Hello.html': post}));
    await b.writeAsBytes(storedZip({
      'Takeout/Google+ Stream/Photos/Photos from posts/7-30-14/p2.png': [1, 2, 3],
      'Takeout/Google+ Stream/Posts/20140730 - Hello.html': post,
    }));
    final src = await SourceSet.open([a.path, b.path]);
    expect(src.sources, hasLength(2));
    expect(src.files, hasLength(2), reason: 'the post in both parts counts once');
    final scan = await Scanner(src).scan();
    final posts = scan.items.whereType<PostItem>().toList();
    expect(posts, hasLength(1));
    // The photo in part 2 is found from the post in part 1.
    final m = posts.single.media.where((m) => m.path != null).toList();
    expect(m, isNotEmpty);
    expect(await src.read(src.files[m.first.path]!), [1, 2, 3]);
    await src.close();
    await dir.delete(recursive: true);
  });

  test('import screen jobs run in a background isolate', () async {
    // Their closures must be sendable: a task made inside a widget method
    // drags the widget along and fails with "object is unsendable".
    final dir = await Directory.systemTemp.createTemp('gp2p');
    final zip = File('${dir.path}/takeout-20190101T000000Z-001.zip');
    await zip.writeAsBytes(storedZip({'Takeout/Google+ Stream/Posts/20140730 - Hello.html': postHtml.codeUnits.map((c) => c & 0xff).toList()}));
    final progress = <Object?>[];
    final scan = await BackgroundJob.start<Object?>(scanJob([zip.path]), progress.add).result as ArchiveScan;
    expect(scan.items.whereType<PostItem>(), hasLength(1));
    final lib = '${dir.path}/lib';
    final r = await BackgroundJob.start<Object?>(importJob([zip.path], lib, scan), progress.add).result as List;
    expect((r[0] as Map)['itemCount'], scan.items.length);
    await dir.delete(recursive: true);
  });

  test('data from the old app id moves to the new folder once', () async {
    final dir = await Directory.systemTemp.createTemp('gp2p');
    final old = '${dir.path}/com.lockekk.googleplug2pdf', now = '${dir.path}/com.lockekk.googleplusviewer';
    await Directory('$old/Library/a1').create(recursive: true);
    await File('$old/Library/a1/meta.json').writeAsString('{}');
    await File('$old/shared_preferences.json').writeAsString('{"flutter.libraryRoot":"/x"}');
    await moveAppData(old, now);
    expect(await File('$now/Library/a1/meta.json').exists(), isTrue);
    expect(await File('$now/shared_preferences.json').readAsString(), contains('libraryRoot'));
    expect(await Directory(old).exists(), isFalse, reason: 'emptied old folder is removed');
    // Nothing to move the second time, and nothing already there is replaced.
    await Directory('$old/Library').create(recursive: true);
    await moveAppData(old, now);
    expect(await File('$now/Library/a1/meta.json').exists(), isTrue);
    expect(await Directory('$old/Library').exists(), isTrue);
    await dir.delete(recursive: true);
  });

  test('planner splits by year and by size', () {
    final r = MediaResolver({});
    final p1 = parsePostHtml(postHtml, 'a.html', r)!;
    final p2 = parsePostHtml(postHtml.replaceAll('2014-07-30', '2016-01-01').replaceAll('posts/abc', 'posts/def'), 'b.html', r)!;
    final o = ConvertOptions()
      ..split1 = SplitBy.year
      ..split2 = SplitBy.none;
    final plan = buildPlan([p1, p2], o);
    expect(plan.files.map((f) => f.title), ['Posts · 2014', 'Posts · 2016']);
    o.excludedIds = {p1.id};
    expect(buildPlan([p1, p2], o).files, hasLength(1));
  });

  test('index JSON round-trips', () {
    final p = parsePostHtml(postHtml, 'a.html', MediaResolver({}))!;
    final back = itemFromJson(itemToJson(p)) as PostItem;
    expect(back.plainText, p.plainText);
    expect(back.comments.single.author.name, 'Dan');
    expect(back.date!.utc, p.date!.utc);
  });

  test('line splitter breaks CJK between characters but keeps punctuation attached', () {
    final parts = lineSplitter('你好，世界 hello world');
    expect(parts, containsAllInOrder(['你', '好，', '世', '界 ']));
    expect(parts.join(), '你好，世界 hello world');
  });

  test('rich text keeps links and line breaks', () {
    final runs = parseRich('a<br><b>b</b> <a href="https://x">x</a>');
    expect(runs.map((r) => r.text).join(), 'a\nb x');
    expect(runs.firstWhere((r) => r.url != null).url, 'https://x');
  });

  test('CSV parser handles quotes and commas', () {
    expect(parseCsv('"a","b,c"\n"d ""e""",f\n'), [
      ['a', 'b,c'],
      ['d "e"', 'f'],
    ]);
  });

  test('stats count posts, comments and +1s', () {
    final p = parsePostHtml(postHtml, 'a.html', MediaResolver({}))!;
    final scan = ArchiveScan(sourcePaths: [], items: [p], issues: [], ownerName: 'Ada Example', fileCount: 1, totalBytes: 1, mediaFound: 0, mediaMissing: 0, mediaRemote: 0, missingRefs: [], unknownFiles: 0, cjkRatio: 0.5);
    final s = ArchiveStats.compute(scan, StatsFilter());
    expect(s.posts, 1);
    expect(s.commentsReceived, 1);
    expect(s.plusOnesReceived, 2);
    expect(s.hashtags['#hello'], 1);
  });

  test('file names Windows can store', () {
    expect(windowsSafeName('a:b?.jpg'), 'a_b_.jpg');
    expect(windowsSafeName('Notes from the trip...'), 'Notes from the trip___');
    expect(windowsSafeName('ends with space '), 'ends with space_');
    expect(windowsSafeName('CON'), '_CON');
    expect(windowsSafeName('com1.txt'), '_com1.txt');
    expect(windowsSafeName('console.html'), 'console.html');
    expect(windowsSafeName('北京 下雨.html'), '北京 下雨.html');
  });
}
