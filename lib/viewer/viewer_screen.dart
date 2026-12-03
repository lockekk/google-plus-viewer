import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/dev_harness.dart';
import '../app/commands.dart';
import '../app/dialogs.dart';
import '../app/export_dialog.dart';
import '../app/keys.dart';
import '../app/pdf_jobs.dart';
import '../app/search_screen.dart';
import '../app/session.dart';
import '../app/window_title.dart';
import '../app/stats_screen.dart';
import '../core/model.dart';
import '../core/options.dart';
import '../core/planner.dart';
import 'lightbox.dart';
import 'blocks.dart' show foldOver;
import 'page_sheet.dart';
import 'paginator.dart' show Pagination;
import 'style.dart';
import '../l10n/l10n.dart';
import '../app/preferences.dart';
import '../app/settings.dart';

class ViewerScreen extends StatefulWidget {
  const ViewerScreen({super.key, required this.session});
  final ArchiveSession session;
  @override
  State<ViewerScreen> createState() => _ViewerScreenState();
}

class _ViewerScreenState extends State<ViewerScreen> {
  final _scroll = ScrollController();
  final _hScroll = ScrollController();
  final _search = TextEditingController();
  final _pageFocus = FocusNode();
  bool _sidebar = true;
  int _tab = 0;
  double _viewportW = 800;
  List<Item> _results = [];

  ArchiveSession get s => widget.session;

  late final Object _titleToken;

  /// "帖子 · 2012 — Locke Huang": the document and whose archive it is.
  String _windowTitle() => [if (s.doc != null) s.doc!.title, s.meta.owner ?? tr.appTitle].join(' — ');

  static const _gap = 18.0;

  /// Pages per row: 2 in dual page view.
  int get _perRow => s.dualPage ? 2 : 1;
  double get _fitScale => ((_viewportW - 64 - (_perRow - 1) * _gap) / (VStyle.pageW * _perRow)).clamp(0.2, 3.0);

  // Two pages never get wider than the window; one page can be zoomed past it.
  double get _scale => s.fitWidth ? _fitScale : (s.dualPage ? s.zoom.clamp(0.2, _fitScale) : s.zoom);

  /// Height of one row of pages.
  double get _extent => VStyle.pageH * _scale + _gap;

