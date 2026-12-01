// One open archive: options, hidden posts, the current document and its pages.
// Everything the user changes is saved to <library>/<id>/state.json.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:path/path.dart' as p;

import '../core/library.dart';
import '../core/model.dart';
import '../core/options.dart';
import '../core/planner.dart';
import '../core/search.dart';
import '../viewer/blocks.dart';
import '../viewer/paginator.dart';
import '../viewer/style.dart';
import '../l10n/l10n.dart';

/// A place Back and Forward can return to.
sealed class NavEntry {
  const NavEntry();
}

/// A page of a document in the viewer.
class PageEntry extends NavEntry {
  const PageEntry(this.doc, this.page);
  final int doc;
  final int page;
}

/// The search screen as it was: query, results, folding and scroll.
class SearchEntry extends NavEntry {
  const SearchEntry({required this.text, required this.by, this.from, this.to, required this.order, required this.ran, this.unfolded = const {}, this.scroll = 0});
  final String text;
  final SearchBy by;
  final DateTime? from;
  final DateTime? to;
  final SearchOrder order;

  /// Whether results were showing (else only the form is restored).
  final bool ran;
  final Set<String> unfolded;
  final double scroll;
}

class ArchiveSession extends ChangeNotifier {
  ArchiveSession({required this.meta, required this.scan, required this.library})
      : media = LibraryMediaStore(library.filesDirOf(meta.id));

  final ArchiveMeta meta;
  final ArchiveScan scan;
  final LibraryStore library;
  final LibraryMediaStore media;

  ConvertOptions options = ConvertOptions()
    ..excludedTypes = {}
    ..split1 = SplitBy.section
    ..split2 = SplitBy.year
    ..maxFileMB = 0;
  Set<String> hidden = {};

  /// Archive paths of photos and videos the user deleted from the library.
  Set<String> deletedMedia = {};

  /// Past searches, newest first.
  List<SearchQuery> searchHistory = [];

  /// Back and Forward, like a browser: places left by a jump (opening search,
  /// clicking a result or a name, switching documents, the outline, go to
  /// page). Scrolling and paging aren't recorded.
  final List<NavEntry> navBack = [];
  final List<NavEntry> navForward = [];
  bool showHidden = true;

  /// Fold posts longer than [foldOver] lines (the toolbar's global switch).
  bool foldLong = true;

  /// Posts the user folded or unfolded against [foldLong]; cleared when the
  /// switch is flipped, so it folds or unfolds every post.
  final Set<String> foldFlipped = {};

  /// Posts in the current layout long enough to fold.
  Set<String> longPosts = {};
  double zoom = 1.25;
  bool fitWidth = true;

  /// Two pages side by side instead of one.
  bool dualPage = false;

  late Plan plan;
  int docIndex = 0;
  Pagination? pagination;
  bool paginating = false;
  double progress = 0;
  int currentPage = 0;

  /// Set by the viewer when a page should be scrolled to after layout.
  int? pendingPage;

  late VStyle style = VStyle(cjk: scan.cjkRatio > 0.3, fs: options.fontSize);
  int _gen = 0;
  Timer? _saveTimer;

  String get _statePath => p.join(library.dirOf(meta.id), 'state.json');

  PlannedFile? get doc => docIndex < plan.files.length ? plan.files[docIndex] : null;

  Future<void> load() async {
    try {
      final f = File(_statePath);
      if (await f.exists()) {
        final j = (jsonDecode(await f.readAsString()) as Map).cast<String, Object?>();
        if (j['options'] is Map) {
          options = ConvertOptions.fromJson((j['options'] as Map).cast<String, Object?>())..maxFileMB = 0;
        }
        hidden = ((j['hidden'] as List?) ?? const []).cast<String>().toSet();
        deletedMedia = ((j['deletedMedia'] as List?) ?? const []).cast<String>().toSet();
        searchHistory = [
          for (final e in (j['searchHistory'] as List?) ?? const [])
            if (e is Map) ?SearchQuery.fromJson(e.cast<String, Object?>()),
        ];
        showHidden = j['showHidden'] != false;
        foldLong = j['foldLong'] != false;
        zoom = (j['zoom'] as num?)?.toDouble() ?? zoom;
        fitWidth = j['fitWidth'] != false;
        dualPage = j['dualPage'] == true;
        docIndex = (j['doc'] as num?)?.toInt() ?? 0;
        pendingPage = (j['page'] as num?)?.toInt();
      }
    } on Object {
      // A damaged state file just means defaults.
    }
    style = VStyle(cjk: scan.cjkRatio > 0.3, fs: options.fontSize);
    _replan();
    await openDoc(docIndex.clamp(0, plan.files.isEmpty ? 0 : plan.files.length - 1), page: pendingPage);
  }

