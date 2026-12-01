import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import 'app/dev_harness.dart';
import 'app/home_screen.dart';
import 'app/migrate.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Before anything reads settings or the library.
  await migrateOldAppData();
  MediaKit.ensureInitialized();
  DevHarness.instance.start();
  runApp(const App());
}

class App extends StatelessWidget {
  const App({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(seedColor: const Color(0xff1a66d6));
    return MaterialApp(
      title: 'Google+ Archive Viewer',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: scheme,
        useMaterial3: true,
        fontFamily: 'NotoSans',
        fontFamilyFallback: const ['NotoSansSC', 'NotoSansKR', 'NotoColorEmoji'],
        visualDensity: VisualDensity.compact,
      ),
      navigatorKey: DevHarness.instance.navigator,
      builder: (context, child) => RepaintBoundary(key: DevHarness.instance.boundary, child: child),
      home: const HomeScreen(),
    );
  }
}
