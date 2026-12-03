// Search by content or by person, within a time range and in a chosen order.
// Every search is kept in a history table; click one to see its results again.

import 'commands.dart';
import 'window_title.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/model.dart';
import '../core/search.dart';
import '../viewer/media_tiles.dart' show openUrl;
import 'dev_harness.dart';
import 'keys.dart';
import 'session.dart';
import '../l10n/l10n.dart';
import 'preferences.dart';

String _ymd(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

String _range(SearchQuery q) {
  if (q.from == null && q.to == null) return tr.anyTime;
  return '${q.from == null ? '…' : _ymd(q.from!)} – ${q.to == null ? '…' : _ymd(q.to!)}';
}

String _when(DateTime t) {
  final now = DateTime.now();
  final hm = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  return t.year == now.year && t.month == now.month && t.day == now.day ? tr.todayAt(hm) : '${_ymd(t)} $hm';
}

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key, required this.session, this.initial, this.person = false, this.restore});
  final ArchiveSession session;
  final String? initial;

  /// Reopens a search as it was (Back or Forward).
  final SearchEntry? restore;

  /// Start in person mode (clicking a name in the viewer).
  final bool person;
  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  ArchiveSession get s => widget.session;
  late final Object _titleToken;
  late final _text = TextEditingController(text: widget.initial ?? '');
  // Esc leaves the screen even while typing (the text field would keep it).
  final _resultsScroll = ScrollController();
  bool _historyOpen = true;
  late final _focus = FocusNode(onKeyEvent: (_, e) {
    if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.escape) {
      _navBack();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  });
  final _pageFocus = FocusNode(debugLabel: 'search page');
  late SearchBy by = widget.person ? SearchBy.person : SearchBy.content;
  DateTimeRange? range;
  SearchOrder order = SearchOrder.newest;

  SearchQuery? current;
  List<SearchHit> hits = [];
  List<HitGroup> groups = [];

  /// Groups (by post key) whose other hits are shown.
  final Set<String> unfolded = {};

  void _setHits(List<SearchHit> h) {
    hits = h;
    groups = groupHits(h);
    unfolded.clear();
  }

  bool get _anyFoldable => groups.any((g) => g.hits.length > 1);
  bool get _allUnfolded => groups.where((g) => g.hits.length > 1).every((g) => unfolded.contains(g.key));
  late final List<String> people = peopleNames(s.scan.items);
  late final Map<String, String> profiles = profileUrls(s.scan.items);

  /// Items the viewer shows with the current View options (others can't be
  /// opened from here).
  late final Set<String> shown = {for (final f in s.plan.files) for (final i in f.items) i.id};

  /// Profile links for a person search: the exact name, else up to three
  /// names that contain the query.
  List<MapEntry<String, String>> _profilesFor(String q) {
    final l = q.trim().toLowerCase();
    final exact = profiles.entries.where((e) => e.key.toLowerCase() == l).toList();
    if (exact.isNotEmpty) return exact;
    return profiles.entries.where((e) => e.key.toLowerCase().contains(l)).take(3).toList();
  }
  late final (DateTime, DateTime) bounds = _bounds();

  (DateTime, DateTime) _bounds() {
    DateTime? lo, hi;
    for (final i in s.scan.items) {
      final d = i.date?.wall;
      if (d == null) continue;
      if (lo == null || d.isBefore(lo)) lo = d;
      if (hi == null || d.isAfter(hi)) hi = d;
    }
    final now = DateTime.now();
    return (lo ?? DateTime(now.year - 10), hi ?? now);
  }

  @override
  void initState() {
    super.initState();
    _titleToken = WindowTitle.push('${tr.search} — ${s.meta.owner ?? tr.appTitle}');
    final h = DevHarness.instance.handlers;
    h['result'] = (a) {
      final g = groups[(int.tryParse(a) ?? 1) - 1];
      _open(g.lead);
    };
    h['snav'] = (a) => a == 'forward' ? _navForward() : _navBack();
    h['unfold'] = (_) => _unfoldAll();
    h['sscroll'] = (a) => _resultsScroll.jumpTo(double.tryParse(a) ?? 0);
    final r = widget.restore;
    if (r != null) {
      _text.text = r.text;
      by = r.by;
      order = r.order;
      range = r.from == null && r.to == null ? null : DateTimeRange(start: r.from ?? bounds.$1, end: r.to ?? bounds.$2);
      if (r.ran && r.text.trim().isNotEmpty) {
        final q = SearchQuery(text: r.text, by: r.by, from: r.from, to: r.to, order: r.order);
        _setHits(runSearch(s.scan.items, q));
        current = q;
        unfolded.addAll(r.unfolded);
        // Back where the list was scrolled to.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_resultsScroll.hasClients) _resultsScroll.jumpTo(r.scroll.clamp(0, _resultsScroll.position.maxScrollExtent));
        });
      }
    } else if (_text.text.trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _run());
    }
    // Otherwise the box starts empty; past searches are in the history table.
  }

  @override
  void dispose() {
    WindowTitle.pop(_titleToken);
    AppCommands.instance.unregister(this);
    _text.dispose();
    _focus.dispose();
    _pageFocus.dispose();
    _resultsScroll.dispose();
    super.dispose();
  }

  void _run() {
    if (_text.text.trim().isEmpty) return;
    final q = SearchQuery(text: _text.text.trim(), by: by, from: range?.start, to: range?.end, order: order);
    setState(() {
      _setHits(s.search(q));
      current = q;
    });
  }

  /// Shows a search from the history without moving it in the table.
  void _show(SearchQuery q) {
    setState(() {
      _text.text = q.text;
      by = q.by;
      order = q.order;
      range = q.from == null && q.to == null ? null : DateTimeRange(start: q.from ?? bounds.$1, end: q.to ?? bounds.$2);
      _setHits(runSearch(s.scan.items, q));
      current = q;
    });
    s.save();
  }

  Future<void> _pickRange() async {
    final first = DateTime(bounds.$1.year, bounds.$1.month, bounds.$1.day);
    final last = DateTime(bounds.$2.year, bounds.$2.month, bounds.$2.day);
    final r = await showDateRangePicker(
      context: context,
      firstDate: first,
      lastDate: last,
      initialDateRange: range,
      initialEntryMode: DatePickerEntryMode.input,
      helpText: tr.onlyPostsFrom,
    );
    if (r != null) setState(() => range = r);
  }

  /// This screen as it is now, for Back and Forward.
  SearchEntry _snapshot() => SearchEntry(
        text: current?.text ?? _text.text,
        by: current?.by ?? by,
        from: current?.from ?? range?.start,
        to: current?.to ?? range?.end,
        order: current?.order ?? order,
        ran: current != null,
        unfolded: Set.of(unfolded),
        scroll: _resultsScroll.hasClients ? _resultsScroll.offset : 0,
      );

  void _open(SearchHit h) {
    if (!shown.contains(h.item.id)) {
      // Leaving would land nowhere: the viewer leaves this out right now.
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: Text(tr.leftOutByOptions('${h.item.section.label} · ${typeLabel(h.item.type)}')),
          duration: const Duration(seconds: 6),
        ));
      return;
    }
    // Back from the post returns here, results and all.
    s.recordJump(_snapshot());
    Navigator.of(context).pop();
    s.jumpToItem(h.item.id, record: false, unfold: true);
  }

  /// Back: to where search was opened from (or the place before that).
  void _navBack() {
    final e = s.takeBack(_snapshot());
    Navigator.of(context).pop(e);
  }

  void _navForward() {
    final e = s.takeForward(_snapshot());
    if (e != null) Navigator.of(context).pop(e);
  }

  void _foldAll() => setState(unfolded.clear);
  void _unfoldAll() => setState(() => unfolded.addAll(groups.where((g) => g.hits.length > 1).map((g) => g.key)));
  void _clearRange() => setState(() => range = null);

  static List<KeyHelp> get _keys => <KeyHelp>[
    (tr.returnKey, tr.search),
    (cmdLabel('F'), tr.skTypeBox),
    ('${cmdLabel('1')}  ${cmdLabel('2')}', tr.skContentPerson),
    (cmdLabel('D'), tr.skRange),
    (cmdLabel('D', shift: true), tr.anyTime),
    (cmdLabel(']', alt: true), tr.unfoldAll),
    (cmdLabel('[', alt: true), tr.foldAll),
    (cmdLabel('C'), tr.vkCopy),
    ('Esc  $backLabel  ${tr.mouse} ◀', tr.skBack),
    ('$forwardLabel  ${tr.mouse} ▶', tr.skForward),
    (cmdLabel(','), tr.prefsTitle),
    (cmdLabel('/'), tr.keysThisList),
  ];

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    AppCommands.instance.register(this, {
      'search': () => _focus.requestFocus(),
      'back': _navBack,
      if (s.navForward.isNotEmpty) 'forward': _navForward,
      'shortcuts': () => showShortcutHelp(context, tr.search, _keys),
    });
    return CallbackShortcuts(
      bindings: {
        cmd(LogicalKeyboardKey.keyF): () => _focus.requestFocus(),
        cmd(LogicalKeyboardKey.digit1): () => setState(() => by = SearchBy.content),
        cmd(LogicalKeyboardKey.digit2): () => setState(() => by = SearchBy.person),
        cmd(LogicalKeyboardKey.keyD): _pickRange,
        cmd(LogicalKeyboardKey.keyD, shift: true): _clearRange,
        cmd(LogicalKeyboardKey.bracketRight, alt: true): _unfoldAll,
        cmd(LogicalKeyboardKey.bracketLeft, alt: true): _foldAll,
        ...backKeys(_navBack),
        ...forwardKeys(_navForward),
        const SingleActivator(LogicalKeyboardKey.escape): _navBack,
        cmd(LogicalKeyboardKey.slash): () => showShortcutHelp(context, tr.search, _keys),
      },
      child: MouseNavButtons(back: _navBack, forward: _navForward, child: Focus(focusNode: _pageFocus, child: Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        titleSpacing: 8,
        title: Row(children: [
          IconButton(
            tooltip: withKey(s.navBack.isEmpty ? tr.backToViewer : tr.backTo(s.describe(s.navBack.last)), backLabel),
            onPressed: _navBack,
            icon: const Icon(Icons.arrow_back),
          ),
          const SizedBox(width: 4),
          IconButton(
            tooltip: withKey(s.navForward.isEmpty ? tr.forward : tr.forwardTo(s.describe(s.navForward.last)), forwardLabel),
            onPressed: s.navForward.isEmpty ? null : _navForward,
            icon: const Icon(Icons.arrow_forward),
          ),
          const SizedBox(width: 12),
          Flexible(child: Text(tr.searchTitle(s.meta.owner ?? 'Google+'), overflow: TextOverflow.ellipsis)),
        ]),
        actions: [
          const PreferencesButton(),
          const SizedBox(width: 12),
        ],
      ),
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
          child: Wrap(spacing: 12, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
            SegmentedButton<SearchBy>(
              segments: [
                ButtonSegment(value: SearchBy.content, icon: const Icon(Icons.notes), label: Text(tr.byContent), tooltip: withKey(tr.contentTip, cmdLabel('1'))),
                ButtonSegment(value: SearchBy.person, icon: const Icon(Icons.person_outline), label: Text(tr.byPerson), tooltip: withKey(tr.personTip, cmdLabel('2'))),
              ],
              selected: {by},
              onSelectionChanged: (v) => setState(() => by = v.first),
            ),
            SizedBox(width: 420, child: _field()),
            Tooltip(
              message: withKey(tr.betweenDates, cmdLabel('D')),
              child: OutlinedButton.icon(
                onPressed: _pickRange,
                icon: const Icon(Icons.date_range_outlined),
                label: Text(range == null ? tr.anyTime : '${_ymd(range!.start)} – ${_ymd(range!.end)}'),
              ),
            ),
            if (range != null) IconButton(tooltip: withKey(tr.anyTime, cmdLabel('D', shift: true)), onPressed: _clearRange, icon: const Icon(Icons.close)),
            PopupMenuButton<SearchOrder>(
              tooltip: tr.resultOrder,
              initialValue: order,
              onSelected: (o) => setState(() => order = o),
              itemBuilder: (_) => [for (final o in SearchOrder.values) CheckedPopupMenuItem(value: o, checked: o == order, child: Text(o.label))],
              // Looks like the "Any time" button next to it; the menu takes the click.
              child: IgnorePointer(
                child: OutlinedButton.icon(
                  onPressed: () {},
                  icon: const Icon(Icons.sort),
                  label: Row(mainAxisSize: MainAxisSize.min, children: [Text(order.label), const Icon(Icons.arrow_drop_down, size: 20)]),
                ),
              ),
            ),
            Tooltip(message: withKey(tr.search, tr.returnKey), child: FilledButton.icon(onPressed: _run, icon: const Icon(Icons.search), label: Text(tr.search))),
          ]),
        ),
        const Divider(height: 1),
        Expanded(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (_historyOpen) ...[
              SizedBox(width: 300, child: _history(t)),
              const VerticalDivider(width: 1),
            ],
            Expanded(child: _results(t)),
          ]),
        ),
      ]),
    ))),
    );
  }

  Widget _field() {
    final hint = by == SearchBy.person ? tr.personHint : tr.contentHint;
    InputDecoration deco() => InputDecoration(prefixIcon: Icon(by == SearchBy.person ? Icons.person_search_outlined : Icons.search), hintText: hint, isDense: true, border: const OutlineInputBorder());
    if (by == SearchBy.content) {
      return TextField(controller: _text, focusNode: _focus, autofocus: true, decoration: deco(), onSubmitted: (_) => _run());
    }
    return RawAutocomplete<String>(
      textEditingController: _text,
      focusNode: _focus,
      optionsBuilder: (v) {
        final q = v.text.trim().toLowerCase();
        if (q.isEmpty) return const [];
        final found = people.where((n) => n.toLowerCase().contains(q)).take(12).toList();
        // Nothing to suggest when the box already holds exactly that name
        // (after clicking a name in the viewer, or picking a suggestion).
        if (found.length == 1 && found.first.toLowerCase() == q) return const [];
        return found;
      },
      onSelected: (_) {
        _run();
        _pageFocus.requestFocus();
      },
      // Enter searches for what was typed; moving focus to the page closes the
      // suggestions, which would otherwise stay over the results.
      fieldViewBuilder: (_, c, f, submit) => TextField(controller: c, focusNode: f, autofocus: true, decoration: deco(), onSubmitted: (_) {
        _run();
        _pageFocus.requestFocus();
      }),
      optionsViewBuilder: (_, onSelected, options) => Align(
        alignment: Alignment.topLeft,
        child: Material(
          elevation: 4,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420, maxHeight: 360),
            child: ListView(shrinkWrap: true, padding: EdgeInsets.zero, children: [
              for (final o in options) ListTile(dense: true, leading: const Icon(Icons.person_outline, size: 18), title: Text(o), onTap: () => onSelected(o)),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _history(TextTheme t) {
    final list = s.searchHistory;
    final cs = Theme.of(context).colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 4, 4),
        child: Row(children: [
          Text(tr.searchHistory, style: t.titleSmall),
          const Spacer(),
          if (list.isNotEmpty)
            Tooltip(
              message: tr.clearHistoryTip,
              child: TextButton(
                onPressed: () => setState(() {
                  for (final q in List.of(list)) {
                    s.forgetSearch(q);
                  }
                }),
                child: Text(tr.clear),
              ),
            ),
          IconButton(tooltip: tr.hideHistory, onPressed: () => setState(() => _historyOpen = false), icon: const Icon(Icons.chevron_left)),
        ]),
      ),
      Expanded(
        child: list.isEmpty
            ? Center(child: Text(tr.searchesListed, style: t.bodySmall))
            : ListView.builder(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                itemCount: list.length,
                itemBuilder: (_, i) {
                  final q = list[i];
                  final sel = current?.key == q.key;
                  return Tooltip(
                    message: tr.showAgain(_when(q.at)),
                    waitDuration: const Duration(milliseconds: 900),
                    child: Material(
                      color: sel ? cs.secondaryContainer : Colors.transparent,
                      borderRadius: BorderRadius.circular(8),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: () => _show(q),
                        mouseCursor: SystemMouseCursors.click,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(10, 7, 0, 7),
                          child: Row(children: [
                            Icon(q.by == SearchBy.person ? Icons.person_outline : Icons.notes, size: 16, color: cs.onSurfaceVariant),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Text(q.text, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                                Text(
                                  [_range(q), q.order.label, if (q.count != null) tr.nResults(q.count!)].join(' · '),
                                  style: t.bodySmall!.copyWith(color: cs.onSurfaceVariant),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ]),
                            ),
                            IconButton(
                              tooltip: tr.removeFromHistory,
                              visualDensity: VisualDensity.compact,
                              iconSize: 16,
                              onPressed: () => setState(() => s.forgetSearch(q)),
                              icon: const Icon(Icons.close),
                            ),
                          ]),
                        ),
                      ),
                    ),
                  );
                },
              ),
      ),
    ]);
  }

  Widget _results(TextTheme t) {
    final q = current;
    if (q == null) return Center(child: Text(tr.searchIntro, style: t.bodyMedium));
    const head = TextStyle(fontWeight: FontWeight.w600, fontSize: 12);
    final words = q.by == SearchBy.content ? q.text.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList() : <String>[];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: EdgeInsets.fromLTRB(_historyOpen ? 16 : 4, 6, 12, 6),
        child: Row(children: [
          if (!_historyOpen) IconButton(tooltip: tr.showHistory, onPressed: () => setState(() => _historyOpen = true), icon: const Icon(Icons.history)),
          Expanded(
            child: Text(
              tr.resultsSummary(tr.nResults(hits.length), groups.length == hits.length ? '' : tr.inNPosts(groups.length), q.by.label.toLowerCase(), q.text, _range(q), q.order.label),
              style: t.titleSmall,
            ),
          ),
          if (_anyFoldable)
            _allUnfolded
                ? Tooltip(
                    message: withKey(tr.onePerPost, cmdLabel('[', alt: true)),
                    child: TextButton.icon(onPressed: _foldAll, icon: const Icon(Icons.unfold_less), label: Text(tr.foldAll)),
                  )
                : Tooltip(
                    message: withKey(tr.everyResult, cmdLabel(']', alt: true)),
                    child: TextButton.icon(onPressed: _unfoldAll, icon: const Icon(Icons.unfold_more), label: Text(tr.unfoldAll)),
                  ),
        ]),
      ),
      if (q.by == SearchBy.person)
        for (final p in _profilesFor(q.text))
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: Row(children: [
              const Icon(Icons.account_circle_outlined, size: 16),
              const SizedBox(width: 6),
              Text(tr.profileOf(p.key), style: t.bodySmall),
              Tooltip(
                message: tr.openInBrowser,
                child: InkWell(
                  onTap: () => openUrl(p.value),
                  child: Text(p.value, style: t.bodySmall!.copyWith(color: Theme.of(context).colorScheme.primary, decoration: TextDecoration.underline)),
                ),
              ),
              const SizedBox(width: 4),
              Icon(Icons.open_in_new, size: 13, color: Theme.of(context).colorScheme.primary),
            ]),
          ),
      Container(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
        child: Row(children: [
          SizedBox(width: 96, child: Text(tr.colDate, style: head)),
          SizedBox(width: 210, child: Text(q.by == SearchBy.person ? tr.colWhereInvolvement : tr.colWhereBy, style: head)),
          Expanded(child: Text(tr.colText, style: head)),
          SizedBox(width: 48, child: Align(alignment: Alignment.centerRight, child: Tooltip(message: tr.comments, child: const Icon(Icons.chat_bubble_outline, size: 14)))),
          const SizedBox(width: 48, child: Text('+1', style: head, textAlign: TextAlign.right)),
        ]),
      ),
      Expanded(
        child: hits.isEmpty
            ? Center(child: Text(tr.nothingFound, style: t.bodyMedium))
            : SelectionArea(
                child: Builder(builder: (_) {
                  // One row per post; its other hits follow, indented, when unfolded.
                  final rows = <(SearchHit, HitGroup, bool)>[];
                  for (final g in groups) {
                    final lead = g.lead;
                    rows.add((lead, g, true));
                    if (unfolded.contains(g.key)) {
                      for (final h in g.hits) {
                        if (!identical(h, lead)) rows.add((h, g, false));
                      }
                    }
                  }
                  return ListView.separated(
                    controller: _resultsScroll,
                    itemCount: rows.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, i) => _row(rows[i].$1, rows[i].$2, rows[i].$3, q, words, t),
                  );
                }),
              ),
      ),
    ]);
  }

  Widget _row(SearchHit h, HitGroup g, bool lead, SearchQuery q, List<String> words, TextTheme t) {
    final it = h.item;
    final d = it.date?.wall;
    final by = q.by == SearchBy.person ? h.roles.join(', ') : _author(it);
    final more = g.hits.length - 1;
    final open = unfolded.contains(g.key);
    final cs = Theme.of(context).colorScheme;
    return Tooltip(
      message: tr.openInViewer,
      waitDuration: const Duration(milliseconds: 900),
      child: Material(
        color: lead ? Colors.transparent : cs.surfaceContainerLow,
        child: InkWell(
          onTap: () => _open(h),
          mouseCursor: SystemMouseCursors.click,
          child: Padding(
            padding: EdgeInsets.fromLTRB(lead ? 16 : 40, 8, 16, 8),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: lead ? 96 : 72, child: Text(d == null ? '' : _ymd(d), style: t.bodySmall)),
              SizedBox(
                width: 210,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${it.section.label} · ${typeLabel(it.type)}', style: t.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                  if (!shown.contains(it.id))
                    Tooltip(
                      message: tr.turnedOff,
                      child: Text(tr.notInViewer, style: t.bodySmall!.copyWith(color: cs.error, fontStyle: FontStyle.italic)),
                    ),
                  if (by.isNotEmpty) Text(by, style: t.bodySmall!.copyWith(color: cs.onSurfaceVariant), maxLines: 2, overflow: TextOverflow.ellipsis),
                  if (lead && more > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(4),
                        onTap: () => setState(() => open ? unfolded.remove(g.key) : unfolded.add(g.key)),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(open ? Icons.expand_less : Icons.expand_more, size: 16, color: cs.primary),
                          Text(open ? tr.fold : tr.moreAboutPost(more), style: t.bodySmall!.copyWith(color: cs.primary, fontWeight: FontWeight.w600)),
                        ]),
                      ),
                    ),
                ]),
              ),
              Expanded(child: Text.rich(_highlight(h.snippet, words, t.bodyMedium!), maxLines: 3, overflow: TextOverflow.ellipsis)),
              SizedBox(width: 48, child: Text(h.comments == 0 ? '' : '${h.comments}', style: t.bodySmall, textAlign: TextAlign.right)),
              SizedBox(width: 48, child: Text(h.plusOnes == 0 ? '' : '${h.plusOnes}', style: t.bodySmall, textAlign: TextAlign.right)),
            ]),
          ),
        ),
      ),
    );
  }

  String _author(Item it) => switch (it) { PostItem p => p.author.name, EventItem e => e.creator?.name ?? '', _ => '' };

  TextSpan _highlight(String text, List<String> words, TextStyle style) {
    if (words.isEmpty) return TextSpan(text: text, style: style);
    final lower = text.toLowerCase();
    final spans = <TextSpan>[];
    var i = 0;
    while (i < text.length) {
      var best = -1, len = 0;
      for (final w in words) {
        final j = lower.indexOf(w, i);
        if (j >= 0 && (best < 0 || j < best)) {
          best = j;
          len = w.length;
        }
      }
      if (best < 0) {
        spans.add(TextSpan(text: text.substring(i)));
        break;
      }
      if (best > i) spans.add(TextSpan(text: text.substring(i, best)));
      spans.add(TextSpan(text: text.substring(best, best + len), style: const TextStyle(backgroundColor: Color(0xfffff176), color: Color(0xff1d1d22), fontWeight: FontWeight.w600)));
      i = best + len;
    }
    return TextSpan(style: style, children: spans);
  }
}