  @override
  void initState() {
    super.initState();
    _titleToken = WindowTitle.push(_windowTitle());
    s.addListener(_changed);
    // Reopened in two-page view: the pages get the width, as when switching.
    if (s.dualPage) {
      _sidebarBeforeDual = true;
      _sidebar = false;
    }
    _scroll.addListener(_onScroll);
    AppSettings.instance.addListener(_settingsChanged);
    final h = DevHarness.instance.handlers;
    h['page'] = (a) => _goTo((int.tryParse(a) ?? 1) - 1);
    h['doc'] = (a) => s.openDoc((int.tryParse(a) ?? 1) - 1);
    h['stats'] = (_) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => StatsScreen(session: s)));
    h['search'] = (a) => _openSearch(a.isEmpty ? null : a);
    h['dual'] = (a) => _setDual(a != 'off');
    h['nav'] = (a) => a == 'forward' ? _forward() : _back();
    h['zoom'] = (a) => s.setZoom(double.tryParse(a) ?? 1, fit: a == 'fit');
    h['find'] = (a) async {
      final it = s.scan.items.firstWhere((i) => i.searchText.contains(a));
      await s.jumpToItem(it.id);
    };
    h['export'] = (dir) async {
      final items = s.printableItems(fromPage: s.currentPage, toPage: s.currentPage + 30);
      final o = s.options.copy()
        ..split1 = SplitBy.none
        ..split2 = SplitBy.none
        ..maxFileMB = 0;
      final plan = buildPlan(items, o);
      await runExport(ExportJob(plan: plan, options: o, outDir: dir, session: s, copyMedia: true), (i, n, f, m) {});
    };
    h['fold'] = (a) async {
      if (a == 'on' || a == 'off') return s.setFoldLong(a == 'on');
      // "fold first": go to the first long post.
      if (a == 'first') {
        final pg = s.pagination;
        final at = pg?.itemPage.entries.where((e) => s.longPosts.contains(e.key)).map((e) => e.value).fold<int?>(null, (m, v) => m == null || v < m ? v : m);
        if (at != null) _goTo(at);
        return;
      }
      // "fold post": fold or unfold the first long post on the current page.
      final pg = s.pagination;
      if (pg == null) return;
      final id = pg.itemPage.entries.where((e) => e.value == s.currentPage && s.longPosts.contains(e.key)).firstOrNull?.key;
      if (id != null) await s.toggleFold(id);
    };
    h['hide'] = (_) async {
      final pg = s.pagination;
      if (pg == null) return;
      final id = pg.itemPage.entries.firstWhere((e) => e.value == s.currentPage).key;
      await s.toggleHidden(id);
    };
  }

  @override
  void dispose() {
    WindowTitle.pop(_titleToken);
    AppCommands.instance.unregister(this);
    s.removeListener(_changed);
    AppSettings.instance.removeListener(_settingsChanged);
    _scroll.dispose();
    _hScroll.dispose();
    _search.dispose();
    _pageFocus.dispose();
    super.dispose();
  }

  /// The fold length is a preference: lay the pages out again when it changes.
  late int _foldOver = foldOver;
  void _settingsChanged() {
    if (_foldOver == foldOver) return;
    _foldOver = foldOver;
    s.relayout();
  }

  void _changed() {
    if (!mounted) return;
    WindowTitle.update(_titleToken, _windowTitle());
    setState(() {});
    final target = s.pendingPage;
    if (target != null && !s.paginating && s.pagination != null) {
      s.pendingPage = null;
      WidgetsBinding.instance.addPostFrameCallback((_) => _goTo(target));
    }
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final row = ((_scroll.offset + _extent * 0.35) / _extent).floor();
    final n = s.pagination?.pages.length ?? 1;
    s.setPage((row * _perRow).clamp(0, n - 1));
  }

  void _goTo(int page, {int retries = 3}) {
    if (!_scroll.hasClients) return;
    final n = s.pagination?.pages.length ?? 1;
    final p = page.clamp(0, n - 1);
    final target = (p ~/ _perRow) * _extent;
    _scroll.jumpTo(target.clamp(0, _scroll.position.maxScrollExtent));
    s.setPage(p);
    // Right after a document switch the list may still have the old length;
    // try again once it has been laid out.
    if ((_scroll.offset - target).abs() > 1 && retries > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _goTo(p, retries: retries - 1));
    }
  }

  void _openMedia(Media m, List<Media> siblings) {
    final local = siblings.where((x) => x.isLocal && !s.isDeleted(x.path!)).toList();
    final i = local.indexOf(m);
    Navigator.of(context).push(PageRouteBuilder(
      opaque: false,
      barrierColor: Colors.black87,
      pageBuilder: (_, _, _) => Lightbox(media: local, initial: i < 0 ? 0 : i, pathOf: s.media.pathOf, onDelete: (x) => s.deleteMedia(x.path!)),
    ));
  }

  void _openSearch([String? text, bool person = false]) {
    s.recordJump();
    _pushSearch(SearchScreen(session: s, initial: text, person: person));
  }

  void _runSearch(String q) {
    final t = q.trim().toLowerCase();
    setState(() {
      _results = t.isEmpty ? [] : s.scan.items.where((i) => i.searchText.toLowerCase().contains(t)).take(500).toList();
    });
  }

  Future<void> _print() async {
    final pg = s.pagination;
    if (pg == null) return;
    final choice = await showDialog<(int?, int?)>(context: context, builder: (_) => _PrintDialog(current: s.currentPage, total: pg.pages.length, title: s.doc?.title ?? ''));
    if (choice == null || !mounted) return;
    final items = s.printableItems(fromPage: choice.$1, toPage: choice.$2);
    if (items.isEmpty) return;
    await printItems(context, s, items, title: s.doc?.title ?? 'Google+');
  }

  /// Tells the menu bar what this screen can do now (File, View and Go menus).
  void _publishCommands() {
    AppCommands.instance.register(this, {
      'export': _export,
      'print': _print,
      'options': _options,
      'sidebar': () => setState(() => _sidebar = !_sidebar),
      'onePage': () => _setDual(false),
      'twoPages': () => _setDual(true),
      'zoomIn': () => s.setZoom(_scale * 1.15),
      'zoomOut': () => s.setZoom(_scale / 1.15),
      'fit': () => s.setZoom(_scale, fit: true),
      'comments': () => s.setShowComments(!s.options.showComments),
      'hidden': () => s.setShowHidden(!s.showHidden),
      'fold': () => s.setFoldLong(!s.foldLong),
      if (s.navBack.isNotEmpty) 'back': _back,
      if (s.navForward.isNotEmpty) 'forward': _forward,
      'prevPage': () => _step(-1),
      'nextPage': () => _step(1),
      'goTo': () => _pageFocus.requestFocus(),
      'search': () => _openSearch(),
      'stats': _stats,
      'library': () => Navigator.of(context).pop(),
      'shortcuts': _help,
    }, flags: {'sidebar': _sidebar, 'comments': s.options.showComments, 'hidden': s.showHidden, 'fold': s.foldLong});
  }

  @override
  Widget build(BuildContext context) {
    final pg = s.pagination;
    final total = pg?.pages.length ?? 0;
    _publishCommands();
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.pageDown): () => _step(1),
        const SingleActivator(LogicalKeyboardKey.pageUp): () => _step(-1),
        const SingleActivator(LogicalKeyboardKey.space): () => _step(1),
        const SingleActivator(LogicalKeyboardKey.space, shift: true): () => _step(-1),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () => _step(1),
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _step(-1),
        const SingleActivator(LogicalKeyboardKey.home): () => _goTo(0),
        const SingleActivator(LogicalKeyboardKey.end): () => _goTo(1 << 30),
        cmd(LogicalKeyboardKey.arrowUp): () => _goTo(0),
        cmd(LogicalKeyboardKey.arrowDown): () => _goTo(1 << 30),
        ...zoomKeys(() => s.setZoom(_scale * 1.15), () => s.setZoom(_scale / 1.15)),
        cmd(LogicalKeyboardKey.digit0): () => s.setZoom(_scale, fit: true),
        cmd(LogicalKeyboardKey.digit1): () => _setDual(false),
        cmd(LogicalKeyboardKey.digit2): () => _setDual(true),
        cmd(LogicalKeyboardKey.keyG): () => _pageFocus.requestFocus(),
        cmd(LogicalKeyboardKey.keyF): () => _openSearch(),
        cmd(LogicalKeyboardKey.keyP): _print,
        cmd(LogicalKeyboardKey.keyE): _export,
        cmd(LogicalKeyboardKey.keyI): _stats,
        cmd(LogicalKeyboardKey.comma, shift: true): _options,
        cmd(LogicalKeyboardKey.keyS, alt: true): () => setState(() => _sidebar = !_sidebar),
        cmd(LogicalKeyboardKey.keyC, shift: true): () => s.setShowComments(!s.options.showComments),
        cmd(LogicalKeyboardKey.keyH, shift: true): () => s.setShowHidden(!s.showHidden),
        cmd(LogicalKeyboardKey.keyL, shift: true): () => s.setFoldLong(!s.foldLong),
        ...backKeys(_back),
        ...forwardKeys(_forward),
        cmd(LogicalKeyboardKey.slash): _help,
      },
        child: MouseNavButtons(
          back: _back,
          forward: _forward,
          child: Focus(
          autofocus: true,
          child: Scaffold(
            // The desk the white pages lie on.
            backgroundColor: Theme.of(context).brightness == Brightness.dark ? const Color(0xff1b1d20) : const Color(0xffe9ecef),
            body: Column(children: [
              _toolbar(total),
              const Divider(height: 1),
              Expanded(
                child: Row(children: [
                  if (_sidebar) SizedBox(width: 300, child: _sidebarPanel()),
                  if (_sidebar) const VerticalDivider(width: 1),
                  Expanded(child: _pages()),
                ]),
              ),
            ]),
          ),
        ),
        ),
    );
  }

  static List<KeyHelp> get _keys => <KeyHelp>[
    ('→  ←   Page Down  Page Up', tr.vkNextPrev),
    ('Space  ⇧Space', tr.vkNextPrevSpace),
    ('Home  End   ${cmdLabel('↑')}  ${cmdLabel('↓')}', tr.vkFirstLast),
    (cmdLabel('G'), tr.vkGoTo),
    ('${cmdLabel('+')}  ${cmdLabel('−')}', tr.vkZoom),
    (cmdLabel('0'), tr.vkFit),
    ('${cmdLabel('1')}  ${cmdLabel('2')}', tr.vkOneTwo),
    (cmdLabel('F'), tr.searchByContentOrPerson),
    (cmdLabel('I'), tr.statistics),
    (cmdLabel('P'), tr.print),
    (cmdLabel('E'), tr.exportPdf),
    (cmdLabel(',', shift: true), tr.viewOptions),
    (cmdLabel(','), tr.prefsTitle),
    (cmdLabel('S', alt: true), tr.vkSidebar),
    (cmdLabel('C', shift: true), tr.vkComments),
    (cmdLabel('H', shift: true), tr.vkHidden),
    (cmdLabel('L', shift: true), tr.vkFold(foldOver)),
    (cmdLabel('C'), tr.vkCopy),
    ('$backLabel  $forwardLabel  ${tr.mouse} ◀ ▶', tr.vkBackForward),
    (cmdLabel('/'), tr.keysThisList),
  ];

  void _help() => showShortcutHelp(context, tr.viewer, _keys);
  void _step(int d) => _goTo(s.currentPage + d * _perRow);
  void _stats() => Navigator.of(context).push(MaterialPageRoute(builder: (_) => StatsScreen(session: s)));
  void _export() => showDialog<void>(context: context, builder: (_) => ExportDialog(session: s));
  /// Whether the sidebar was open before two-page view hid it.
  bool? _sidebarBeforeDual;

  void _setDual(bool v) {
    if (v == s.dualPage) return;
    final p = s.currentPage;
    // Two pages need the width: the sidebar steps aside, and comes back after.
    setState(() {
      if (v) {
        _sidebarBeforeDual = _sidebar;
        _sidebar = false;
      } else if (_sidebarBeforeDual != null) {
        _sidebar = _sidebarBeforeDual!;
        _sidebarBeforeDual = null;
      }
    });
    s.setDualPage(v);
    WidgetsBinding.instance.addPostFrameCallback((_) => _goTo(p));
  }

  /// The toolbar gives things up in this order as the window narrows (it can be
  /// 900 wide): at [tier] 1 Print and Statistics go to the More menu; at 2 the
  /// page arrows and the one/two page switch do too. Every one of them is also
  /// in the menu bar.
  Widget _toolbar(int total) => LayoutBuilder(builder: (context, c) => _toolbarRow(total, tier: c.maxWidth >= 1240 ? 0 : (c.maxWidth >= 1000 ? 1 : 2), labels: c.maxWidth >= 1600));

  Widget _toolbarRow(int total, {required int tier, required bool labels}) {
    final theme = Theme.of(context);
    final back = s.navBack.lastOrNull, fwd = s.navForward.lastOrNull;
    const gap = SizedBox(width: 2);
    Widget sep() => const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: SizedBox(height: 22, child: VerticalDivider(width: 1)));
    // The macOS window title already says which document this is.
    final showTitle = !Platform.isMacOS;
    return Material(
      color: theme.colorScheme.surface,
      child: SizedBox(
        height: 52,
        child: Row(children: [
          const SizedBox(width: 8),
          IconButton(tooltip: tr.library, onPressed: () => Navigator.of(context).pop(), icon: const Icon(Icons.home_outlined)),
          gap,
          IconButton(
            tooltip: withKey(back == null ? tr.backNothing : tr.backTo(s.describe(back)), backLabel),
            // Back stops at the viewer: leaving the archive is the Library button's job.
            onPressed: back == null ? null : _back,
            icon: const Icon(Icons.arrow_back),
          ),
          IconButton(
            tooltip: withKey(fwd == null ? tr.forward : tr.forwardTo(s.describe(fwd)), forwardLabel),
            onPressed: fwd == null ? null : _forward,
            icon: const Icon(Icons.arrow_forward),
          ),
          sep(),
          ToggleIconButton(on: _sidebar, icon: Icons.view_sidebar_outlined, tooltip: withKey(tr.sidebar, cmdLabel('S', alt: true)), onPressed: () => setState(() => _sidebar = !_sidebar)),
          const SizedBox(width: 10),
          Expanded(
            child: showTitle
                ? Tooltip(
                    message: [s.meta.owner ?? 'Google+', if (s.doc != null) s.doc!.title].join('  ·  '),
                    child: Text(s.doc?.title ?? (s.meta.owner ?? 'Google+'), style: theme.textTheme.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                  )
                : const SizedBox.shrink(),
          ),
          if (s.paginating) ...[
            SizedBox(width: tier == 2 ? 48 : 90, child: LinearProgressIndicator(value: s.progress == 0 ? null : s.progress)),
            const SizedBox(width: 10),
          ],
          // Where you are in the document.
          if (tier < 2) IconButton(tooltip: withKey(tr.prevPage, '←'), onPressed: () => _step(-1), icon: const Icon(Icons.keyboard_arrow_up)),
          Tooltip(
            message: withKey(tr.goToPage, cmdLabel('G')),
            child: _PageField(current: s.currentPage, total: total, pair: s.dualPage, focus: _pageFocus, onSubmit: (p) {
              s.recordJump();
              _goTo(p);
            }),
          ),
          if (tier < 2) IconButton(tooltip: withKey(tr.nextPage, '→'), onPressed: () => _step(1), icon: const Icon(Icons.keyboard_arrow_down)),
          sep(),
          // How the pages are laid out: the view you have is highlighted.
          if (tier < 2) ...[
            SegmentedButton<bool>(
              showSelectedIcon: false,
              style: const ButtonStyle(visualDensity: VisualDensity.compact, padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 8))),
              segments: [
                ButtonSegment(value: false, tooltip: withKey(tr.onePage, cmdLabel('1')), icon: const Icon(Icons.crop_portrait, size: 18)),
                ButtonSegment(value: true, tooltip: withKey(tr.twoPages, cmdLabel('2')), icon: const Icon(Icons.auto_stories_outlined, size: 18)),
              ],
              selected: {s.dualPage},
              onSelectionChanged: (v) => _setDual(v.first),
            ),
            sep(),
          ],
          IconButton(tooltip: withKey(tr.zoomOut, cmdLabel('−')), onPressed: () => s.setZoom(_scale / 1.15), icon: const Icon(Icons.remove)),
          SizedBox(
            width: 60,
            child: Tooltip(
              message: s.fitWidth ? tr.fitting : withKey(tr.clickToFit, cmdLabel('0')),
              child: TextButton(
                style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 4)),
                onPressed: () => s.setZoom(_scale, fit: !s.fitWidth),
                child: Text(s.fitWidth ? tr.fit : '${(_scale * 100).round()}%', maxLines: 1, softWrap: false, overflow: TextOverflow.visible),
              ),
            ),
          ),
          IconButton(tooltip: withKey(tr.zoomIn, cmdLabel('+')), onPressed: () => s.setZoom(_scale * 1.15), icon: const Icon(Icons.add)),
          sep(),
          if (labels) ...[
            Tooltip(message: withKey(tr.searchByContentOrPerson, cmdLabel('F')), child: TextButton.icon(onPressed: () => _openSearch(), icon: const Icon(Icons.manage_search), label: Text(tr.search))),
            if (tier == 0) Tooltip(message: withKey(tr.statistics, cmdLabel('I')), child: TextButton.icon(onPressed: _stats, icon: const Icon(Icons.insights_outlined), label: Text(tr.statistics))),
          ] else ...[
            IconButton(tooltip: withKey(tr.searchByContentOrPerson, cmdLabel('F')), onPressed: () => _openSearch(), icon: const Icon(Icons.manage_search)),
            if (tier == 0) IconButton(tooltip: withKey(tr.statistics, cmdLabel('I')), onPressed: _stats, icon: const Icon(Icons.insights_outlined)),
          ],
          // What the pages show: one menu, with a check beside what is on.
          _viewMenu(),
          if (tier == 0) IconButton(tooltip: withKey(tr.print, cmdLabel('P')), onPressed: _print, icon: const Icon(Icons.print_outlined)),
          if (tier > 0) _moreMenu(tier),
          sep(),
          Tooltip(
            message: withKey(tr.exportPdf, cmdLabel('E')),
            child: tier == 2
                ? IconButton.filledTonal(onPressed: _export, icon: const Icon(Icons.picture_as_pdf_outlined, size: 20))
                : FilledButton.tonalIcon(onPressed: _export, icon: const Icon(Icons.picture_as_pdf_outlined, size: 18), label: Text(tr.exportPdf)),
          ),
          // Settings, rightmost on every screen.
          const SizedBox(width: 4),
          const PreferencesButton(),
          const SizedBox(width: 8),
        ]),
      ),
    );
  }

  /// The View pull-down: what the pages show, each with a check when on.
  Widget _viewMenu() => PopupMenuButton<VoidCallback>(
        tooltip: tr.menuView,
        constraints: const BoxConstraints(minWidth: 300),
        icon: const Icon(Icons.tune),
        onSelected: (f) => f(),
        itemBuilder: (_) => [
          _checkItem(s.options.showComments, tr.showComments, cmdLabel('C', shift: true), () => s.setShowComments(!s.options.showComments)),
          _checkItem(s.showHidden, tr.hiddenShown, cmdLabel('H', shift: true), () => s.setShowHidden(!s.showHidden)),
          _checkItem(s.foldLong, tr.foldLong(foldOver), cmdLabel('L', shift: true), () => s.setFoldLong(!s.foldLong)),
          const PopupMenuDivider(),
          _menuItem(Icons.tune, tr.viewOptionsMenu, cmdLabel(',', shift: true), _options),
        ],
      );

  /// What gave way as the window narrowed (see [_toolbar]).
  Widget _moreMenu(int tier) => PopupMenuButton<VoidCallback>(
        tooltip: tr.more,
        icon: const Icon(Icons.more_horiz),
        onSelected: (f) => f(),
        itemBuilder: (_) => [
          if (tier == 2) ...[
            _checkItem(!s.dualPage, tr.onePage, cmdLabel('1'), () => _setDual(false)),
            _checkItem(s.dualPage, tr.twoPages, cmdLabel('2'), () => _setDual(true)),
            const PopupMenuDivider(),
          ],
          _menuItem(Icons.insights_outlined, tr.statistics, cmdLabel('I'), _stats),
          _menuItem(Icons.print_outlined, tr.printMenu, cmdLabel('P'), _print),
        ],
      );

  PopupMenuItem<VoidCallback> _checkItem(bool on, String label, String key, VoidCallback f) => CheckedPopupMenuItem(
        value: f,
        checked: on,
        child: Row(children: [
          Expanded(child: Text(label)),
          const SizedBox(width: 24),
          Text(key, style: Theme.of(context).textTheme.bodySmall),
        ]),
      );

  PopupMenuItem<VoidCallback> _menuItem(IconData icon, String label, String key, VoidCallback f) => PopupMenuItem(
        value: f,
        child: Row(children: [
          Icon(icon, size: 20),
          const SizedBox(width: 12),
          Expanded(child: Text(label)),
          const SizedBox(width: 24),
          Text(key, style: Theme.of(context).textTheme.bodySmall),
        ]),
      );

  // ---- Back / Forward --------------------------------------------------------

  /// Back: the last place left by a jump. With none left it stays here (a
  /// stray Back, or a mouse button, shouldn't close the archive).
  void _back() {
    final e = s.takeBack(s.here);
    if (e == null) return;
    _show(e);
  }

  void _forward() {
    final e = s.takeForward(s.here);
    if (e != null) _show(e);
  }

  Future<void> _show(NavEntry e) async {
    switch (e) {
      case PageEntry p:
        await s.showPage(p);
      case SearchEntry q:
        await _pushSearch(SearchScreen(session: s, restore: q));
    }
  }

  /// Opens a search screen; when it closes with a place to go (Back or
  /// Forward from inside it), goes there.
  Future<void> _pushSearch(SearchScreen screen) async {
    final next = await Navigator.of(context).push<NavEntry>(MaterialPageRoute(builder: (_) => screen));
    if (next != null && mounted) await _show(next);
  }

  Widget _sidebarPanel() {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainerLowest,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          child: SegmentedButton<int>(
            showSelectedIcon: false,
            style: const ButtonStyle(visualDensity: VisualDensity.compact, textStyle: WidgetStatePropertyAll(TextStyle(fontSize: 12))),
            segments: [
              ButtonSegment(value: 0, label: Text(tr.documents)),
              ButtonSegment(value: 1, label: Text(tr.outline)),
              ButtonSegment(value: 2, label: Text(tr.search)),
            ],
            selected: {_tab},
            onSelectionChanged: (v) => setState(() => _tab = v.first),
          ),
        ),
        Expanded(child: switch (_tab) { 0 => _docs(), 1 => _outline(), _ => _searchPanel() }),
      ]),
    );
  }

  Widget _docs() {
    final files = s.plan.files;
    if (files.isEmpty) return Center(child: Text(tr.nothingMatches));
    return ListView.builder(
      itemCount: files.length,
      itemBuilder: (_, i) {
        final f = files[i];
        final sel = i == s.docIndex;
        final cs = Theme.of(context).colorScheme;
        return ListTile(
          dense: true,
          selected: sel,
          selectedTileColor: cs.secondaryContainer,
          selectedColor: cs.onSecondaryContainer,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          contentPadding: const EdgeInsets.symmetric(horizontal: 12),
          leading: Icon(_iconFor(f), size: 20),
          title: Text(f.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: sel ? const TextStyle(fontWeight: FontWeight.w600) : null),
          subtitle: Text(_shortRange(f), maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: Text('${f.items.length}', style: Theme.of(context).textTheme.bodySmall),
          onTap: () {
            if (i == s.docIndex) return;
            s.recordJump();
            s.openDoc(i);
          },
        );
      },
    );
  }

  static String _mon(int m) => tr.monthShort.split(',')[m - 1];

  /// "Jul – Dec 2011" or "Jan 2012 – Mar 2013": the dates without the count,
  /// which is shown on the right.
  String _shortRange(dynamic f) {
    final ds = [for (final i in (f.items as List<Item>)) if (i.date != null) i.date!.wall]..sort();
    if (ds.isEmpty) return '';
    final a = ds.first, b = ds.last;
    if (a.year == b.year) return a.month == b.month ? tr.monthYear(_mon(a.month), a.year) : tr.rangeSameYear(_mon(a.month), _mon(b.month), a.year);
    return '${tr.monthYear(_mon(a.month), a.year)} – ${tr.monthYear(_mon(b.month), b.year)}';
  }

  IconData _iconFor(dynamic f) {
    final items = (f.items as List<Item>);
    if (items.isEmpty) return Icons.description_outlined;
    return switch (items.first.section) {
      Section.posts => Icons.article_outlined,
      Section.events => Icons.event_outlined,
      Section.activity => Icons.forum_outlined,
      Section.communities => Icons.groups_outlined,
      Section.collections => Icons.collections_bookmark_outlined,
      Section.photos => Icons.photo_library_outlined,
      Section.bookmarks => Icons.bookmark_border,
      Section.circles => Icons.people_outline,
    };
  }

  Widget _outline() {
    final o = s.pagination?.outline ?? const [];
    if (o.isEmpty) return Center(child: Text(tr.noOutline));
    return ListView.builder(
      itemCount: o.length,
      itemBuilder: (_, i) {
        final e = o[i];
        return ListTile(
          dense: true,
          contentPadding: EdgeInsets.only(left: 16 + e.level * 18.0, right: 16),
          title: Text(e.label, style: e.level == 0 ? const TextStyle(fontWeight: FontWeight.w600) : null),
          trailing: Text('${e.page + 1}', style: Theme.of(context).textTheme.bodySmall),
          onTap: () {
            s.recordJump();
            _goTo(e.page);
          },
        );
      },
    );
  }

  Widget _searchPanel() {
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
        child: TextField(
          controller: _search,
          decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: tr.searchEverything, isDense: true, border: const OutlineInputBorder()),
          onSubmitted: _runSearch,
          onChanged: (v) {
            if (v.length >= 2 || v.isEmpty) _runSearch(v);
          },
        ),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(children: [
          if (_search.text.isNotEmpty) Text(_results.length == 500 ? tr.manyResults(500) : tr.nResults(_results.length), style: Theme.of(context).textTheme.bodySmall),
          const Spacer(),
          TextButton(onPressed: () => _openSearch(_search.text.trim().isEmpty ? null : _search.text.trim()), child: Text(tr.advancedSearch)),
        ]),
      ),
      Expanded(
        child: ListView.builder(
          itemCount: _results.length,
          itemBuilder: (_, i) {
            final it = _results[i];
            final d = it.date;
            return ListTile(
              dense: true,
              title: Text(it.title, maxLines: 2, overflow: TextOverflow.ellipsis),
              subtitle: Text('${it.section.label} · ${typeLabel(it.type)}${d == null ? '' : ' · ${d.wall.year}-${d.wall.month.toString().padLeft(2, '0')}-${d.wall.day.toString().padLeft(2, '0')}'}'),
              onTap: () => s.jumpToItem(it.id),
            );
          },
        ),
      ),
    ]);
  }

  Widget _pages() {
    final pg = s.pagination;
    return LayoutBuilder(builder: (context, c) {
      _viewportW = c.maxWidth;
      if (pg == null) return const Center(child: CircularProgressIndicator());
      if (s.paginating && pg.pages.length <= 1) {
        return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [const CircularProgressIndicator(), const SizedBox(height: 12), Text(tr.layingOut((s.progress * 100).round()))]));
      }
      final scale = _scale;
      // Zoomed past the window, the pages scroll sideways: without this the
      // part of the page beyond the right edge can't be reached. The tree has
      // the same shape at every zoom (the horizontal view simply has nothing to
      // scroll when the pages fit): a tree that changed shape would rebuild the
      // list and lose the place in the document.
      final rowW = (VStyle.pageW * scale) * _perRow + (_perRow - 1) * _gap + 64;
      final contentW = math.max(c.maxWidth, rowW);
      Widget rows = Scrollbar(
        controller: _scroll,
        // The vertical bar belongs to the window edge, not to the wide content
        // (the horizontal view sits between it and the list).
        notificationPredicate: (n) => n.depth == 1,
        child: Scrollbar(
          controller: _hScroll,
          child: SingleChildScrollView(
            controller: _hScroll,
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: contentW,
              child: ListView.builder(
                controller: _scroll,
                padding: const EdgeInsets.symmetric(vertical: 24),
                itemExtent: _extent,
                itemCount: (pg.pages.length + _perRow - 1) ~/ _perRow,
                cacheExtent: _extent,
                itemBuilder: (_, row) => Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var k = 0; k < _perRow; k++) ...[
                      if (k > 0) const SizedBox(width: _gap),
                      if (row * _perRow + k < pg.pages.length) _sheet(row * _perRow + k, pg, scale) else SizedBox(width: VStyle.pageW * scale),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      // Drag over any text on the pages to select it; Cmd/Ctrl+C copies it.
      return SelectionArea(child: rows);
    });
  }

  Widget _sheet(int i, Pagination pg, double scale) => Container(
        width: VStyle.pageW * scale,
        height: VStyle.pageH * scale,
        decoration: const BoxDecoration(color: Colors.white, boxShadow: [BoxShadow(color: Color(0x22000000), blurRadius: 8, offset: Offset(0, 2))]),
        child: FittedBox(
          child: PageSheet(
            key: ValueKey('${s.docIndex}-$i-${pg.hashCode}'),
            session: s,
            page: pg.pages[i],
            index: i,
            total: pg.pages.length,
            onOpenMedia: _openMedia,
            onFind: (t, person) => _openSearch(t, person),
          ),
        ),
      );

  Future<void> _options() async {
    await showDialog<void>(context: context, builder: (_) => _OptionsDialog(session: s));
  }
}

class _PageField extends StatefulWidget {
  const _PageField({required this.current, required this.total, required this.onSubmit, required this.focus, this.pair = false});

  /// Two-page view: shows "39–40".
  final bool pair;
  final FocusNode focus;
  final int current;
  final int total;
  final ValueChanged<int> onSubmit;
  @override
  State<_PageField> createState() => _PageFieldState();
}

class _PageFieldState extends State<_PageField> {
  final _c = TextEditingController();
  FocusNode get _f => widget.focus;

  @override
  void initState() {
    super.initState();
    // Select the number so typing replaces it (after ⌘G).
    _f.addListener(_selectAll);
  }

  void _selectAll() {
    if (_f.hasFocus) _c.selection = TextSelection(baseOffset: 0, extentOffset: _c.text.length);
  }

  @override
  void dispose() {
    _f.removeListener(_selectAll);
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_f.hasFocus) {
      final a = widget.pair ? widget.current - widget.current % 2 : widget.current;
      _c.text = widget.pair && a + 2 <= widget.total ? '${a + 1}–${a + 2}' : '${a + 1}';
    }
    return Row(mainAxisSize: MainAxisSize.min, children: [
      SizedBox(
        width: 66,
        child: TextField(
          controller: _c,
          focusNode: _f,
          textAlign: TextAlign.center,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(isDense: true, border: OutlineInputBorder(), contentPadding: EdgeInsets.symmetric(vertical: 6)),
          onSubmitted: (v) {
            final n = int.tryParse(RegExp(r'\d+').firstMatch(v)?[0] ?? '');
            if (n != null) widget.onSubmit(n - 1);
            _f.unfocus();
          },
        ),
      ),
      Padding(padding: const EdgeInsets.only(left: 6), child: Text(tr.ofTotal(widget.total))),
    ]);
  }
}

