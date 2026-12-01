// Packs blocks into fixed-size pages, like a PDF.
//
// Text breaks at line boundaries (the rest continues on the next page); a box
// that doesn't fit moves to the next page; a block marked keepWithNext (post
// headers, openers) moves with the start of what follows.

import 'dart:async';

import '../core/model.dart';
import 'blocks.dart';
import 'style.dart';
import '../l10n/l10n.dart';

class Piece {
  Piece(this.block, this.y, this.offset, this.h);
  final VBlock block;

  /// Top within the page's content area.
  final double y;

  /// For text: where in the paragraph this piece starts.
  final double offset;
  final double h;
}

class VPage {
  final pieces = <Piece>[];

  /// The month or section shown in the page header.
  String label = '';
}

class OutlineEntry {
  OutlineEntry(this.label, this.level, this.page);
  final String label;
  final int level;
  final int page;
}

class Pagination {
  Pagination(this.pages, this.itemPage, this.outline);
  final List<VPage> pages;
  final Map<String, int> itemPage;
  final List<OutlineEntry> outline;
}

class PaginationCancelled implements Exception {}

Future<Pagination> paginate(
  List<Item> items,
  BlockBuilder b,
  VStyle st, {
  bool onePerPage = false,
  void Function(double)? onProgress,
  bool Function()? isCancelled,
}) async {
  final pages = <VPage>[VPage()];
  final itemPage = <String, int>{};
  final outline = <OutlineEntry>[];
  final avail = st.availH;
  var y = 0.0;
  var label = '';

  void newPage() {
    if (pages.last.pieces.isEmpty) return;
    pages.add(VPage()..label = label);
    y = 0;
  }

  double minHeight(VBlock? n) {
    if (n == null) return 0;
    if (n is VText) return n.lineBottoms.isEmpty ? 0 : n.lineBottoms.first;
    if (n is VGap) return 0;
    return n.height.clamp(0, avail);
  }

  void place(List<VBlock> blocks) {
    for (var i = 0; i < blocks.length; i++) {
      final blk = blocks[i];
      if (blk.itemId != null) itemPage.putIfAbsent(blk.itemId!, () => pages.length - 1);
      if (blk is VGap) {
        if (y == 0) continue;
        if (y + blk.h > avail) {
          newPage();
          continue;
        }
        pages.last.pieces.add(Piece(blk, y, 0, blk.h));
        y += blk.h;
        continue;
      }
      if (blk.keepWithNext && y > 0) {
        // The next non-gap block.
        VBlock? next;
        var gaps = 0.0;
        for (var k = i + 1; k < blocks.length; k++) {
          if (blocks[k] is VGap) {
            gaps += blocks[k].height;
            continue;
          }
          next = blocks[k];
          break;
        }
        if (y + blk.height + gaps + minHeight(next) > avail) newPage();
      }
      if (blk.itemId != null) itemPage[blk.itemId!] = pages.length - 1;
      if (blk is VText) {
        var offset = 0.0;
        while (offset < blk.height - 0.01) {
          var fit = blk.fitLines(offset, avail - y);
          if (fit <= 0) {
            if (y == 0) {
              fit = (blk.height - offset).clamp(0, avail).toDouble(); // a line taller than a page
            } else {
              newPage();
              continue;
            }
          }
          pages.last.pieces.add(Piece(blk, y, offset, fit));
          y += fit;
          offset += fit;
          if (offset < blk.height - 0.01) newPage();
        }
        continue;
      }
      final h = blk.height.clamp(0, avail).toDouble();
      if (y > 0 && y + h > avail) newPage();
      pages.last.pieces.add(Piece(blk, y, 0, h));
      y += h;
    }
  }

  final counts = <String, int>{};
  for (final it in items) {
    final c = BlockBuilder.chunkLabel(it);
    counts[c] = (counts[c] ?? 0) + 1;
  }
  String? chunk;
  int? year;
  for (var n = 0; n < items.length; n++) {
    if (isCancelled?.call() ?? false) throw PaginationCancelled();
    final it = items[n];
    final blocks = b.item(it);
    if (blocks.isEmpty) continue;
    final c = BlockBuilder.chunkLabel(it);
    if (c != chunk) {
      chunk = c;
      label = c;
      // Each month or section starts on a new page.
      newPage();
      pages.last.label = c;
      final d = it.date;
      final isMonth = c != it.section.label && d != null;
      if (isMonth && d.year != year) {
        year = d.year;
        outline.add(OutlineEntry('${d.year}', 0, pages.length - 1));
      }
      outline.add(OutlineEntry(c, isMonth ? 1 : 0, pages.length - 1));
      final n = counts[c] ?? 0;
      place(b.opener(c, switch (it.section) { Section.posts => tr.countPosts(n), Section.events => tr.countEvents(n), Section.activity => tr.countEntries(n), _ => tr.countItems(n) }));
    } else if (onePerPage) {
      newPage();
    } else {
      place([b.separator()]);
    }
    place(blocks);
    if (n % 40 == 0) {
      onProgress?.call(n / items.length);
      await Future<void>.delayed(Duration.zero);
    }
  }
  if (pages.length > 1 && pages.last.pieces.isEmpty) pages.removeLast();
  return Pagination(pages, itemPage, outline);
}
