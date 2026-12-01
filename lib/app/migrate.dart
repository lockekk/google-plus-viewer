// The app was called googleplug2pdf until December 2026; its id was
// com.lockekk.googleplug2pdf. macOS and Linux keep an app's data (the
// library and, on Linux, its settings) in a folder named after the id, so
// on the first start under the new id that folder is moved across.

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const oldAppId = 'com.lockekk.googleplug2pdf';
const appId = 'com.lockekk.googleplusviewer';

/// Moves everything from the old id's data folder that the new one doesn't
/// have yet. Safe to call on every start; does nothing once moved.
Future<void> migrateOldAppData() async {
  try {
    final now = (await getApplicationSupportDirectory()).path;
    await moveAppData(now.replaceAll(appId, oldAppId), now);
    if (Platform.isMacOS) await _macPrefs();
  } on Object {
    // A failed move just means starting with an empty library; the old
    // folder is left as it was.
  }
}

/// Moves the entries of [from] into [to] (renames: same disk, instant),
/// skipping names [to] already has, and removes [from] once it is empty.
Future<void> moveAppData(String from, String to) async {
  if (from == to) return;
  final old = Directory(from);
  if (!await old.exists()) return;
  await Directory(to).create(recursive: true);
  await for (final e in old.list()) {
    final target = p.join(to, p.basename(e.path));
    if (await FileSystemEntity.type(target, followLinks: false) != FileSystemEntityType.notFound) continue;
    await e.rename(target);
  }
  if (await old.list().isEmpty) await old.delete();
}

/// macOS keeps settings per id (in ~/Library/Preferences), so a library moved
/// to another folder or drive would be forgotten; copy that one setting.
Future<void> _macPrefs() async {
  final prefs = await SharedPreferences.getInstance();
  if (prefs.getString('libraryRoot') != null) return;
  final r = await Process.run('defaults', ['read', oldAppId, 'flutter.libraryRoot']);
  final v = r.exitCode == 0 ? r.stdout.toString().trim() : '';
  if (v.isNotEmpty) await prefs.setString('libraryRoot', v);
}
