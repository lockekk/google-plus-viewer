import 'commands.dart';
import 'window_title.dart';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../core/model.dart';
import '../core/stats.dart';
import 'dev_harness.dart';
import 'import_screen.dart' show revealFile;
import 'keys.dart';
import 'session.dart';
import '../l10n/l10n.dart';
import 'preferences.dart';

const _palette = [
  Color(0xff1a66d6),
  Color(0xffe8710a),
  Color(0xff1e8e3e),
  Color(0xffd93025),
  Color(0xff9334e6),
  Color(0xff12a4af),
  Color(0xfff9ab00),
  Color(0xffe52592),
  Color(0xff5f6368),
  Color(0xff7cb342),
];
String _mon(int m) => tr.monthShort.split(',')[m - 1];

/// Monday = 0.
String _wd(int d) => tr.weekdaysShort.split(',')[d];

/// Takeout's RSVP headings as plain words: "42 going · 107 no reply".
String _rsvpLabel(String status) => switch (status.toLowerCase()) {
      'yes' => tr.rsvpGoing,
      'no' => tr.rsvpNotGoing,
      'maybe' => tr.rsvpMaybe,
      'not responded' => tr.rsvpNoReply,
      'invited' => tr.rsvpInvited,
      _ => status,
    };

// Colours that follow the theme. The screen sets [_dark] each build; the
// chart painters read these while painting.
bool _dark = false;
Color get _bg => _dark ? const Color(0xff17191c) : const Color(0xfff3f5f7);
Color get _cardBg => _dark ? const Color(0xff24272b) : Colors.white;
Color get _muted => _dark ? const Color(0xffaab2bb) : const Color(0xff59636e);
Color get _faint => _dark ? const Color(0xff828b95) : const Color(0xff8c959f);
Color get _line => _dark ? const Color(0xff33373c) : const Color(0xffeef1f4);
Color get _heatLow => _dark ? const Color(0xff1d3557) : const Color(0xffc6dafc);
Color get _heatHigh => _dark ? const Color(0xff8ab4f8) : const Color(0xff0b3d91);

/// A chart key in the app's language: post types and audience buckets are
/// counted under their stored English names.
String _show(String k) => audienceLabel(typeLabel(k));

