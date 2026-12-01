// Viewer widgets on their own, with a fake page scope.

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_plus_viewer/core/model.dart';
import 'package:google_plus_viewer/viewer/blocks.dart';
import 'package:google_plus_viewer/viewer/media_tiles.dart';
import 'package:google_plus_viewer/viewer/style.dart';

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
}

void main() {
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
}
