// Viewer widgets on their own, with a fake page scope.

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_plus_viewer/core/model.dart';
import 'package:google_plus_viewer/core/options.dart';
import 'package:google_plus_viewer/viewer/blocks.dart';
import 'package:google_plus_viewer/viewer/media_tiles.dart';
import 'package:google_plus_viewer/viewer/style.dart';
import 'package:google_plus_viewer/l10n/l10n.dart';

class _Scope implements ViewerScope {
  final hidden = <String>[];
  final people = <String>[];
  @override
  VStyle get style => VStyle(cjk: false);
  @override
  double get zoom => 1;
  @override
  String diskPath(String p) => p;
  @override
  GestureRecognizer link(String url) => TapGestureRecognizer();
  @override
  GestureRecognizer tap(VoidCallback f) => TapGestureRecognizer()..onTap = f;
  @override
  void openMedia(Media m, List<Media> siblings) {}
  @override
  bool isHidden(String id) => hidden.contains(id);
  @override
  void toggleHidden(String id) => hidden.add(id);
  @override
  bool isDeleted(String p) => false;
  @override
  void findPerson(String name) => people.add(name);
  @override
  void findText(String text) {}
  final folds = <String>[];
  @override
  void toggleFold(String id) => folds.add(id);
}

void main() {
  // These tests check the English text; l10n_test covers the other languages.
  setUpAll(() => useLanguage('en'));
  testWidgets('post header: Hide shows on hover, the name searches for the person', (t) async {
    final scope = _Scope();
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 500,
          child: PostHeader(author: 'Ann Lee', meta: 'Jan 5, 2016', scope: scope, hideId: 'p1', onAuthor: () => scope.findPerson('Ann Lee')),
        ),
      ),
    ));
    double opacity() => t.widget<AnimatedOpacity>(find.ancestor(of: find.text('Hide'), matching: find.byType(AnimatedOpacity))).opacity;
    expect(opacity(), 0, reason: 'no Hide button on every post');

    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(t.getCenter(find.byType(PostHeader)));
    await t.pumpAndSettle();
    expect(opacity(), 1);

    await t.tap(find.text('Hide'));
    expect(scope.hidden, ['p1']);

    await t.tap(find.text('Ann Lee'));
    expect(scope.people, ['Ann Lee']);

    await mouse.moveTo(const Offset(900, 500));
    await t.pumpAndSettle();
    expect(opacity(), 0);
    await mouse.removePointer();
  });

  testWidgets('long posts fold to their first lines, with Show more', (t) async {
    final st = VStyle(cjk: false);
    PostItem post(String id, int lines) => PostItem(
          id: id,
          type: 'Text',
          sourcePath: 'x',
          author: const Person('Ann Lee'),
          html: List.generate(lines, (i) => 'Line $i').join('<br>'),
          audience: Audience(),
        );
    List<VText> texts(List<VBlock> b) => b.whereType<VText>().toList();
    var folded = true;
    final b = BlockBuilder(st, ConvertOptions(), hidden: {}, showHidden: true, folded: (_) => folded);

    final short = b.item(post('short', foldOver));
    expect(texts(short).first.maxLines, isNull);
    expect(b.long, isEmpty);

    final long = b.item(post('long', foldOver + 15));
    expect(texts(long).first.maxLines, foldTo);
    expect(texts(long).first.lineBottoms, hasLength(foldTo));
    expect(b.long, {'long'});

    // The bar under it says how much is left out, and toggles that post.
    final scope = _Scope();
    final bar = long.whereType<VBox>().last;
    await t.pumpWidget(MaterialApp(home: Scaffold(body: bar.build(scope))));
    expect(find.text('Show more  ·  25 more lines'), findsOneWidget);
    await t.tap(find.text('Show more  ·  25 more lines'));
    expect(scope.folds, ['long']);

    folded = false;
    final open = b.item(post('long', foldOver + 15));
    expect(texts(open).first.maxLines, isNull);
    await t.pumpWidget(MaterialApp(home: Scaffold(body: open.whereType<VBox>().last.build(scope))));
    expect(find.text('Show less'), findsOneWidget);
  });
}
