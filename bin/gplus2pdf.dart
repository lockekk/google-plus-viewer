// Command-line export: scan Takeout zips or folders and write PDFs.
//
//   dart run bin/gplus2pdf.dart [options] <zip-or-folder>...
//
// Without --yes it only prints the plan (a preview) and writes nothing.

import 'dart:io';
import 'dart:typed_data';

import 'package:google_plus_viewer/core/exporter.dart';
import 'package:google_plus_viewer/core/options.dart';
import 'package:google_plus_viewer/core/planner.dart';
import 'package:google_plus_viewer/core/render/text.dart';
import 'package:google_plus_viewer/core/scanner.dart';
import 'package:google_plus_viewer/core/sources.dart';
import 'package:google_plus_viewer/core/model.dart';
import 'package:google_plus_viewer/l10n/l10n.dart';
import 'package:path/path.dart' as p;

void usage() {
  stderr.writeln('''
Usage: gplus2pdf [options] <takeout.zip | folder> ...

  --out <dir>          Output folder (default: "<first source> PDF")
  --split <a>[,<b>]    none, section, year, month, type, audience (default: section,year)
  --quality <q>        original, high, compact (default: original)
  --paper <p>          a4, letter, a5
  --max-mb <n>         Start a new part past n MB (0 = no limit, default 500)
  --only <sections>    Comma list: posts,events,activity,communities,collections,photos,bookmarks,circles
  --from <yyyy-mm-dd>  --to <yyyy-mm-dd>
  --limit <n>          Only the first n items of each file (for trying layouts)
  --no-comments        --no-people   --no-cover   --no-toc
  --copy-media         Copy videos, audio and GIFs to <out>/media
  --fetch              Try to download images that are only online
  --yes                Write the files (otherwise only show the plan)
''');
}

Future<void> main(List<String> args) async {
  useLanguage(languageForLocale(Platform.environment['LC_ALL'] ?? Platform.environment['LANG']));
  final o = ConvertOptions();
  final inputs = <String>[];
  String? out;
  var yes = false, copyMedia = false;
  int? limit;
  for (var i = 0; i < args.length; i++) {
    final a = args[i];
    String next() => i + 1 < args.length ? args[++i] : (throw ArgumentError('$a needs a value'));
    switch (a) {
      case '--out':
        out = next();
      case '--split':
        final s = next().split(',');
        o.split1 = SplitBy.values.byName(s[0]);
        o.split2 = s.length > 1 ? SplitBy.values.byName(s[1]) : SplitBy.none;
      case '--quality':
        o.quality = ImageQuality.values.byName(next());
      case '--paper':
        o.paper = PaperSize.values.byName(next());
      case '--max-mb':
        o.maxFileMB = int.parse(next());
      case '--only':
        o.sections = next().split(',').map((s) => SectionName.parse(s)).toSet();
      case '--from':
        o.from = DateTime.parse(next());
      case '--to':
        o.to = DateTime.parse(next());
      case '--limit':
        limit = int.parse(next());
      case '--no-comments':
        o.showComments = false;
      case '--no-people':
        o.showPeople = false;
      case '--no-cover':
        o.coverPage = false;
      case '--no-toc':
        o.tableOfContents = false;
      case '--copy-media':
        copyMedia = true;
      case '--fetch':
        o.fetchRemote = true;
      case '--yes':
        yes = true;
      case '-h' || '--help':
        usage();
        return;
      default:
        if (a.startsWith('--')) {
          stderr.writeln('Unknown option $a');
          usage();
          exit(64);
        }
        inputs.add(a);
    }
  }
  if (inputs.isEmpty) {
    usage();
    exit(64);
  }

  final sources = await SourceSet.open(inputs);
  final scan = await Scanner(sources, onProgress: (d, t, m) => stdout.write('\rScanning $d/$t   ')).scan();
  stdout.writeln('\rFound ${scan.items.length} items in ${scan.fileCount} files (${scan.mediaFound} media found, ${scan.mediaMissing} missing).');
  for (final i in scan.issues) {
    stdout.writeln('  ! ${i.path}: ${i.message}');
  }
  final plan = buildPlan(scan.items, o);
  if (limit != null) {
    for (final f in plan.files) {
      if (f.items.length > limit) f.items.removeRange(limit, f.items.length);
    }
  }
  stdout.writeln('\nPlan: ${plan.files.length} PDF files, about ${(plan.estimatedBytes / (1 << 20)).round()} MB');
  for (final f in plan.files) {
    stdout.writeln('  ${f.fileName.padRight(48)} ${f.subtitle}  ~${(f.estimatedBytes / (1 << 20)).toStringAsFixed(1)} MB');
  }
  if (!yes) {
    stdout.writeln('\nNothing written. Add --yes to write these files.');
    await sources.close();
    return;
  }

  final fontDir = p.join(p.dirname(p.dirname(Platform.script.toFilePath())), 'assets', 'fonts');
  final fontBytes = <String, Uint8List>{};
  for (final f in Directory(fontDir).listSync().whereType<File>().where((f) => f.path.endsWith('.ttf'))) {
    fontBytes[p.basename(f.path)] = f.readAsBytesSync();
  }
  final fonts = FontKit.load(fontBytes, cjkFirst: scan.cjkRatio > 0.3);
  final outDir = out ?? '${p.withoutExtension(inputs.first)} PDF';
  final exporter = Exporter(options: o, fonts: fonts, store: SourceMediaStore(sources, allowFetch: o.fetchRemote), owner: scan.ownerName);
  final sw = Stopwatch()..start();
  final results = await exporter.run(plan, outDir, onProgress: (i, n, frac, msg) => stdout.write('\r[${i + 1}/$n] ${(frac * 100).round()}% $msg'.padRight(70)));
  stdout.writeln();
  for (final r in results) {
    stdout.writeln('  ${p.basename(r.path)}: ${r.pages} pages, ${(r.bytes / (1 << 20)).toStringAsFixed(1)} MB${r.warnings.isEmpty ? '' : ', ${r.warnings.length} warnings'}');
  }
  if (copyMedia) stdout.writeln('Copied ${await Exporter.copyMedia(plan, sources, outDir)} media files.');
  final changed = await sources.verifyUnchanged();
  stdout.writeln(changed.isEmpty ? 'Sources unchanged.' : 'WARNING: sources changed during the run: $changed');
  stdout.writeln('Done in ${sw.elapsed.inSeconds}s. Dropped ${fonts.dropped} characters no font covers.');
  await sources.close();
}

extension SectionName on Never {
  static Section parse(String s) => switch (s) {
        'posts' => Section.posts,
        'events' => Section.events,
        'activity' => Section.activity,
        'communities' => Section.communities,
        'collections' => Section.collections,
        'photos' => Section.photos,
        'bookmarks' => Section.bookmarks,
        'circles' => Section.circles,
        _ => throw ArgumentError('Unknown section $s'),
      };
}
