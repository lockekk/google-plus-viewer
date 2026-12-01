import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:media_kit/media_kit.dart';

import 'app/dev_harness.dart';
import 'app/home_screen.dart';
import 'app/keys.dart';
import 'app/migrate.dart';
import 'app/preferences.dart';
import 'app/settings.dart';
import 'l10n/l10n.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Before anything reads settings or the library.
  await migrateOldAppData();
  await AppSettings.instance.load();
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

  /// Switches the language (a code from [languages]) and saves it; every
  /// screen rebuilds, since their text comes from the global [tr].
  static Future<void> setLanguage(String code) => AppSettings.instance.setLanguage(code);

  @override
  State<App> createState() => _AppState();
}

class _AppState extends State<App> {
  final settings = AppSettings.instance;
  late String _language = languageCode;

  @override
  void initState() {
    super.initState();
    settings.addListener(_changed);
  }

  @override
  void dispose() {
    settings.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    setState(() {});
    if (_language == languageCode) return;
    _language = languageCode;
    // Text comes from the global [tr], which no widget depends on: rebuild all.
    void all(Element e) {
      e.markNeedsBuild();
      e.visitChildren(all);
    }

    WidgetsBinding.instance.rootElement?.visitChildren(all);
  }

  ThemeData _theme(Brightness b) => ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff1a66d6), brightness: b),
        useMaterial3: true,
        fontFamily: 'NotoSans',
        fontFamilyFallback: const ['NotoSansSC', 'NotoSansKR', 'NotoColorEmoji'],
        visualDensity: VisualDensity.compact,
      );

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: tr.appTitle,
      // The app's own text comes from [tr]; these give Flutter's built-in
      // widgets (date picker, text menus, …) and Chinese fonts the language.
      locale: _locales[languageCode],
      supportedLocales: _locales.values,
      localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
      debugShowCheckedModeBanner: false,
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
      themeMode: settings.themeMode,
      navigatorKey: DevHarness.instance.navigator,
      // ⌘, (Ctrl+, elsewhere) opens Preferences on every screen.
      builder: (context, child) => CallbackShortcuts(
        bindings: {cmd(LogicalKeyboardKey.comma): () => showPreferences(DevHarness.instance.navigator.currentContext!)},
        child: RepaintBoundary(key: DevHarness.instance.boundary, child: child),
      ),
      home: const HomeScreen(),
    );
  }
}
