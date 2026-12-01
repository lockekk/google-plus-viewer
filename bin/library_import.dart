// Developer tool: import Takeout sources into a library folder without the UI.
//   dart run bin/library_import.dart <library-root> <zip-or-folder>...
import 'dart:io';

import 'package:google_plus_viewer/core/library.dart';
import 'package:google_plus_viewer/core/scanner.dart';
import 'package:google_plus_viewer/core/sources.dart';
import 'package:google_plus_viewer/l10n/l10n.dart';

Future<void> main(List<String> args) async {
  useLanguage(languageForLocale(Platform.environment['LC_ALL'] ?? Platform.environment['LANG']));
  if (args.length < 2) {
    stderr.writeln('Usage: library_import <library-root> <zip-or-folder>...');
    exit(64);
  }
  final src = await SourceSet.open(args.sublist(1));
  final scan = await Scanner(src).scan();
  final meta = await LibraryStore(args.first).import(src, scan, onProgress: (d, t, m) => stdout.write('\r${(100 * d / t).toStringAsFixed(1)}%   '));
  stdout.writeln('\nImported ${meta.id}: ${meta.itemCount} items, ${meta.bytes} bytes. Sources unchanged: ${(await src.verifyUnchanged()).isEmpty}');
  await src.close();
}