class _PrintDialog extends StatefulWidget {
  const _PrintDialog({required this.current, required this.total, this.title = ''});
  final String title;
  final int current;
  final int total;
  @override
  State<_PrintDialog> createState() => _PrintDialogState();
}

class _PrintDialogState extends State<_PrintDialog> {
  int _mode = 0;
  late final _from = TextEditingController(text: '${widget.current + 1}');
  late final _to = TextEditingController(text: '${widget.current + 1}');

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(tr.print),
      content: SizedBox(
        width: 380,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          RadioGroup<int>(
            groupValue: _mode,
            onChanged: (v) => setState(() => _mode = v ?? 0),
            child: Column(children: [
              RadioListTile(value: 0, title: Text(widget.title.isEmpty ? tr.printWhole : tr.printWholeOf(widget.title, widget.total))),
              RadioListTile(value: 1, title: Text(tr.printThisPage(widget.current + 1))),
              RadioListTile(
                value: 2,
                title: Row(children: [
                  Text(tr.printPages),
                  // Typing a page number picks this option.
                  SizedBox(width: 50, child: TextField(controller: _from, decoration: const InputDecoration(isDense: true), onTap: () => setState(() => _mode = 2), onChanged: (_) => setState(() => _mode = 2))),
                  Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: Text(tr.printTo)),
                  SizedBox(width: 50, child: TextField(controller: _to, decoration: const InputDecoration(isDense: true), onTap: () => setState(() => _mode = 2), onChanged: (_) => setState(() => _mode = 2))),
                ]),
              ),
            ]),
          ),
          const SizedBox(height: 8),
          Text(tr.printNote, style: Theme.of(context).textTheme.bodySmall),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr.cancel)),
        FilledButton(
          onPressed: () {
            switch (_mode) {
              case 0:
                Navigator.pop(context, (null, null));
              case 1:
                Navigator.pop(context, (widget.current, widget.current));
              default:
                final a = (int.tryParse(_from.text) ?? 1) - 1, b = (int.tryParse(_to.text) ?? 1) - 1;
                Navigator.pop(context, (a.clamp(0, widget.total - 1), b.clamp(a, widget.total - 1)));
            }
          },
          child: Text(tr.printMenu),
        ),
      ],
    );
  }
}

