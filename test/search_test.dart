// Search by content and by person, time ranges, ordering and folding by post.
// Synthetic items only, never a real export.

import 'package:flutter_test/flutter_test.dart';
import 'package:google_plus_viewer/core/model.dart';
import 'package:google_plus_viewer/core/rich.dart';
import 'package:google_plus_viewer/core/search.dart';
import 'package:google_plus_viewer/l10n/l10n.dart';

PostItem _post(String id, String text, String date, {Person author = const Person('Ann Lee'), List<Comment> comments = const [], List<Person> plusOners = const []}) => PostItem(
      id: 'https://plus.google.com/+AnnLee/posts/$id',
      url: 'https://plus.google.com/+AnnLee/posts/$id',
      type: 'Text',
      date: Stamp.parse(date),
      sourcePath: 'Takeout/Google+ Stream/Posts/$id.html',
      author: author,
      html: text,
      plainText: text,
      audience: Audience(isPublic: true),
      comments: comments,
      plusOners: plusOners,
    );

void main() {
  // These tests check the English text; l10n_test covers the other languages.
  setUpAll(() => useLanguage('en'));
  final items = <Item>[
    _post('A1', 'Rainy day in Beijing', '2014-03-01T10:00:00Z', comments: [Comment(author: const Person('Bob Wong'), html: 'Stay dry')]),
    _post('B2', 'Sunny Beijing again, Beijing!', '2015-06-01T10:00:00Z', plusOners: const [Person('Bob Wong'), Person('Cy')]),
    _post('C3', 'Nothing here', '2016-01-01T10:00:00Z', author: const Person('Bob Wong')),
    ActivityItem(
      id: 'act1',
      type: 'Comment on a post',
      date: Stamp.parse('2014-03-02T10:00:00Z'),
      sourcePath: 'Takeout/Google+ Stream/ActivityLog/Comments.html',
      heading: 'Commented on post by Ann Lee',
      // Someone else's link to the same post uses the numeric id.
      url: 'https://plus.google.com/1234567890/posts/A1',
      html: 'Beijing rain is the worst',
    ),
  ];

  test('content search needs every word and orders newest first', () {
    final hits = runSearch(items, SearchQuery(text: 'beijing'));
    expect(hits.map((h) => h.item.id), [items[1].id, 'act1', items[0].id]);
    expect(runSearch(items, SearchQuery(text: 'beijing rain')).length, 2);
    expect(runSearch(items, SearchQuery(text: 'stay dry')).single.item, items[0]);
  });

  test('time range, oldest first and most matches', () {
    final in2014 = runSearch(items, SearchQuery(text: 'beijing', from: DateTime(2014), to: DateTime(2014, 12, 31)));
    expect(in2014.length, 2);
    final oldest = runSearch(items, SearchQuery(text: 'beijing', order: SearchOrder.oldest));
    expect(oldest.first.item, items[0]);
    final most = runSearch(items, SearchQuery(text: 'beijing', order: SearchOrder.relevance));
    expect(most.first.item, items[1]);
  });

  test('person search says how they were involved', () {
    final hits = runSearch(items, SearchQuery(text: 'bob', by: SearchBy.person));
    final roles = {for (final h in hits) h.item.id: h.roles};
    expect(roles[items[0].id], ['Commented']);
    expect(roles[items[1].id], ['+1']);
    expect(roles[items[2].id], ['Wrote']);
    expect(peopleNames(items).first, 'Bob Wong');
  });

  test('hits about the same post fold together', () {
    final groups = groupHits(runSearch(items, SearchQuery(text: 'beijing')));
    expect(groups.length, 2);
    final a1 = groups.firstWhere((g) => g.hits.length == 2);
    expect(a1.lead.item, items[0]);
  });

  test('history entries round-trip through JSON', () {
    final q = SearchQuery(text: 'x', by: SearchBy.person, from: DateTime(2014), order: SearchOrder.plusOnes)..count = 3;
    final r = SearchQuery.fromJson(q.toJson())!;
    expect(r.key, q.key);
    expect(r.count, 3);
  });

  test('typed Google+ markup becomes bold, italic and strikethrough', () {
    String show(String html) => parseRich(html).map((r) => '${r.bold ? 'B' : ''}${r.italic ? 'I' : ''}${r.strike ? 'S' : ''}[${r.text}]').join();
    expect(show('I *really* mean it'), '[I ]B[really][ mean it]');
    expect(show('_so_ -not saved- now'), 'I[so][ ]S[not saved][ now]');
    expect(show('不是-没保存-吧'), '[不是-没保存-吧]');
    expect(show('（-没保存-）'), '[（]S[没保存][）]');
    expect(show('*_both_*'), 'BI[both]');
    // Dates, numbers, file names and links are left as typed.
    expect(show('2014-03-01 and 3-5 people'), '[2014-03-01 and 3-5 people]');
    expect(show('file_306012_ x'), '[file_306012_ x]');
    expect(show('<a href="http://x.com/a_b_c">x.com/*a*</a>'), '[x.com/*a*]');
    expect(show('2 * 3 * 4'), '[2 * 3 * 4]');
    expect(show('already <b>bold</b>'), '[already ]B[bold]');
  });

  test('mentions and hashtags carry the name or tag to search for', () {
    final runs = parseRich('Hi <span class="proflinkWrapper"><span class="proflinkPrefix">+</span><a class="proflink" href="https://plus.google.com/123">Bob Wong</a></span> see <a class="ot-hashtag" href="https://plus.google.com/s/%23Beijing">#Beijing</a>');
    expect(runs.where((r) => r.person == 'Bob Wong').map((r) => r.text).join(), '+Bob Wong');
    expect(runs.singleWhere((r) => r.tag != null).tag, 'Beijing');
  });
}
