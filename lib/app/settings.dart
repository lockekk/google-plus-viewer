// App-wide preferences, kept between runs: theme, language, how long a post
// may be before it folds, and whether to reopen the last archive. Things that
// belong to one archive (zoom, page, view options) stay in its session.

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/l10n.dart';

class AppSettings extends ChangeNotifier {
  AppSettings._();
  static final instance = AppSettings._();

  /// Light, dark, or following the system (the default).
  ThemeMode themeMode = ThemeMode.system;

  /// Posts longer than this many lines are folded (when folding is on).
  int foldOver = 20;
  static const foldChoices = [10, 20, 40];

  /// Open the archive read last when the app starts, instead of the library.
  bool openLast = false;

  /// The archive opened last (its library id).
  String? lastArchive;

  SharedPreferences? _prefs;

  Future<void> load() async {
    final p = _prefs = await SharedPreferences.getInstance();
    useLanguage(p.getString('language') ?? defaultLanguage);
    themeMode = ThemeMode.values.firstWhere((m) => m.name == p.getString('themeMode'), orElse: () => ThemeMode.system);
    final f = p.getInt('foldOver');
    foldOver = foldChoices.contains(f) ? f! : 20;
    openLast = p.getBool('openLast') ?? false;
    lastArchive = p.getString('lastArchive');
  }

  Future<void> setThemeMode(ThemeMode m) async {
    themeMode = m;
    notifyListeners();
    await _prefs?.setString('themeMode', m.name);
  }

  /// Switches the language; the app rebuilds every screen when told.
  Future<void> setLanguage(String code) async {
    useLanguage(code);
    notifyListeners();
    await _prefs?.setString('language', languageCode);
  }

  Future<void> setFoldOver(int n) async {
    foldOver = n;
    notifyListeners();
    await _prefs?.setInt('foldOver', n);
  }

  Future<void> setOpenLast(bool v) async {
    openLast = v;
    notifyListeners();
    await _prefs?.setBool('openLast', v);
  }

  Future<void> setLastArchive(String? id) async {
    lastArchive = id;
    if (id == null) {
      await _prefs?.remove('lastArchive');
    } else {
      await _prefs?.setString('lastArchive', id);
    }
  }
}