/// What the viewer shows and how.
class _OptionsDialog extends StatefulWidget {
  const _OptionsDialog({required this.session});
  final ArchiveSession session;
  @override
  State<_OptionsDialog> createState() => _OptionsDialogState();
}

class _OptionsDialogState extends State<_OptionsDialog> {
  late final ConvertOptions o = widget.session.options.copy();
  /// Types grouped by the section they appear in ("Posts", "Activity", …).
  late final Map<Section, List<String>> _typesBy = () {
    final m = <Section, Set<String>>{};
    for (final i in widget.session.scan.items) {
      m.putIfAbsent(i.section, () => {}).add(i.type);
    }
    return {for (final e in m.entries) e.key: e.value.toList()..sort()};
  }();

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    Widget sw(String label, bool v, ValueChanged<bool> on) => SwitchListTile(dense: true, title: Text(label), value: v, onChanged: (x) => setState(() => on(x)));
    final sections = {for (final i in widget.session.scan.items) i.section};
    return AlertDialog(
      title: Text(tr.viewOptions),
      // Two columns: what is shown (left) and how pages look (right), so
      // every setting is visible without scrolling.
      content: SizedBox(
        width: sheetSize(context, width: 940, height: 560).width,
        height: sheetSize(context, width: 940, height: 560).height,
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: ListView(children: [
          Text(tr.whatToShow, style: t.titleMedium),
          const SizedBox(height: 10),
          Text(tr.documents, style: t.titleSmall),
          const SizedBox(height: 8),
          Row(children: [
            Text(tr.splitBy),
            DropdownButton<SplitBy>(value: o.split1, items: [for (final v in SplitBy.values) DropdownMenuItem(value: v, child: Text(v.label))], onChanged: (v) => setState(() => o.split1 = v!)),
            Text(tr.thenBy),
            DropdownButton<SplitBy>(value: o.split2, items: [for (final v in SplitBy.values) DropdownMenuItem(value: v, child: Text(v.label))], onChanged: (v) => setState(() => o.split2 = v!)),
          ]),
          sw(tr.newestFirst, o.newestFirst, (v) => o.newestFirst = v),
          sw(tr.onePostPerPage, o.onePostPerPage, (v) => o.onePostPerPage = v),
          const Divider(),
          Text(tr.sections, style: t.titleSmall),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final sct in Section.values.where(sections.contains))
              FilterChip(label: Text(sct.label), selected: o.sections.contains(sct), onSelected: (v) => setState(() => v ? o.sections.add(sct) : o.sections.remove(sct))),
          ]),
          const SizedBox(height: 10),
          Text(tr.types, style: t.titleSmall),
          for (final e in _typesBy.entries.where((e) => e.value.length > 1)) ...[
            const SizedBox(height: 6),
            Row(children: [
              Text(e.key.label, style: t.labelLarge),
              const SizedBox(width: 8),
              TextButton(onPressed: () => setState(() => o.excludedTypes.removeAll(e.value)), child: Text(tr.all)),
              TextButton(onPressed: () => setState(() => o.excludedTypes.addAll(e.value)), child: Text(tr.none)),
            ]),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final ty in e.value)
                FilterChip(label: Text(typeLabel(ty)), selected: !o.excludedTypes.contains(ty), onSelected: (v) => setState(() => v ? o.excludedTypes.remove(ty) : o.excludedTypes.add(ty))),
            ]),
          ],
          ])),
          const VerticalDivider(width: 32),
          Expanded(child: ListView(children: [
          Text(tr.pageContent, style: t.titleMedium),
          const SizedBox(height: 10),
          Row(children: [
            Text(tr.textSize),
            const SizedBox(width: 12),
            const Text('A', style: TextStyle(fontSize: 11)),
            Expanded(child: Slider(min: 8, max: 16, divisions: 16, value: o.fontSize, label: o.fontSize.toStringAsFixed(1), onChanged: (v) => setState(() => o.fontSize = v))),
            const Text('A', style: TextStyle(fontSize: 18)),
            SizedBox(width: 56, child: Text('${o.fontSize.toStringAsFixed(1)} pt', textAlign: TextAlign.right)),
          ]),
          sw(tr.comments, o.showComments, (v) => o.showComments = v),
          sw(tr.plusOnesReshares, o.showPlusOnes, (v) => o.showPlusOnes = v),
          sw(tr.peopleNames, o.showPeople, (v) => o.showPeople = v),
          sw(tr.audienceOpt, o.showAudience, (v) => o.showAudience = v),
          sw(tr.linksOpt, o.showLinks, (v) => o.showLinks = v),
          Row(children: [
            Text(tr.photoLayout),
            DropdownButton<AlbumLayout>(value: o.albumLayout, items: [for (final v in AlbumLayout.values) DropdownMenuItem(value: v, child: Text(v.label))], onChanged: (v) => setState(() => o.albumLayout = v!)),
          ]),
          Row(children: [
            Text(tr.times),
            DropdownButton<TimeDisplay>(value: o.time, items: [for (final v in TimeDisplay.values) DropdownMenuItem(value: v, child: Text(v.label))], onChanged: (v) => setState(() => o.time = v!)),
          ]),
          ])),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr.cancel)),
        FilledButton(
          onPressed: () {
            final s = widget.session;
            s.options = o..maxFileMB = 0;
            s.save();
            Navigator.pop(context);
            s.relayout(replan: true);
          },
          child: Text(tr.apply),
        ),
      ],
    );
  }
}
