import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app/dev_harness.dart';
import 'app/home_screen.dart';
import 'app/migrate.dart';
import 'l10n/l10n.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Before anything reads settings or the library.
  await migrateOldAppData();
  useLanguage((await SharedPreferences.getInstance()).getString('language') ?? defaultLanguage);
  MediaKit.ensureInitialized();
  DevHarness.instance.start();
  runApp(const App());
}

const _locales = {
  'zh': Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans', countryCode: 'CN'),
  'zh_TW': Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant', countryCode: 'TW'),
  'en': Locale('en'),
};

class App extends StatefulWidget {
  const App({super.key});

  static _AppState? _state;

  /// Switches the language (a code from [languages]), saves it, and rebuilds
  /// every screen: their text comes from the global [tr], not from a context.
  static Future<void> setLanguage(String code) async {
    useLanguage(code);
    await (await SharedPreferences.getInstance()).setString('language', languageCode);
    _state?._relabel();
  }

  @override
  State<App> createState() => _AppState();
}

class _AppState extends State<App> {
  @override
  void initState() {
    super.initState();
    App._state = this;
  }

  void _relabel() {
    setState(() {});
    void all(Element e) {
      e.markNeedsBuild();
      e.visitChildren(all);
    }

    WidgetsBinding.instance.rootElement?.visitChildren(all);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(seedColor: const Color(0xff1a66d6));
    return MaterialApp(
      title: tr.appTitle,
      // The app's own text comes from [tr]; these give Flutter's built-in
      // widgets (date picker, text menus, …) and Chinese fonts the language.
      locale: _locales[languageCode],
      supportedLocales: _locales.values,
      localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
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