String _ymd(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
String _num(num n) =>
    n >= 10000 ? '${(n / 1000).toStringAsFixed(1)}k' : n.round().toString();

class StatsScreen extends StatefulWidget {
  const StatsScreen({super.key, required this.session});
  final ArchiveSession session;
  @override
  State<StatsScreen> createState() => _StatsScreenState();
}

class _StatsScreenState extends State<StatsScreen> {
  late ArchiveStats st;
  late List<int> allYears;
  RangeValues? range;
  bool includeHidden = false;
  bool excludeReshares = false;

  Metric metric = Metric.posts;
  Grouping grouping = Grouping.month;
  bool line = false;
  bool markPeaks = true;
  bool markEvents = true;
  Metric peakMetric = Metric.activity;
  int? heatYear;
  bool punchElsewhere = false;
  int peopleTab = 0;
  int topTab = 0;

  ArchiveSession get s => widget.session;
  late final Object _titleToken;
  final _scroll = ScrollController();
  final _content = GlobalKey();
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _titleToken = WindowTitle.push('${tr.statistics} — ${s.meta.owner ?? tr.appTitle}');
    DevHarness.instance.handlers['scroll'] = (a) =>
        _scroll.jumpTo(double.tryParse(a) ?? 0);
    DevHarness.instance.handlers['png'] = _savePng;
    _compute();
    allYears = st.years;
    if (allYears.isNotEmpty)
      range = RangeValues(allYears.first.toDouble(), allYears.last.toDouble());
    heatYear = allYears.isEmpty ? null : (st.charsByYear.entries.toList()..sort((a, b) => b.value[1] - a.value[1])).firstOrNull?.key ?? allYears.last;
  }

  void _compute() {
    st = ArchiveStats.compute(
      s.scan,
      StatsFilter(
        fromYear: range?.start.round(),
        toYear: range?.end.round(),
        includeHidden: includeHidden,
        hidden: s.hidden,
        excludeReshares: excludeReshares,
      ),
    );
  }

  void _refilter() => setState(_compute);

  @override
  void dispose() {
    WindowTitle.pop(_titleToken);
    AppCommands.instance.unregister(this);
    final h = DevHarness.instance.handlers;
    if (h['png'] == _savePng) h.remove('png');
    _scroll.dispose();
    super.dispose();
  }

  /// Asks where to save, then saves the whole statistics page as a PNG.
  Future<void> _exportPng() async {
    final years = range == null ? '' : ' ${range!.start.round()}-${range!.end.round()}';
    final loc = await getSaveLocation(
      suggestedName: '${tr.statistics} · ${s.meta.owner ?? 'Google+'}$years.png',
      acceptedTypeGroups: [XTypeGroup(label: tr.pngImage, extensions: ['png'])],
      confirmButtonText: tr.export,
    );
    if (loc == null || !mounted) return;
    var path = loc.path;
    if (!path.toLowerCase().endsWith('.png')) path = '$path.png';
    await _savePng(path);
  }

  /// Saves the whole page, not just the visible part, as wide as the screen
  /// shows it (in real pixels, so it is sharp on Retina displays).
  Future<void> _savePng(String path) async {
    if (!mounted) return;
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    try {
      await WidgetsBinding.instance.endOfFrame;
      final ro = _content.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final size = ro.size;
      // GPUs cap one image side at 16384 px.
      final ratio = math.min(dpr, 16384 / math.max(size.width, size.height));
      final img = await ro.toImage(pixelRatio: ratio);
      final png = await img.toByteData(format: ui.ImageByteFormat.png);
      final w = img.width, h = img.height;
      img.dispose();
      await File(path).writeAsBytes(png!.buffer.asUint8List());
      messenger.showSnackBar(SnackBar(
        content: Text(tr.savedPng(w, h, path)),
        duration: const Duration(seconds: 8),
        action: SnackBarAction(label: tr.openFolder, onPressed: () => revealFile(path)),
      ));
    } on Object catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(tr.couldNotSave(e))));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _jump(Item it) {
    if (!s.isShown(it.id)) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(tr.leftOutByOptions('${it.section.label} · ${typeLabel(it.type)}'))));
      return;
    }
    Navigator.of(context).pop();
    s.jumpToItem(it.id);
  }

  void _jumpToPeriod(DateTime start) {
    final items =
        s.scan.items
            .where(
              (i) =>
                  i.section == Section.posts &&
                  i.date != null &&
                  !i.date!.wall.isBefore(start),
            )
            .toList()
          ..sort((a, b) => a.date!.compareTo(b.date!));
    if (items.isNotEmpty) _jump(items.first);
  }

  static List<KeyHelp> get _keys => <KeyHelp>[
    ('${cmdLabel('E')}  ${cmdLabel('S')}', tr.savePngKey),
    (cmdLabel('C'), tr.vkCopy),
    ('Esc  $backLabel', tr.backToViewer),
    (cmdLabel(','), tr.prefsTitle),
    (cmdLabel('/'), tr.keysThisList),
  ];

  @override
  Widget build(BuildContext context) {
    _dark = Theme.of(context).brightness == Brightness.dark;
    final t = Theme.of(context).textTheme;
    AppCommands.instance.register(this, {
      'back': () => Navigator.of(context).maybePop(),
      'shortcuts': () => showShortcutHelp(context, tr.statistics, _keys),
    });
    return CallbackShortcuts(
      bindings: {
        cmd(LogicalKeyboardKey.keyE): () => _saving ? null : _exportPng(),
        cmd(LogicalKeyboardKey.keyS): () => _saving ? null : _exportPng(),
        ...backKeys(() => Navigator.of(context).maybePop()),
        const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.of(context).maybePop(),
        cmd(LogicalKeyboardKey.slash): () => showShortcutHelp(context, tr.statistics, _keys),
      },
      child: MouseNavButtons(back: () => Navigator.of(context).maybePop(), forward: () {}, child: Focus(autofocus: true, child: Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        title: Text(tr.statsTitle(s.meta.owner ?? 'Google+')),
        actions: [
          if (allYears.length > 1 && range != null)
            SizedBox(
              width: 320,
              child: Row(
                children: [
                  Text('${range!.start.round()}'),
                  Expanded(
                    child: RangeSlider(
                      min: allYears.first.toDouble(),
                      max: allYears.last.toDouble(),
                      divisions: math.max(1, allYears.last - allYears.first),
                      values: range!,
                      onChanged: (v) => setState(() => range = v),
                      onChangeEnd: (_) => _refilter(),
                    ),
                  ),
                  Text('${range!.end.round()}'),
                ],
              ),
            ),
          const SizedBox(width: 12),
          // Both chips say what is counted, ticked when it is.
          Text(tr.countLabel),
          const SizedBox(width: 8),
          FilterChip(
            tooltip: tr.hiddenPostsTip,
            label: Text(tr.hiddenPosts),
            selected: includeHidden,
            onSelected: (v) {
              includeHidden = v;
              _refilter();
            },
          ),
          const SizedBox(width: 6),
          FilterChip(
            tooltip: tr.resharesTip,
            label: Text(tr.reshares),
            selected: !excludeReshares,
            onSelected: (v) {
              excludeReshares = !v;
              _refilter();
            },
          ),
          const SizedBox(width: 6),
          Tooltip(
            message: withKey(tr.savePngKey, cmdLabel('E')),
            child: TextButton.icon(
              onPressed: _saving ? null : _exportPng,
              icon: _saving ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.image_outlined),
              label: Text(tr.saveImage),
            ),
          ),
          const PreferencesButton(),
          const SizedBox(width: 12),
        ],
      ),
      body: st.posts == 0 && st.commentsElsewhere == 0
          ? Center(child: Text(tr.nothingInRange, style: t.titleMedium))
          : LayoutBuilder(
              builder: (context, c) {
                final cols = c.maxWidth > 1300 ? 3 : (c.maxWidth > 860 ? 2 : 1);
                final cards = _cards();
                // One scroll child (not a lazy list) so the whole page is laid
                // out and painted, and can be saved as one image. Text can be
                // selected and copied.
                return SelectionArea(
                  child: SingleChildScrollView(
                    controller: _scroll,
                    child: RepaintBoundary(
                      key: _content,
                      child: ColoredBox(
                        color: _bg,
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _kpis(),
                              const SizedBox(height: 16),
                              _timeline(),
                              const SizedBox(height: 16),
                              _grid(cards, cols),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
    ))),
    );
  }

  Widget _grid(List<Widget> cards, int cols) {
    final rows = <Widget>[];
    for (var i = 0; i < cards.length; i += cols) {
      rows.add(
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var k = 0; k < cols; k++) ...[
              if (k > 0) const SizedBox(width: 16),
              Expanded(
                child: i + k < cards.length ? cards[i + k] : const SizedBox(),
              ),
            ],
          ],
        ),
      );
      rows.add(const SizedBox(height: 16));
    }
    return Column(children: rows);
  }

  // ---------------------------------------------------------------------------

  Widget _kpis() {
    final resp = st.medianResponseMinutes;
    final busy = st.topDays(Metric.activity, n: 1);
    final month = st.busiestMonth;
    final tiles = <(String, String, String?)>[
      (
        tr.secPosts,
        _num(st.posts),
        st.first == null ? null : '${st.first!.year} – ${st.last!.year}',
      ),
      (
        tr.commentsReceived,
        _num(st.commentsReceived),
        st.posts == 0
            ? null
            : tr.perPost((st.commentsReceived / st.posts).toStringAsFixed(1)),
      ),
      (
        tr.plusOnesReceived,
        _num(st.plusOnesReceived),
        st.posts == 0
            ? null
            : tr.perPost((st.plusOnesReceived / st.posts).toStringAsFixed(1)),
      ),
      (tr.resharesReceived, _num(st.resharesReceived), null),
      (tr.myCommentsElsewhere, _num(st.commentsElsewhere), null),
      (tr.plusOnesGiven, _num(st.plusOnesGiven), null),
      (
        tr.photosVideosGifs,
        '${_num(st.photos)} · ${st.videos} · ${st.gifs}',
        null,
      ),
      (
        tr.charactersWritten,
        _num(st.characters),
        st.posts == 0 ? null : tr.perPost((st.characters / st.posts).round()),
      ),
      (tr.activeDays, _num(st.activeDays), null),
      (
        tr.longestStreak,
        st.longestStreak == null ? '–' : tr.nDays(st.longestStreak!.days),
        st.longestStreak == null
            ? null
            : '${_ymd(st.longestStreak!.start)} → ${_ymd(st.longestStreak!.end)}',
      ),
      (
        tr.longestSilence,
        st.longestGap == null ? '–' : tr.nDays(st.longestGap!.days),
        st.longestGap == null
            ? null
            : '${_ymd(st.longestGap!.start)} → ${_ymd(st.longestGap!.end)}',
      ),
      (
        tr.busiestDay,
        busy.isEmpty ? '–' : '${busy.first.value.value(Metric.activity)}',
        busy.isEmpty ? null : tr.postsAndCommentsOn(_ymd(busy.first.key)),
      ),
      (
        tr.busiestMonth,
        month == null ? '–' : tr.countPosts(month.value),
        month == null
            ? null
            : tr.monthYear(_mon(month.key.month), month.key.year),
      ),
      (tr.firstReplyAfter, resp == null ? '–' : _duration(resp), tr.median),
      (
        tr.secEvents,
        '${st.events}',
        st.rsvp.isEmpty
            ? null
            : st.rsvp.entries.map((e) => '${e.value} ${_rsvpLabel(e.key)}').join(' · '),
      ),
      (
        tr.checkinsPollsLinks,
        '${st.checkIns} · ${st.polls} · ${st.links}',
        null,
      ),
    ];
    // As many columns as fit at about 190 px, then widened so the tiles fill
    // the row edge to edge.
    return LayoutBuilder(builder: (context, c) {
      const gap = 12.0;
      final cols = math.max(1, ((c.maxWidth + gap) / (190 + gap)).floor());
      final tileW = (c.maxWidth - gap * (cols - 1)) / cols - 0.01;
      return Wrap(
      spacing: gap,
      runSpacing: gap,
      children: [
        for (final k in tiles)
          Container(
            width: tileW,
            height: 96,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: _cardBg,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  k.$1,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  strutStyle: const StrutStyle(fontSize: 12, height: 1.3, forceStrutHeight: true),
                  style: TextStyle(
                    fontSize: 12,
                    color: _muted,
                  ),
                ),
                const SizedBox(height: 4),
                // One line at any length: long values shrink instead of wrapping.
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    k.$2,
                    maxLines: 1,
                    strutStyle: const StrutStyle(fontSize: 22, height: 1.25, forceStrutHeight: true),
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (k.$3 != null)
                  Text(
                    k.$3!,
                    strutStyle: const StrutStyle(fontSize: 11, height: 1.3, forceStrutHeight: true),
                    style: TextStyle(
                      fontSize: 11,
                      color: _faint,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
      ],
    );
    });
  }

  String _duration(int minutes) {
    if (minutes < 60) return tr.minutes(minutes);
    if (minutes < 60 * 48) return tr.hoursDec((minutes / 60).toStringAsFixed(1));
    return tr.daysDec((minutes / 1440).toStringAsFixed(1));
  }

  Widget _card(
    String title,
    Widget child, {
    String? sub,
    List<Widget> actions = const [],
    double? height,
    bool actionsBelow = false,
  }) => Material(
    color: _cardBg,
    borderRadius: BorderRadius.circular(12),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (sub != null)
                      Text(
                        sub,
                        style: TextStyle(
                          fontSize: 12,
                          color: _faint,
                        ),
                      ),
                  ],
                ),
              ),
              // Few, short controls stay beside the title; others wrap below.
              if (actions.length <= 1 && !actionsBelow) ...actions,
            ],
          ),
          if (actions.length > 1 || (actionsBelow && actions.isNotEmpty)) ...[
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: actions),
          ],
          const SizedBox(height: 12),
          if (height != null) SizedBox(height: height, child: child) else child,
        ],
      ),
    ),
  );

  Widget _dd<T>(
    T value,
    List<T> values,
    String Function(T) label,
    ValueChanged<T> on,
  ) => DropdownButton<T>(
    value: value,
    isDense: true,
    underline: const SizedBox(),
    items: [
      for (final v in values)
        DropdownMenuItem(
          value: v,
          child: Text(label(v), style: const TextStyle(fontSize: 13)),
        ),
    ],
    onChanged: (v) => setState(() => on(v as T)),
  );

  // ---- timeline ---------------------------------------------------------------

  Widget _timeline() {
    final data = st.series(metric, grouping);
    final peaks = markPeaks
        ? st.findPeaks(metric, z: 2.5).map((p) => p.day).toList()
        : <DateTime>[];
    final events = markEvents
        ? s.scan.items
              .whereType<EventItem>()
              .where((e) => e.date != null)
              .map((e) => e.date!.wall)
              .toList()
        : <DateTime>[];
    int indexOf(DateTime d) {
      for (var i = data.length - 1; i >= 0; i--) {
        if (!d.isBefore(data[i].key)) return i;
      }
      return 0;
    }

    final peakIdx = peaks.map(indexOf).toSet();
    final eventIdx = events.map(indexOf).toSet();
    final maxY = data.isEmpty
        ? 1.0
        : data.map((e) => e.value).reduce(math.max).toDouble();
    String label(DateTime d) => switch (grouping) {
      Grouping.year => '${d.year}',
      Grouping.quarter => tr.quarterYear((d.month - 1) ~/ 3 + 1, d.year),
      Grouping.month => tr.monthYear(_mon(d.month), d.year),
      _ => _ymd(d),
    };
    final step = math.max(1, (data.length / 12).ceil());
    final titles = FlTitlesData(
      topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
      rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
      leftTitles: AxisTitles(
        sideTitles: SideTitles(
          showTitles: true,
          reservedSize: 40,
          getTitlesWidget: (v, m) => SideTitleWidget(
            meta: m,
            child: Text(_num(v), style: const TextStyle(fontSize: 10)),
          ),
        ),
      ),
      bottomTitles: AxisTitles(
        sideTitles: SideTitles(
          showTitles: true,
          reservedSize: 28,
          interval: 1,
          getTitlesWidget: (v, m) {
            final i = v.round();
            if (i < 0 || i >= data.length || i % step != 0)
              return const SizedBox();
            return SideTitleWidget(
              meta: m,
              child: Text(
                grouping == Grouping.year
                    ? '${data[i].key.year}'
                    : (grouping == Grouping.month &&
                              data[i].key.month != 1 &&
                              step > 1
                          ? ''
                          : label(data[i].key)),
                style: const TextStyle(fontSize: 10),
              ),
            );
          },
        ),
      ),
    );
    Widget chart;
    if (line) {
      chart = LineChart(
        LineChartData(
          minY: 0,
          maxY: maxY * 1.1 + 1,
          titlesData: titles,
          gridData: const FlGridData(drawVerticalLine: false),
          borderData: FlBorderData(show: false),
          extraLinesData: ExtraLinesData(
            verticalLines: [
              for (final i in eventIdx)
                VerticalLine(
                  x: i.toDouble(),
                  color: _palette[4].withValues(alpha: 0.35),
                  strokeWidth: 1,
                  dashArray: [3, 3],
                ),
            ],
          ),
          lineTouchData: LineTouchData(
            touchCallback: (e, r) {
              if (e is FlTapUpEvent && r?.lineBarSpots?.isNotEmpty == true)
                _jumpToPeriod(data[r!.lineBarSpots!.first.x.round()].key);
            },
            touchTooltipData: LineTouchTooltipData(
              getTooltipItems: (spots) => [
                for (final sp in spots)
                  LineTooltipItem(
                    '${label(data[sp.x.round()].key)}\n${sp.y.round()}',
                    const TextStyle(color: Colors.white, fontSize: 12),
                  ),
              ],
            ),
          ),
          lineBarsData: [
            LineChartBarData(
              spots: [
                for (var i = 0; i < data.length; i++)
                  FlSpot(i.toDouble(), data[i].value.toDouble()),
              ],
              isCurved: true,
              preventCurveOverShooting: true,
              color: _palette[0],
              barWidth: 2,
              dotData: FlDotData(
                show: true,
                checkToShowDot: (sp, _) => peakIdx.contains(sp.x.round()),
                getDotPainter: (_, _, _, _) => FlDotCirclePainter(
                  radius: 4,
                  color: _palette[3],
                  strokeWidth: 0,
                ),
              ),
              belowBarData: BarAreaData(
                show: true,
                color: _palette[0].withValues(alpha: 0.12),
              ),
            ),
          ],
        ),
      );
    } else {
      chart = BarChart(
        BarChartData(
          maxY: maxY * 1.1 + 1,
          titlesData: titles,
          gridData: const FlGridData(drawVerticalLine: false),
          borderData: FlBorderData(show: false),
          barTouchData: BarTouchData(
            touchCallback: (e, r) {
              if (e is FlTapUpEvent && r?.spot != null)
                _jumpToPeriod(data[r!.spot!.touchedBarGroupIndex].key);
            },
            touchTooltipData: BarTouchTooltipData(
              getTooltipItem: (g, gi, rod, ri) => BarTooltipItem(
                '${label(data[gi].key)}\n${rod.toY.round()}${peakIdx.contains(gi) ? tr.peakMark : ''}${eventIdx.contains(gi) ? tr.eventMark : ''}',
                const TextStyle(color: Colors.white, fontSize: 12),
              ),
            ),
          ),
          barGroups: [
            for (var i = 0; i < data.length; i++)
              BarChartGroupData(
                x: i,
                barRods: [
                  BarChartRodData(
                    toY: data[i].value.toDouble(),
                    width: math.max(1.5, math.min(18, 900 / data.length)),
                    color: peakIdx.contains(i)
                        ? _palette[3]
                        : (eventIdx.contains(i) ? _palette[4] : _palette[0]),
                    borderRadius: BorderRadius.circular(1.5),
                  ),
                ],
              ),
          ],
        ),
      );
    }
    return _card(
      tr.overTime,
      chart,
      sub:
          tr.clickBar,
      height: 280,
      actions: [
        _dd(metric, Metric.values, (m) => m.label, (v) => metric = v),
        const SizedBox(width: 12),
        _dd(grouping, Grouping.values, (g) => g.label, (v) => grouping = v),
        const SizedBox(width: 12),
        SegmentedButton<bool>(
          showSelectedIcon: false,
          style: const ButtonStyle(visualDensity: VisualDensity.compact),
          segments: [
            ButtonSegment(value: false, tooltip: tr.bars, icon: const Icon(Icons.bar_chart, size: 18)),
            ButtonSegment(value: true, tooltip: tr.line, icon: const Icon(Icons.show_chart, size: 18)),
          ],
          selected: {line},
          onSelectionChanged: (v) => setState(() => line = v.first),
        ),
        const SizedBox(width: 6),
        FilterChip(
          tooltip: tr.markPeaks,
          avatar: CircleAvatar(backgroundColor: _palette[3], radius: 5),
          showCheckmark: false,
          label: Text(tr.peaks),
          selected: markPeaks,
          onSelected: (v) => setState(() => markPeaks = v),
        ),
        const SizedBox(width: 6),
        FilterChip(
          tooltip: tr.markEvents,
          avatar: CircleAvatar(backgroundColor: _palette[4], radius: 5),
          showCheckmark: false,
          label: Text(tr.secEvents),
          selected: markEvents,
          onSelected: (v) => setState(() => markEvents = v),
        ),
      ],
    );
  }

  // ---- cards ------------------------------------------------------------------

  List<Widget> _cards() => [
    _peaks(),
    _busiestDays(),
    _heatmap(),
    _punchCard(),
    _weekdayHour(),
    _donut(tr.postTypes, st.types),
    _donut(tr.splitAudience, st.audiences),
    _stackedByYear(tr.postTypesByYear, st.typesByYear),
    _stackedByYear(tr.audienceByYear, st.audienceByYear, percent: true),
    _engagement(),
    _topPosts(),
    _people(),
    _peopleByYear(),
    _wordCloud(
      tr.wordsPhrases,
      st.wordCounts,
      sub: tr.wordsSub,
    ),
    _wordCloud(tr.hashtags, st.hashtags),
    _hbar(tr.sharedWebsites, ArchiveStats.top(st.domains, 15)),
    _writing(),
    _media(),
    _places(),
    _eventsCard(),
    _hbar(
      tr.secCircles,
      ArchiveStats.top(st.circleSizes, 15),
      sub: tr.peopleInCircle,
    ),
    _hbar(
      tr.secCommunities,
      ArchiveStats.top(st.communitySizes, 15),
      sub: tr.membersModsOwners,
    ),
  ];

  Widget _peaks() {
    final peaks = st.findPeaks(peakMetric);
    return _card(
      tr.peakDays,
      peaks.isEmpty
          ? Text(tr.noDayStandsOut)
          : Column(
              children: [
                for (final p in peaks.take(12))
                  ExpansionTile(
                    dense: true,
                    tilePadding: EdgeInsets.zero,
                    leading: CircleAvatar(
                      radius: 16,
                      backgroundColor: _palette[3].withValues(alpha: 0.12),
                      child: Text(
                        '${p.value}',
                        style: TextStyle(
                          fontSize: 12,
                          color: _palette[3],
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    title: Text(
                      '${_wd(p.day.weekday - 1)} ${_ymd(p.day)}',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    subtitle: Text(
                      '${p.usual > 0 ? tr.aboutXUsual((p.value / p.usual).round()) : tr.nPostsAndComments(p.value)} · ${p.topWords.join('  ')}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12),
                    ),
                    children: [
                      for (final it in p.items.take(30))
                        ListTile(
                          dense: true,
                          visualDensity: VisualDensity.compact,
                          title: Text(
                            it.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(it.type),
                          onTap: it.section == Section.activity
                              ? null
                              : () => _jump(it),
                        ),
                    ],
                  ),
              ],
            ),
      sub: tr.peakDaysSub,
      actions: [
        _dd(peakMetric, Metric.values, (m) => m.label, (v) => peakMetric = v),
      ],
    );
  }

  Widget _busiestDays() {
    final days = st.topDays(metric, n: 12);
    final maxV = days.isEmpty ? 1 : days.first.value.value(metric);
    return _card(
      tr.busiestDays,
      Column(
        children: [
          for (final d in days)
            InkWell(
              onTap: d.value.items.whereType<PostItem>().isEmpty
                  ? null
                  : () => _jump(d.value.items.whereType<PostItem>().first),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    SizedBox(
                      width: 120,
                      child: Text(
                        '${_wd(d.key.weekday - 1)} ${_ymd(d.key)}',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                    Expanded(
                      child: _bar(d.value.value(metric) / maxV, _palette[0]),
                    ),
                    SizedBox(
                      width: 44,
                      child: Text(
                        '${d.value.value(metric)}',
                        textAlign: TextAlign.right,
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
      sub: metric.label,
    );
  }

  Widget _bar(double f, Color c) => LayoutBuilder(
    builder: (_, cs) => Align(
      alignment: Alignment.centerLeft,
      child: Container(
        height: 12,
        width: math.max(2, cs.maxWidth * f.clamp(0, 1)),
        decoration: BoxDecoration(
          color: c,
          borderRadius: BorderRadius.circular(3),
        ),
      ),
    ),
  );

  Widget _heatmap() {
    final years = st.years;
    if (years.isEmpty || heatYear == null)
      return _card(tr.calendar, Text(tr.noDates));
    final y = years.contains(heatYear) ? heatYear! : years.last;
    final start = DateTime.utc(y, 1, 1);
    final values = <int, int>{};
    var maxV = 1;
    for (var d = 0; d < 366; d++) {
      final day = start.add(Duration(days: d));
      if (day.year != y) break;
      final v = st.days[day]?.value(metric) ?? 0;
      values[d] = v;
      maxV = math.max(maxV, v);
    }
    return _card(
      tr.calendar,
      LayoutBuilder(
        builder: (_, c) {
          final cell = math.min(14.0, (c.maxWidth - 30) / 54);
          return GestureDetector(
            onTapUp: (e) {
              final col = ((e.localPosition.dx - 30) / cell).floor();
              final row = (e.localPosition.dy / cell).floor();
              final off = start.weekday - 1;
              final d = col * 7 + row - off;
              final day = start.add(Duration(days: d));
              final ds = st.days[day];
              final post = ds?.items.whereType<PostItem>().firstOrNull;
              if (post != null) _jump(post);
            },
            child: CustomPaint(
              size: Size(c.maxWidth, cell * 7 + 18),
              painter: _HeatPainter(start, values, maxV, cell),
            ),
          );
        },
      ),
      sub: tr.perDayClick(metric.label),
      actions: [_dd(y, years, (v) => '$v', (v) => heatYear = v)],
    );
  }

  Widget _punchCard() {
    final grid = punchElsewhere ? st.punchElsewhere : st.punch;
    final maxV = grid.expand((r) => r).fold<int>(1, (a, b) => math.max(a, b));
    return _card(
      tr.whenYouPost,
      LayoutBuilder(
        builder: (_, c) {
          final cell = (c.maxWidth - 36) / 24;
          return Column(
            children: [
              for (var d = 0; d < 7; d++)
                SizedBox(
                  height: math.min(cell, 22),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 36,
                        child: Text(
                          _wd(d),
                          style: const TextStyle(fontSize: 11),
                        ),
                      ),
                      for (var h = 0; h < 24; h++)
                        SizedBox(
                          width: cell,
                          child: Center(
                            child: Tooltip(
                              message:
                                  '${_wd(d)} ${h.toString().padLeft(2, '0')}:00 · ${grid[d][h]}',
                              child: Container(
                                width: math.max(
                                  2,
                                  math.min(cell, 20) *
                                      math.sqrt(grid[d][h] / maxV),
                                ),
                                height: math.max(
                                  2,
                                  math.min(cell, 20) *
                                      math.sqrt(grid[d][h] / maxV),
                                ),
                                decoration: BoxDecoration(
                                  color: grid[d][h] == 0
                                      ? _line
                                      : _palette[0],
                                  shape: BoxShape.circle,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              Row(
                children: [
                  const SizedBox(width: 36),
                  for (var h = 0; h < 24; h++)
                    SizedBox(
                      width: cell,
                      child: Text(
                        h % 3 == 0 ? '$h' : '',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 10),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
      actionsBelow: true,
      sub: tr.weekdayHourSub,
      actions: [
        SegmentedButton<bool>(
          showSelectedIcon: false,
          style: const ButtonStyle(visualDensity: VisualDensity.compact),
          segments: [
            ButtonSegment(value: false, label: Text(tr.secPosts)),
            ButtonSegment(value: true, label: Text(tr.commentsElsewhere)),
          ],
          selected: {punchElsewhere},
          onSelectionChanged: (v) => setState(() => punchElsewhere = v.first),
        ),
      ],
    );
  }

  Widget _weekdayHour() {
    final byDay = List.generate(7, (d) => st.punch[d].fold(0, (a, b) => a + b));
    final byHour = List.generate(
      24,
      (h) => List.generate(7, (d) => st.punch[d][h]).fold(0, (a, b) => a + b),
    );
    Widget bars(List<int> v, List<String> labels) => BarChart(
      BarChartData(
        gridData: const FlGridData(show: false),
        borderData: FlBorderData(show: false),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          rightTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          leftTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              interval: 1,
              getTitlesWidget: (x, m) => SideTitleWidget(
                meta: m,
                child: Text(
                  labels[x.round()],
                  style: const TextStyle(fontSize: 10),
                ),
              ),
            ),
          ),
        ),
        barGroups: [
          for (var i = 0; i < v.length; i++)
            BarChartGroupData(
              x: i,
              barRods: [
                BarChartRodData(
                  toY: v[i].toDouble(),
                  color: _palette[1],
                  width: v.length > 10 ? 8 : 18,
                  borderRadius: BorderRadius.circular(2),
                ),
              ],
            ),
        ],
      ),
    );
    return _card(
      tr.weekdaysHours,
      Column(
        children: [
          SizedBox(height: 130, child: bars(byDay, tr.weekdaysShort.split(','))),
          const SizedBox(height: 16),
          SizedBox(
            height: 130,
            child: bars(byHour, [
              for (var h = 0; h < 24; h++) h % 3 == 0 ? '$h' : '',
            ]),
          ),
        ],
      ),
      sub: tr.weekdaysHoursSub,
    );
  }

  Widget _donut(String title, Map<String, int> m) {
    final top = ArchiveStats.top(m, 8);
    final rest =
        m.values.fold<int>(0, (a, b) => a + b) -
        top.fold<int>(0, (a, b) => a + b.value);
    if (rest > 0) top.add(Count(tr.other, rest));
    final total = top.fold<int>(0, (a, b) => a + b.value);
    return _card(
      title,
      Row(
        children: [
          SizedBox(
            width: 170,
            height: 170,
            child: PieChart(
              PieChartData(
                sectionsSpace: 1,
                centerSpaceRadius: 46,
                sections: [
                  for (var i = 0; i < top.length; i++)
                    PieChartSectionData(
                      value: top[i].value.toDouble(),
                      color: _palette[i % _palette.length],
                      radius: 34,
                      showTitle: false,
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = 0; i < top.length; i++)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      children: [
                        Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(
                            color: _palette[i % _palette.length],
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _show(top[i].key),
                            style: const TextStyle(fontSize: 12),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        Text(
                          '${top[i].value}  ${(100 * top[i].value / math.max(1, total)).round()}%',
                          style: TextStyle(
                            fontSize: 12,
                            color: _muted,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _stackedByYear(
    String title,
    Map<int, Map<String, int>> data, {
    bool percent = false,
  }) {
    final years = data.keys.toList()..sort();
    final totals = <String, int>{};
    for (final m in data.values) {
      m.forEach((k, v) => totals[k] = (totals[k] ?? 0) + v);
    }
    final keys = ArchiveStats.top(totals, 7).map((c) => c.key).toList();
    Color colorOf(String k) => keys.contains(k)
        ? _palette[keys.indexOf(k) % _palette.length]
        : _palette[8];
    return _card(
      title,
      Column(
        children: [
          SizedBox(
            height: 220,
            child: BarChart(
              BarChartData(
                gridData: const FlGridData(drawVerticalLine: false),
                borderData: FlBorderData(show: false),
                maxY: percent ? 100 : null,
                titlesData: FlTitlesData(
                  topTitles: const AxisTitles(
                    sideTitles: SideTitles(showTitles: false),
                  ),
                  rightTitles: const AxisTitles(
                    sideTitles: SideTitles(showTitles: false),
                  ),
                  leftTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 42,
                      getTitlesWidget: (v, m) => SideTitleWidget(
                        meta: m,
                        child: Text(
                          percent ? '${v.round()}%' : _num(v),
                          style: const TextStyle(fontSize: 10),
                        ),
                      ),
                    ),
                  ),
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      interval: 1,
                      getTitlesWidget: (x, m) => SideTitleWidget(
                        meta: m,
                        child: Text(
                          '${years[x.round()]}'.substring(2),
                          style: const TextStyle(fontSize: 10),
                        ),
                      ),
                    ),
                  ),
                ),
                barGroups: [
                  for (var i = 0; i < years.length; i++)
                    () {
                      final m = data[years[i]]!;
                      final total = m.values.fold(0, (a, b) => a + b);
                      var y = 0.0;
                      final stack = <BarChartRodStackItem>[];
                      final entries = m.entries.toList()
                        ..sort(
                          (a, b) => keys
                              .indexOf(a.key)
                              .compareTo(keys.indexOf(b.key)),
                        );
                      for (final e in entries) {
                        final v = percent
                            ? 100 * e.value / math.max(1, total)
                            : e.value.toDouble();
                        stack.add(
                          BarChartRodStackItem(y, y + v, colorOf(e.key)),
                        );
                        y += v;
                      }
                      return BarChartGroupData(
                        x: i,
                        barRods: [
                          BarChartRodData(
                            toY: y,
                            rodStackItems: stack,
                            width: 18,
                            borderRadius: BorderRadius.circular(2),
                            color: Colors.transparent,
                          ),
                        ],
                      );
                    }(),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              for (final k in keys)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(width: 10, height: 10, color: colorOf(k)),
                    const SizedBox(width: 4),
                    Text(_show(k), style: const TextStyle(fontSize: 11)),
                  ],
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _engagement() {
    final e = st.engagementByMonth();
    if (e.isEmpty) return _card(tr.engagement, Text(tr.noPosts));
    return _card(
      tr.engagementPerPost,
      LineChart(
        LineChartData(
          gridData: const FlGridData(drawVerticalLine: false),
          borderData: FlBorderData(show: false),
          titlesData: FlTitlesData(
            topTitles: const AxisTitles(
              sideTitles: SideTitles(showTitles: false),
            ),
            rightTitles: const AxisTitles(
              sideTitles: SideTitles(showTitles: false),
            ),
            leftTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 30,
                getTitlesWidget: (v, m) => SideTitleWidget(
                  meta: m,
                  child: Text(
                    v.toStringAsFixed(0),
                    style: const TextStyle(fontSize: 10),
                  ),
                ),
              ),
            ),
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                interval: 1,
                getTitlesWidget: (x, m) {
                  final i = x.round();
                  if (i < 0 || i >= e.length || e[i].$1.month != 1)
                    return const SizedBox();
                  return SideTitleWidget(
                    meta: m,
                    child: Text(
                      '${e[i].$1.year}',
                      style: const TextStyle(fontSize: 10),
                    ),
                  );
                },
              ),
            ),
          ),
          lineBarsData: [
            LineChartBarData(
              spots: [
                for (var i = 0; i < e.length; i++)
                  FlSpot(i.toDouble(), e[i].$2),
              ],
              color: _palette[0],
              isCurved: true,
              preventCurveOverShooting: true,
              dotData: const FlDotData(show: false),
              barWidth: 2,
            ),
            LineChartBarData(
              spots: [
                for (var i = 0; i < e.length; i++)
                  FlSpot(i.toDouble(), e[i].$3),
              ],
              color: _palette[1],
              isCurved: true,
              preventCurveOverShooting: true,
              dotData: const FlDotData(show: false),
              barWidth: 2,
            ),
          ],
        ),
      ),
      sub: tr.engagementSub,
      height: 220,
    );
  }

  Widget _topPosts() {
    final lists = [st.topByPlusOnes, st.topByComments, st.topByReshares];
    final value = [
      (PostItem p) => p.plusOners.length,
      (PostItem p) => p.comments.length,
      (PostItem p) => p.resharers.length,
    ];
    final l = lists[topTab];
    return _card(
      tr.topPosts,
      Column(
        children: [
          for (final p in l.take(10))
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: SizedBox(
                width: 40,
                child: Text(
                  '${value[topTab](p)}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 15,
                  ),
                ),
              ),
              title: Text(
                p.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(p.date == null ? '' : _ymd(p.date!.wall)),
              onTap: () => _jump(p),
            ),
        ],
      ),
      actionsBelow: true,
      actions: [
        SegmentedButton<int>(
          showSelectedIcon: false,
          style: const ButtonStyle(visualDensity: VisualDensity.compact),
          segments: [
            ButtonSegment(value: 0, label: Text(tr.plusOnesTab)),
            ButtonSegment(value: 1, label: Text(tr.comments)),
            ButtonSegment(value: 2, label: Text(tr.reshares)),
          ],
          selected: {topTab},
          onSelectionChanged: (v) => setState(() => topTab = v.first),
        ),
      ],
    );
  }

  Widget _people() {
    final sets = [
      st.commenters,
      st.plusOners,
      st.resharers,
      st.mentioned,
      st.commentedOn,
    ];
    final names = [
      tr.pCommented,
      tr.pPlusOned,
      tr.pReshared,
      tr.pMentioned,
      tr.pCommentedOn,
    ];
    return _card(
      tr.people,
      _hbarBody(ArchiveStats.top(sets[peopleTab], 15)),
      sub: [
        tr.pCommentedSub,
        tr.pPlusOnedSub,
        tr.pResharedSub,
        tr.pMentionedSub,
        tr.pCommentedOnSub,
      ][peopleTab],
      actions: [
        _dd(peopleTab, [0, 1, 2, 3, 4], (i) => names[i], (v) => peopleTab = v),
      ],
    );
  }

  Widget _peopleByYear() {
    final totals = <String, int>{};
    for (final m in st.peopleByYear.values) {
      m.forEach((k, v) => totals[k] = (totals[k] ?? 0) + v);
    }
    final top = ArchiveStats.top(totals, 12).map((c) => c.key).toList();
    final years = st.peopleByYear.keys.toList()..sort();
    var maxV = 1;
    for (final y in years) {
      for (final p in top) {
        maxV = math.max(maxV, st.peopleByYear[y]![p] ?? 0);
      }
    }
    return _card(
      tr.peopleOverYears,
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const SizedBox(width: 140),
                for (final y in years)
                  SizedBox(
                    width: 36,
                    child: Text(
                      '$y'.substring(2),
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 11),
                    ),
                  ),
              ],
            ),
            for (final p in top)
              Row(
                children: [
                  SizedBox(
                    width: 140,
                    child: Text(
                      p,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                  for (final y in years)
                    Tooltip(
                      message: '$p · $y · ${st.peopleByYear[y]![p] ?? 0}',
                      child: Container(
                        width: 32,
                        height: 20,
                        margin: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          color: _palette[2].withValues(
                            alpha:
                                0.08 +
                                0.92 * ((st.peopleByYear[y]![p] ?? 0) / maxV),
                          ),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
      sub: tr.peopleOverYearsSub,
    );
  }

  Widget _hbarBody(List<Count> l) {
    if (l.isEmpty) return Text(tr.nothingHere);
    final maxV = l.first.value;
    return Column(
      children: [
        for (final c in l)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              children: [
                SizedBox(
                  width: 150,
                  child: Text(
                    c.key,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
                Expanded(child: _bar(c.value / maxV, _palette[2])),
                SizedBox(
                  width: 48,
                  child: Text(
                    _num(c.value),
                    textAlign: TextAlign.right,
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _hbar(String title, List<Count> l, {String? sub}) =>
      _card(title, _hbarBody(l), sub: sub);

  Widget _wordCloud(String title, Map<String, int> m, {String? sub}) {
    final top = ArchiveStats.top(m, 60);
    if (top.isEmpty) return _card(title, Text(tr.nothingHere), sub: sub);
    final maxV = top.first.value, minV = top.last.value;
    final shuffled = List.of(top)
      ..sort((a, b) => a.key.hashCode.compareTo(b.key.hashCode));
    return _card(
      title,
      Wrap(
        spacing: 10,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final c in shuffled)
            Tooltip(
              message: '${c.value}',
              child: Text(
                c.key,
                style: TextStyle(
                  fontSize:
                      11 +
                      17 *
                          (maxV == minV
                              ? 0.5
                              : (c.value - minV) / (maxV - minV)),
                  color: _palette[c.key.hashCode.abs() % 6],
                  fontWeight: c.value > (maxV + minV) / 2
                      ? FontWeight.w700
                      : FontWeight.w500,
                ),
              ),
            ),
        ],
      ),
      sub: sub,
    );
  }

  Widget _writing() {
    final years = st.charsByYear.keys.toList()..sort();
    const labels = [
      '<50',
      '50',
      '100',
      '150',
      '200',
      '250',
      '300',
      '350',
      '400',
      '450',
      '500+',
      '2000+',
    ];
    return _card(
      tr.writing,
      Column(
        children: [
          SizedBox(
            height: 150,
            child: BarChart(
              BarChartData(
                gridData: const FlGridData(drawVerticalLine: false),
                borderData: FlBorderData(show: false),
                titlesData: FlTitlesData(
                  topTitles: const AxisTitles(
                    sideTitles: SideTitles(showTitles: false),
                  ),
                  rightTitles: const AxisTitles(
                    sideTitles: SideTitles(showTitles: false),
                  ),
                  leftTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 42,
                      getTitlesWidget: (v, m) => SideTitleWidget(
                        meta: m,
                        child: Text(
                          _num(v),
                          style: const TextStyle(fontSize: 10),
                        ),
                      ),
                    ),
                  ),
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      interval: 1,
                      getTitlesWidget: (x, m) => SideTitleWidget(
                        meta: m,
                        child: Text(
                          '${years[x.round()]}'.substring(2),
                          style: const TextStyle(fontSize: 10),
                        ),
                      ),
                    ),
                  ),
                ),
                barGroups: [
                  for (var i = 0; i < years.length; i++)
                    BarChartGroupData(
                      x: i,
                      barRods: [
                        BarChartRodData(
                          toY:
                              st.charsByYear[years[i]]![0] /
                              math.max(1, st.charsByYear[years[i]]![1]),
                          color: _palette[4],
                          width: 16,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            tr.avgCharsByYear,
            style: TextStyle(fontSize: 11, color: _faint),
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 130,
            child: BarChart(
              BarChartData(
                gridData: const FlGridData(show: false),
                borderData: FlBorderData(show: false),
                titlesData: FlTitlesData(
                  topTitles: const AxisTitles(
                    sideTitles: SideTitles(showTitles: false),
                  ),
                  rightTitles: const AxisTitles(
                    sideTitles: SideTitles(showTitles: false),
                  ),
                  leftTitles: const AxisTitles(
                    sideTitles: SideTitles(showTitles: false),
                  ),
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      interval: 1,
                      getTitlesWidget: (x, m) => SideTitleWidget(
                        meta: m,
                        child: Text(
                          labels[x.round()],
                          style: const TextStyle(fontSize: 9),
                        ),
                      ),
                    ),
                  ),
                ),
                barGroups: [
                  for (var i = 0; i < 12; i++)
                    BarChartGroupData(
                      x: i,
                      barRods: [
                        BarChartRodData(
                          toY: st.lengthHistogram[i].toDouble(),
                          color: _palette[5],
                          width: 14,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            tr.postLengths,
            style: TextStyle(fontSize: 11, color: _faint),
          ),
        ],
      ),
      sub: tr.charsWords(_num(st.characters), _num(st.words)),
    );
  }

  Widget _media() {
    final years = st.mediaByYear.keys.toList()..sort();
    return _card(
      tr.photosAndVideos,
      SizedBox(
        height: 220,
        child: BarChart(
          BarChartData(
            gridData: const FlGridData(drawVerticalLine: false),
            borderData: FlBorderData(show: false),
            titlesData: FlTitlesData(
              topTitles: const AxisTitles(
                sideTitles: SideTitles(showTitles: false),
              ),
              rightTitles: const AxisTitles(
                sideTitles: SideTitles(showTitles: false),
              ),
              leftTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  reservedSize: 42,
                  getTitlesWidget: (v, m) => SideTitleWidget(
                    meta: m,
                    child: Text(_num(v), style: const TextStyle(fontSize: 10)),
                  ),
                ),
              ),
              bottomTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  interval: 1,
                  getTitlesWidget: (x, m) => SideTitleWidget(
                    meta: m,
                    child: Text(
                      '${years[x.round()]}'.substring(2),
                      style: const TextStyle(fontSize: 10),
                    ),
                  ),
                ),
              ),
            ),
            barGroups: [
              for (var i = 0; i < years.length; i++)
                () {
                  final v = st.mediaByYear[years[i]]!;
                  return BarChartGroupData(
                    x: i,
                    barRods: [
                      BarChartRodData(
                        toY: (v[0] + v[1] + v[2]).toDouble(),
                        width: 18,
                        color: Colors.transparent,
                        borderRadius: BorderRadius.circular(2),
                        rodStackItems: [
                          BarChartRodStackItem(0, v[0].toDouble(), _palette[0]),
                          BarChartRodStackItem(
                            v[0].toDouble(),
                            (v[0] + v[1]).toDouble(),
                            _palette[3],
                          ),
                          BarChartRodStackItem(
                            (v[0] + v[1]).toDouble(),
                            (v[0] + v[1] + v[2]).toDouble(),
                            _palette[6],
                          ),
                        ],
                      ),
                    ],
                  );
                }(),
            ],
          ),
        ),
      ),
      sub: tr.photosSub,
    );
  }

  Widget _places() {
    final pl = st.places.values.toList()..sort((a, b) => b.count - a.count);
    if (pl.isEmpty)
      return _card(tr.places, Text(tr.noCheckins));
    return _card(
      tr.places,
      Column(
        children: [
          SizedBox(
            height: 200,
            child: ScatterChart(
              ScatterChartData(
                minX: -180,
                maxX: 180,
                minY: -60,
                maxY: 80,
                borderData: FlBorderData(
                  show: true,
                  border: Border.all(color: _line),
                ),
                gridData: FlGridData(
                  show: true,
                  horizontalInterval: 30,
                  verticalInterval: 30,
                  getDrawingHorizontalLine: (_) =>
                      FlLine(color: _line, strokeWidth: 1),
                  getDrawingVerticalLine: (_) =>
                      FlLine(color: _line, strokeWidth: 1),
                ),
                titlesData: const FlTitlesData(show: false),
                scatterTouchData: ScatterTouchData(
                  touchTooltipData: ScatterTouchTooltipData(
                    getTooltipItems: (sp) {
                      final p = pl.firstWhere(
                        (x) => x.lng == sp.x && x.lat == sp.y,
                        orElse: () => pl.first,
                      );
                      return ScatterTooltipItem(
                        '${p.name} · ${p.count}',
                        textStyle: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                        ),
                      );
                    },
                  ),
                ),
                scatterSpots: [
                  for (final p in pl)
                    ScatterSpot(
                      p.lng,
                      p.lat,
                      dotPainter: FlDotCirclePainter(
                        radius: 3 + 2 * math.sqrt(p.count.toDouble()),
                        color: _palette[3].withValues(alpha: 0.7),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          for (final p in pl.take(8))
            Row(
              children: [
                const Icon(Icons.place_outlined, size: 14),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    p.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
                Text('${p.count}', style: const TextStyle(fontSize: 12)),
              ],
            ),
        ],
      ),
      sub: tr.checkinsSub,
    );
  }

  Widget _eventsCard() {
    final years = st.eventsByYear.keys.toList()..sort();
    return _card(
      tr.secEvents,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (years.isNotEmpty)
            SizedBox(
              height: 150,
              child: BarChart(
                BarChartData(
                  gridData: const FlGridData(drawVerticalLine: false),
                  borderData: FlBorderData(show: false),
                  titlesData: FlTitlesData(
                    topTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false),
                    ),
                    rightTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false),
                    ),
                    leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 28,
                        getTitlesWidget: (v, m) => SideTitleWidget(
                          meta: m,
                          child: Text(
                            v.round().toString(),
                            style: const TextStyle(fontSize: 10),
                          ),
                        ),
                      ),
                    ),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        interval: 1,
                        getTitlesWidget: (x, m) => SideTitleWidget(
                          meta: m,
                          child: Text(
                            '${years[x.round()]}',
                            style: const TextStyle(fontSize: 10),
                          ),
                        ),
                      ),
                    ),
                  ),
                  barGroups: [
                    for (var i = 0; i < years.length; i++)
                      BarChartGroupData(
                        x: i,
                        barRods: [
                          BarChartRodData(
                            toY: st.eventsByYear[years[i]]!.toDouble(),
                            color: _palette[4],
                            width: 18,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            children: [
              for (final e in st.rsvp.entries)
                Chip(
                  label: Text('${_rsvpLabel(e.key)}: ${e.value}'),
                  visualDensity: VisualDensity.compact,
                ),
            ],
          ),
        ],
      ),
      sub: tr.eventsSub,
    );
  }
}

class _HeatPainter extends CustomPainter {
  _HeatPainter(this.start, this.values, this.maxV, this.cell) : dark = _dark;
  final bool dark;
  final DateTime start;
  final Map<int, int> values;
  final int maxV;
  final double cell;

  @override
  void paint(Canvas canvas, Size size) {
    final off = start.weekday - 1;
    final p = Paint();
    final labels = [for (var d = 0; d < 7; d++) d.isEven ? _wd(d) : ''];
    for (var r = 0; r < 7; r++) {
      if (labels[r].isEmpty) continue;
      final tp = TextPainter(
        text: TextSpan(
          text: labels[r],
          style: TextStyle(fontSize: 9, color: _faint),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(0, r * cell + (cell - tp.height) / 2));
    }
    var lastMonth = 0;
    for (final e in values.entries) {
      final idx = e.key + off;
      final col = idx ~/ 7, row = idx % 7;
      final f = e.value == 0 ? 0.0 : 0.2 + 0.8 * math.sqrt(e.value / maxV);
      p.color = e.value == 0
          ? _line
          : Color.lerp(_heatLow, _heatHigh, f)!;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(
            30 + col * cell + 1,
            row * cell + 1,
            cell - 2,
            cell - 2,
          ),
          const Radius.circular(2),
        ),
        p,
      );
      final day = start.add(Duration(days: e.key));
      if (day.month != lastMonth && row == 0) {
        lastMonth = day.month;
        final tp = TextPainter(
          text: TextSpan(
            text: _mon(day.month),
            style: TextStyle(fontSize: 9, color: _faint),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(30 + col * cell, 7 * cell + 4));
      }
    }
  }

  @override
  bool shouldRepaint(_HeatPainter old) =>
      old.values != values || old.cell != cell || old.dark != dark;
}
