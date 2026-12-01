// Developer harness, active only when GP2P_DEV_DIR is set: the app watches
// <dir>/cmd for one command per write and saves screenshots of itself, so
// layouts can be checked from scripts without screen-recording permission.
//
//   shot <name>      save <dir>/<name>.png
//   page <n>         go to page n (1-based) in the viewer
//   doc <n>          open document n (1-based)
//   stats            open statistics
//   back             close the top screen
//   scroll <px>      scroll the statistics page
//   png <path>       save the whole statistics page as a PNG
//   search [text]    open the search screen (and search for text)
//   dual [off]       two pages side by side (or one)
//   nav [forward]    viewer Back (or Forward)
//   result <n>       open the n-th result row in the search screen
//   snav [forward]   search screen Back (or Forward)
//   unfold           search screen: unfold all
//   sscroll <px>     scroll the search results
//   import <a|b|c>  library: import these zips or folders together

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

class DevHarness {
  DevHarness._();
  static final instance = DevHarness._();

  final boundary = GlobalKey();
  final navigator = GlobalKey<NavigatorState>();
  final handlers = <String, FutureOr<void> Function(String arg)>{};
  String? get dir => Platform.environment['GP2P_DEV_DIR'];

  void start() {
    final d = dir;
    if (d == null) return;
    final prev = FlutterError.onError;
    FlutterError.onError = (details) {
      File('$d/errors.txt').writeAsStringSync('${details.exceptionAsString()}\n${details.stack}\n\n', mode: FileMode.append);
      prev?.call(details);
    };
    final cmd = File('$d/cmd');
    var last = '';
    Timer.periodic(const Duration(milliseconds: 300), (_) async {
      if (!await cmd.exists()) return;
      final text = (await cmd.readAsString()).trim();
      if (text.isEmpty || text == last) return;
      last = text;
      final parts = text.split(' ');
      final name = parts.first;
      final arg = parts.skip(1).join(' ').split('#').first.trim();
      try {
        if (name == 'shot') {
          await _shot(arg);
        } else if (name == 'back') {
          navigator.currentState?.maybePop();
        } else {
          await handlers[name]?.call(arg);
        }
        await File('$d/done').writeAsString(text);
      } on Object catch (e) {
        await File('$d/done').writeAsString('$text ERROR $e');
      }
    });
  }

  Future<void> _shot(String name) async {
    // The window may be hidden (no vsync); force a fresh frame first.
    for (var i = 0; i < 3; i++) {
      WidgetsBinding.instance.scheduleForcedFrame();
      await WidgetsBinding.instance.endOfFrame.timeout(const Duration(seconds: 2), onTimeout: () {});
    }
    final ro = boundary.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (ro == null) return;
    final img = await ro.toImage(pixelRatio: 1.5);
    final png = await img.toByteData(format: ui.ImageByteFormat.png);
    await File('$dir/$name.png').writeAsBytes(png!.buffer.asUint8List());
  }
}
