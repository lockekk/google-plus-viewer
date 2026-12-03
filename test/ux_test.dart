// The pieces of the macOS UX pass: the command registry behind the menu bar,
// the shared alerts, sheet sizing, the window title, and the menu bar itself.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_plus_viewer/app/app_menu.dart';
import 'package:google_plus_viewer/app/commands.dart';
import 'package:google_plus_viewer/app/dialogs.dart';
import 'package:google_plus_viewer/app/window_title.dart';
import 'package:google_plus_viewer/l10n/l10n.dart';

void main() {
  tearDown(() => useLanguage(defaultLanguage));

  group('AppCommands', () {
    test('the screen on top decides what is available', () async {
      final c = AppCommands.instance;
      final home = Object(), viewer = Object();
      var homeRan = 0, viewerRan = 0;
      c.register(home, {'importZips': () => homeRan++});
      c.register(viewer, {'export': () => viewerRan++, 'zoomIn': () {}});
      expect(c.action('export'), isNotNull);
      expect(c.action('importZips'), isNull, reason: 'the library is under the viewer');
      c.action('export')!();
      expect(viewerRan, 1);
      c.unregister(viewer);
      expect(c.action('export'), isNull);
      expect(c.action('importZips'), isNotNull);
      c.action('importZips')!();
      expect(homeRan, 1);
      c.unregister(home);
      expect(c.action('importZips'), isNull);
    });

    test('registering again keeps the screen\'s place in the stack', () {
      final c = AppCommands.instance;
      final below = Object(), above = Object();
      c.register(below, {'a': () {}});
      c.register(above, {'b': () {}});
      // `below` registers again (a rebuild): it must not jump over `above`.
      c.register(below, {'a': () {}});
      expect(c.action('b'), isNotNull);
      expect(c.action('a'), isNull);
      c.unregister(above);
      c.unregister(below);
    });

    test('flags follow the screen on top', () {
      final c = AppCommands.instance;
      final a = Object(), b = Object();
      c.register(a, {}, flags: {'sidebar': true});
      expect(c.flag('sidebar'), isTrue);
      c.register(b, {});
      expect(c.flag('sidebar'), isFalse, reason: 'b has no such flag');
      c.unregister(b);
      expect(c.flag('sidebar'), isTrue);
      c.unregister(a);
      expect(c.flag('sidebar'), isFalse);
    });

    test('listeners hear changes once, and not when nothing changed', () async {
      final c = AppCommands.instance;
      final o = Object();
      var heard = 0;
      void l() => heard++;
      c.addListener(l);
      c.register(o, {'x': () {}}, flags: {'f': true});
      c.register(o, {'x': () {}}, flags: {'f': true}); // a rebuild: same ids, same flags
      await Future<void>.delayed(Duration.zero);
      expect(heard, 1);
      c.register(o, {'x': () {}}, flags: {'f': false});
      await Future<void>.delayed(Duration.zero);
      expect(heard, 2);
      c.unregister(o);
      await Future<void>.delayed(Duration.zero);
      expect(heard, 3);
      c.removeListener(l);
    });
  });

  group('AppCommands and routes', () {
    testWidgets('a dialog over a screen blocks its commands until it closes', (t) async {
      final owner = Object();
      var ran = 0;
      AppCommands.instance.register(owner, {'print': () => ran++});
      addTearDown(() => AppCommands.instance.unregister(owner));
      await t.pumpWidget(MaterialApp(
        navigatorObservers: [CommandsObserver()],
        home: Builder(builder: (c) => TextButton(onPressed: () => showDialog<void>(context: c, builder: (_) => const AlertDialog(title: Text('Busy'))), child: const Text('go'))),
      ));
      expect(AppCommands.instance.has('print'), isTrue);
      await t.tap(find.text('go'));
      await t.pumpAndSettle();
      expect(AppCommands.instance.has('print'), isFalse, reason: 'File > Print must not open a second dialog');
      AppCommands.instance.invoke('print');
      expect(ran, 0);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(AppCommands.instance.has('print'), isTrue);
      AppCommands.instance.invoke('print');
      expect(ran, 1);
    });

    testWidgets('a screen sliding away blocks commands until it is gone', (t) async {
      await t.pumpWidget(MaterialApp(navigatorObservers: [CommandsObserver()], home: const Scaffold(body: Text('home'))));
      final nav = t.state<NavigatorState>(find.byType(Navigator));
      nav.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('page'))));
      await t.pumpAndSettle();
      expect(AppCommands.instance.blocked, isFalse);
      nav.pop();
      await t.pump(const Duration(milliseconds: 50));
      expect(AppCommands.instance.blocked, isTrue, reason: 'the departing screen is still on show');
      await t.pumpAndSettle();
      expect(AppCommands.instance.blocked, isFalse);
    });

    test('a menu click runs the latest registration, not the one it was built with', () {
      final c = AppCommands.instance;
      final o = Object();
      final ran = <String>[];
      c.register(o, {'x': () => ran.add('old')});
      c.register(o, {'x': () => ran.add('new')}); // same ids, new closure
      c.invoke('x');
      expect(ran, ['new']);
      c.unregister(o);
    });
  });

  group('alerts', () {
    Future<void> open(WidgetTester t, void Function(Future<Object?>) got, Future<Object?> Function(BuildContext) show) async {
      await t.pumpWidget(MaterialApp(
        home: Builder(
          builder: (c) => TextButton(onPressed: () => got(show(c)), child: const Text('go')),
        ),
      ));
      await t.tap(find.text('go'));
      await t.pumpAndSettle();
    }

    testWidgets('confirmAlert: Cancel is false, the verb is true', (t) async {
      Future<Object?>? r;
      await open(t, (f) => r = f, (c) => confirmAlert(c, title: 'Remove “X”?', body: 'Body text', confirm: 'Remove'));
      expect(find.text('Remove “X”?'), findsOneWidget);
      expect(find.text('Body text'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Remove'), findsOneWidget);
      // Cancel on the leading side, the verb on the trailing side.
      expect(t.getCenter(find.text(tr.cancel)).dx, lessThan(t.getCenter(find.text('Remove')).dx));
      await t.tap(find.text(tr.cancel));
      await t.pumpAndSettle();
      expect(await r, false);

      await t.tap(find.text('go'));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(FilledButton, 'Remove'));
      await t.pumpAndSettle();
      expect(await r, true);
    });

    testWidgets('confirmAlert: Esc cancels; no button is the default, so Return alone does nothing', (t) async {
      Future<Object?>? r;
      await open(t, (f) => r = f, (c) => confirmAlert(c, title: 'T', body: 'B', confirm: 'Delete'));
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pumpAndSettle();
      expect(find.text('T'), findsOneWidget, reason: 'still asking: Return must not confirm an irreversible action');
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(await r, false);
      expect(find.text('T'), findsNothing);
    });

    testWidgets('errorAlert: says what happened, keeps the system message, closes with OK', (t) async {
      Future<Object?>? r;
      await open(t, (f) => r = f, (c) => errorAlert(c, title: 'Couldn’t open “X”', detail: Exception('disk full')));
      expect(find.text('Couldn’t open “X”'), findsOneWidget);
      expect(find.textContaining('disk full'), findsOneWidget);
      expect(find.text(tr.ok), findsOneWidget);
      await t.tap(find.text(tr.ok));
      await t.pumpAndSettle();
      await r;
      expect(find.text('Couldn’t open “X”'), findsNothing);
    });

    testWidgets('alerts keep to a short column', (t) async {
      await open(t, (_) {}, (c) => confirmAlert(c, title: 'T', body: 'word ' * 200, confirm: 'Go'));
      // The dialog's own card (the AlertDialog widget spans the whole route).
      final w = t.getSize(find.descendant(of: find.byType(AlertDialog), matching: find.byType(Material)).first).width;
      expect(w, lessThanOrEqualTo(alertWidth + 48 + 1), reason: 'column + dialog padding');
    });
  });

  group('sheetSize', () {
    Future<Size> at(WidgetTester t, Size window) async {
      late Size out;
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = window;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(home: Builder(builder: (c) {
        out = sheetSize(c, width: 900, height: 560);
        return const SizedBox();
      })));
      return out;
    }

    testWidgets('fits the 900 × 600 minimum window', (t) async {
      final s = await at(t, const Size(900, 600));
      expect(s.width, lessThanOrEqualTo(900 - 96));
      expect(s.height, lessThanOrEqualTo(600 - 220));
      expect(s.height, greaterThan(200));
    });

    testWidgets('is capped on a large display', (t) async {
      final s = await at(t, const Size(3840, 2000));
      expect(s, const Size(900, 560));
    });
  });

  group('WindowTitle (macOS)', () {
    final titles = <String>[];
    setUp(() {
      titles.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('gp2p/window'), (call) async {
        if (call.method == 'setTitle') titles.add(call.arguments as String);
        return null;
      });
    });
    tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('gp2p/window'), null));

    Future<void> settle() => Future<void>.delayed(Duration.zero);

    test('the top screen\'s title shows, and popping restores the one below', () async {
      final viewer = WindowTitle.push('帖子 · 2012 — Locke Huang');
      await settle();
      final search = WindowTitle.push('搜索 — Locke Huang');
      await settle();
      WindowTitle.update(viewer, '帖子 · 2013 — Locke Huang'); // not on top: stays hidden
      await settle();
      expect(titles.last, '搜索 — Locke Huang');
      WindowTitle.pop(search);
      await settle();
      expect(titles.last, '帖子 · 2013 — Locke Huang');
      WindowTitle.pop(viewer);
      await settle();
      expect(titles.last, tr.appTitle);
    }, skip: !Platform.isMacOS);

    test('an unchanged title is not sent again', () async {
      final t = WindowTitle.push('A');
      await settle();
      final n = titles.length;
      WindowTitle.update(t, 'A');
      await settle();
      expect(titles.length, n);
      WindowTitle.pop(t);
      await settle();
    }, skip: !Platform.isMacOS);
  });

  group('menu bar', () {
    // The menu items a PlatformMenuBar was given, by label.
    Map<String, PlatformMenuItem> items(WidgetTester t) {
      final bar = t.widget<PlatformMenuBar>(find.byType(PlatformMenuBar));
      final out = <String, PlatformMenuItem>{};
      void walk(List<PlatformMenuItem> l) {
        for (final i in l) {
          if (i is PlatformMenu) {
            walk(i.menus);
          } else if (i is PlatformMenuItemGroup) {
            walk(i.members);
          } else {
            out[i.label] = i;
          }
        }
      }

      walk(bar.menus);
      return out;
    }

    Future<void> pump(WidgetTester t) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('flutter/menu'), (_) async => null);
      addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('flutter/menu'), null));
      await t.pumpWidget(const MaterialApp(home: AppMenuBar(child: SizedBox())));
    }

    testWidgets('has the standard menus, in the app\'s language', (t) async {
      useLanguage('en');
      await pump(t);
      final bar = t.widget<PlatformMenuBar>(find.byType(PlatformMenuBar));
      expect([for (final m in bar.menus) m.label], [tr.appTitle, 'File', 'Edit', 'View', 'Go', 'Window', 'Help']);
    }, skip: !Platform.isMacOS, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('commands are dimmed unless the screen on top has them', (t) async {
      useLanguage('en');
      await pump(t);
      expect(items(t)['Export PDF…']!.onSelected, isNull);
      expect(items(t)['Import zip files…']!.onSelected, isNull);

      final home = Object();
      AppCommands.instance.register(home, {'importZips': () {}});
      await t.pump();
      await t.pump();
      expect(items(t)['Import zip files…']!.onSelected, isNotNull);
      expect(items(t)['Export PDF…']!.onSelected, isNull);

      AppCommands.instance.unregister(home);
      await t.pump();
      await t.pump();
      expect(items(t)['Import zip files…']!.onSelected, isNull);
    }, skip: !Platform.isMacOS, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('toggles are worded for their state', (t) async {
      useLanguage('en');
      await pump(t);
      final o = Object();
      AppCommands.instance.register(o, {'sidebar': () {}}, flags: {'sidebar': true});
      await t.pump();
      await t.pump();
      expect(items(t).containsKey('Hide Sidebar'), isTrue);
      AppCommands.instance.register(o, {'sidebar': () {}}, flags: {'sidebar': false});
      await t.pump();
      await t.pump();
      expect(items(t).containsKey('Show Sidebar'), isTrue);
      AppCommands.instance.unregister(o);
    }, skip: !Platform.isMacOS, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('no two items share a shortcut', (t) async {
      useLanguage('en');
      await pump(t);
      final seen = <String, String>{};
      for (final i in items(t).values) {
        final s = i.shortcut;
        if (s is! SingleActivator) continue;
        final k = '${s.trigger.keyId}/${s.meta}/${s.shift}/${s.alt}/${s.control}';
        expect(seen[k], isNull, reason: '${i.label} and ${seen[k]} share a shortcut');
        seen[k] = i.label;
      }
    }, skip: !Platform.isMacOS, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    test('every command the menu asks for is registered by some screen', () {
      final menu = File('lib/app/app_menu.dart').readAsStringSync();
      final asked = RegExp(r"_item\('(\w+)'").allMatches(menu).map((m) => m.group(1)!).toSet();
      // The keys of the map literal in each `AppCommands.instance.register(this, { … })`.
      final registered = <String>{};
      for (final f in ['lib/app/home_screen.dart', 'lib/viewer/viewer_screen.dart', 'lib/app/search_screen.dart', 'lib/app/stats_screen.dart']) {
        final src = File(f).readAsStringSync();
        var from = 0;
        while (true) {
          final at = src.indexOf('AppCommands.instance.register(this, {', from);
          if (at < 0) break;
          var i = at + 'AppCommands.instance.register(this, {'.length, depth = 1;
          final start = i;
          while (depth > 0) {
            final ch = src[i++];
            if (ch == '{') depth++;
            if (ch == '}') depth--;
          }
          final block = src.substring(start, i - 1);
          // Top-level keys only: strings followed by a colon at nesting depth 0.
          var d = 0;
          for (var k = 0; k < block.length; k++) {
            if ('{(['.contains(block[k])) d++;
            if ('})]'.contains(block[k])) d--;
            if (d == 0 && block[k] == "'") {
              final end = block.indexOf("'", k + 1);
              if (block.substring(end + 1).trimLeft().startsWith(':')) registered.add(block.substring(k + 1, end));
              k = end;
            }
          }
          from = i;
        }
      }
      for (final id in asked) {
        expect(registered, contains(id), reason: 'no screen registers "$id": its menu item would always be dimmed');
      }
    });

    testWidgets('Edit has the usual commands', (t) async {
      useLanguage('en');
      await pump(t);
      for (final label in ['Undo', 'Redo', 'Cut', 'Copy', 'Paste', 'Select All']) {
        expect(items(t).containsKey(label), isTrue, reason: label);
      }
    }, skip: !Platform.isMacOS, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  });
}