  void _replan() {
    // The viewer shows hidden posts (as slim bars), so they stay in the plan.
    final o = options.copy()
      ..excludedIds = {}
      ..maxFileMB = 0;
    plan = buildPlan(scan.items, o);
  }

  void save() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 400), _writeNow);
  }

  void _writeNow() {
    _saveTimer?.cancel();
    _saveTimer = null;
    final j = {
      'options': options.toJson(),
      'hidden': hidden.toList(),
      'deletedMedia': deletedMedia.toList(),
      'searchHistory': searchHistory.map((q) => q.toJson()).toList(),
      'showHidden': showHidden,
      'foldLong': foldLong,
      'zoom': zoom,
      'fitWidth': fitWidth,
      'dualPage': dualPage,
      'doc': docIndex,
      'page': currentPage,
    };
    final tmp = File('$_statePath.tmp');
    tmp.writeAsStringSync(jsonEncode(j));
    tmp.renameSync(_statePath);
  }

  Future<void> openDoc(int index, {int? page, String? itemId}) async {
    if (plan.files.isEmpty) {
      pagination = Pagination([VPage()], {}, []);
      notifyListeners();
      return;
    }
    docIndex = index.clamp(0, plan.files.length - 1);
    await _paginate();
    if (itemId != null) {
      pendingPage = pagination?.itemPage[itemId];
    } else {
      pendingPage = page ?? 0;
    }
    save();
    notifyListeners();
  }

  Future<void> _paginate() async {
    final gen = ++_gen;
    paginating = true;
    progress = 0;
    notifyListeners();
    final f = plan.files[docIndex];
    final builder = BlockBuilder(style, options, hidden: hidden, showHidden: showHidden, folded: isFolded);
    try {
      final result = await paginate(
        f.items,
        builder,
        style,
        onePerPage: options.onePostPerPage,
        onProgress: (v) {
          if (gen != _gen) return;
          progress = v;
          notifyListeners();
        },
        isCancelled: () => gen != _gen,
      );
      if (gen != _gen) return;
      pagination = result;
      longPosts = builder.long;
    } on PaginationCancelled {
      return;
    }
    paginating = false;
    notifyListeners();
  }

  /// Re-lays out the current document, staying near the current item.
  Future<void> relayout({bool replan = false}) async {
    final pg = pagination;
    String? anchor;
    if (pg != null) {
      // The first item on the current page.
      for (final e in pg.itemPage.entries) {
        if (e.value == currentPage) {
          anchor = e.key;
          break;
        }
      }
    }
    style = VStyle(cjk: scan.cjkRatio > 0.3, fs: options.fontSize);
    if (replan) {
      final title = doc?.title;
      _replan();
      final i = plan.files.indexWhere((f) => f.title == title);
      docIndex = i < 0 ? 0 : i;
    }
    await openDoc(docIndex, itemId: anchor, page: anchor == null ? currentPage : null);
  }

  bool isHidden(String id) => hidden.contains(id);

  /// Whether post [id] shows folded, if it is long.
  bool isFolded(String id) => foldLong != foldFlipped.contains(id);

  /// Folds or unfolds every long post.
  Future<void> setFoldLong(bool v) async {
    foldLong = v;
    foldFlipped.clear();
    save();
    await relayout();
  }

  /// Folds or unfolds one post. Unfolding keeps the view where it is (the
  /// rest of the post appears under the button); folding a post that began
  /// on an earlier page goes back to its start.
  Future<void> toggleFold(String id) async {
    final folding = !isFolded(id);
    if (!foldFlipped.remove(id)) foldFlipped.add(id);
    await _paginate();
    final at = pagination?.itemPage[id];
    if (folding && at != null && at < currentPage) pendingPage = at;
    notifyListeners();
  }

  /// Where the viewer is now.
  PageEntry get here => PageEntry(docIndex, currentPage);

  /// Records [e] (default: the current page) before a jump, and drops the
  /// forward history, as a browser does when a link is followed.
  void recordJump([NavEntry? e]) {
    e ??= here;
    final last = navBack.lastOrNull;
    final same = e is PageEntry && last is PageEntry && last.doc == e.doc && last.page == e.page;
    if (!same) navBack.add(e);
    if (navBack.length > 200) navBack.removeAt(0);
    navForward.clear();
    notifyListeners();
  }

  /// Steps back: returns the place to show and remembers [current] for
  /// Forward. Null when there is nothing to go back to.
  NavEntry? takeBack(NavEntry current) {
    if (navBack.isEmpty) return null;
    navForward.add(current);
    final e = navBack.removeLast();
    notifyListeners();
    return e;
  }

  /// Steps forward, remembering [current] for Back.
  NavEntry? takeForward(NavEntry current) {
    if (navForward.isEmpty) return null;
    navBack.add(current);
    final e = navForward.removeLast();
    notifyListeners();
    return e;
  }

  /// Shows a recorded page.
  Future<void> showPage(PageEntry e) async {
    if (e.doc != docIndex) {
      await openDoc(e.doc, page: e.page);
    } else {
      pendingPage = e.page;
      notifyListeners();
    }
  }

  /// A short description for Back/Forward tooltips.
  String describe(NavEntry e) => switch (e) {
        PageEntry p => tr.navPage(p.page + 1, p.doc < plan.files.length ? plan.files[p.doc].title : tr.aDocument),
        SearchEntry q => q.text.isEmpty ? tr.navSearch : tr.navSearchFor(q.text),
      };

  bool isDeleted(String archivePath) => deletedMedia.contains(archivePath);

  /// Runs a search and puts it at the top of the history (once).
  List<SearchHit> search(SearchQuery q) {
    searchHistory.removeWhere((h) => h.key == q.key);
    searchHistory.insert(0, q);
    if (searchHistory.length > 100) searchHistory.removeRange(100, searchHistory.length);
    save();
    return runSearch(scan.items, q);
  }

  void forgetSearch(SearchQuery q) {
    searchHistory.remove(q);
    save();
  }

  /// Deletes a photo or video from the library copy (never from the original
  /// zip). Every place that showed it shows a placeholder instead, in the
  /// viewer and in printed or exported PDFs.
  Future<void> deleteMedia(String archivePath) async {
    final f = File(media.pathOf(archivePath));
    if (await f.exists()) await f.delete();
    deletedMedia.add(archivePath);
    PaintingBinding.instance.imageCache.clear();
    _writeNow();
    notifyListeners();
  }

  Future<void> toggleHidden(String id) async {
    if (!hidden.remove(id)) hidden.add(id);
    save();
    await relayout();
  }

  /// Shows or hides the comments (responses) under posts and events, in the
  /// viewer and in printing and export.
  Future<void> setShowComments(bool v) async {
    options.showComments = v;
    save();
    await relayout();
  }

  Future<void> setShowHidden(bool v) async {
    showHidden = v;
    save();
    await relayout();
  }

  void setZoom(double z, {bool fit = false}) {
    zoom = z.clamp(0.4, 4.0);
    fitWidth = fit;
    save();
    notifyListeners();
  }

  void setDualPage(bool v) {
    dualPage = v;
    save();
    notifyListeners();
  }

  void setPage(int i) {
    if (i == currentPage) return;
    currentPage = i;
    save();
    notifyListeners();
  }

  /// Items to print or export: the current document without hidden posts.
  List<Item> printableItems({int? fromPage, int? toPage}) {
    final f = doc;
    final pg = pagination;
    if (f == null) return [];
    return f.items.where((i) {
      if (hidden.contains(i.id)) return false;
      if (fromPage == null || pg == null) return true;
      final at = pg.itemPage[i.id];
      return at != null && at >= fromPage && at <= (toPage ?? fromPage);
    }).toList();
  }

  /// Whether the viewer shows [id] with the current View options.
  bool isShown(String id) => plan.files.any((f) => f.items.any((x) => x.id == id));

  /// Finds the document and page of an item, opening it. Records the
  /// current page for Back unless [record] is false. With [unfold] a folded
  /// long post opens unfolded (a search match may be in the folded part).
  Future<void> jumpToItem(String id, {bool record = true, bool unfold = false}) async {
    if (record) recordJump();
    for (var i = 0; i < plan.files.length; i++) {
      if (plan.files[i].items.any((x) => x.id == id)) {
        final wasFolded = unfold && isFolded(id);
        if (wasFolded) foldFlipped.add(id);
        if (i == docIndex && pagination != null && !(wasFolded && longPosts.contains(id))) {
          pendingPage = pagination!.itemPage[id];
          notifyListeners();
        } else {
          await openDoc(i, itemId: id);
        }
        return;
      }
    }
  }

  @override
  void dispose() {
    if (_saveTimer != null) _writeNow();
    super.dispose();
  }
}
