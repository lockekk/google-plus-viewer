// Developer tool: run a search against an imported library from the shell.
//   dart run tool/search_check.dart <library-root> <content|person> <text> [from yyyy-mm-dd] [to yyyy-mm-dd]
import 'dart:io';

import 'package:google_plus_viewer/core/library.dart';
import 'package:google_plus_viewer/core/search.dart';
import 'package:google_plus_viewer/l10n/l10n.dart';

Future<void> main(List<String> a) async {
  useLanguage(languageForLocale(Platform.environment['LC_ALL'] ?? Platform.environment['LANG']));
  if (a.length < 3) {
    stderr.writeln('Usage: search_check <library-root> <content|person> <text> [from] [to]');
    exit(64);
  }
  final lib = LibraryStore(a[0]);
  final metas = await lib.list();
  final scan = await lib.loadIndex(metas.first.id);
  final sw = Stopwatch()..start();
  final q = SearchQuery(
    text: a[2],
    by: a[1] == 'person' ? SearchBy.person : SearchBy.content,
    from: a.length > 3 ? DateTime.parse(a[3]) : null,
    to: a.length > 4 ? DateTime.parse(a[4]) : null,
  );
  final hits = runSearch(scan.items, q);
  stdout.writeln('${hits.length} hits in ${sw.elapsedMilliseconds} ms');
  for (final h in hits.take(8)) {
    stdout.writeln('${h.item.date?.wall.toIso8601String().substring(0, 10)}  ${h.item.section.label}/${h.item.type}  ${h.roles.join(",")}  ${h.snippet.length > 60 ? h.snippet.substring(0, 60) : h.snippet}');
  }
}
