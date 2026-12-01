import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../app/session.dart';
import '../core/model.dart';
import 'blocks.dart';
import 'media_tiles.dart';
import 'paginator.dart';
import 'style.dart';

/// One page at its natural size (595 × 842 points); the viewer scales it.
class PageSheet extends StatefulWidget {
  const PageSheet({super.key, required this.session, required this.page, required this.index, required this.total, required this.onOpenMedia, required this.onFind});
  final ArchiveSession session;
  final VPage page;
  final int index;
  final int total;
  final void Function(Media m, List<Media> siblings) onOpenMedia;

  /// Opens the search screen: (text, by person).
  final void Function(String text, bool person) onFind;

  @override
  State<PageSheet> createState() => _PageSheetState();
}

class _PageSheetState extends State<PageSheet> implements ViewerScope {
  final _recognizers = <TapGestureRecognizer>[];

  @override
  VStyle get style => widget.session.style;

  @override
  double get zoom => widget.session.zoom;

  @override
  String diskPath(String archivePath) => widget.session.media.pathOf(archivePath);

  @override
  GestureRecognizer link(String url) {
    final r = TapGestureRecognizer()..onTap = () => openUrl(url);
    _recognizers.add(r);
    return r;
  }

  @override
  void openMedia(Media m, List<Media> siblings) => widget.onOpenMedia(m, siblings);

  @override
  bool isHidden(String itemId) => widget.session.isHidden(itemId);

  @override
  void toggleHidden(String itemId) {
    final s = widget.session;
    final hiding = !s.isHidden(itemId);
    s.toggleHidden(itemId);
    if (!hiding) return;
    // Hiding can make a post vanish (when hidden posts are left out): say so,
    // and offer the way back.
    final m = ScaffoldMessenger.of(context);
    m.hideCurrentSnackBar();
    m.showSnackBar(SnackBar(
      content: Text(s.showHidden ? 'Post hidden: it shows as a slim bar and is left out of printing and export.' : 'Post hidden: it is left out of the viewer, printing and export.'),
      duration: const Duration(seconds: 6),
      action: SnackBarAction(label: 'Undo', onPressed: () => s.toggleHidden(itemId)),
    ));
  }

  @override
  void toggleFold(String itemId) => widget.session.toggleFold(itemId);

  @override
  bool isDeleted(String archivePath) => widget.session.isDeleted(archivePath);

  @override
  GestureRecognizer tap(VoidCallback f) {
    final r = TapGestureRecognizer()..onTap = f;
    _recognizers.add(r);
    return r;
  }

  @override
  void findPerson(String name) => widget.onFind(name, true);

  @override
  void findText(String text) => widget.onFind(text, false);

  void _clear() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  @override
  void dispose() {
    _clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _clear();
    final st = style;
    final s = widget.session;
    final header = [if (s.meta.owner != null) s.meta.owner!, s.doc?.title ?? '', if (widget.page.label.isNotEmpty && widget.page.label != s.doc?.title) widget.page.label].join('  ·  ');
    final children = <Widget>[
      Positioned(left: VStyle.margin, right: VStyle.margin, top: 30, child: Text(header, style: st.tiny, maxLines: 1, overflow: TextOverflow.ellipsis)),
      Positioned(right: VStyle.margin, bottom: 26, child: Text('${widget.index + 1} / ${widget.total}', style: st.tiny)),
    ];
    for (final pc in widget.page.pieces) {
      final b = pc.block;
      if (b is VGap && !b.quote) continue;
      final left = VStyle.margin + b.indent;
      final top = VStyle.top + pc.y;
      final width = st.contentW - b.indent;
      if (b.quote) {
        children.add(Positioned(left: left - 14, top: top, width: 2.5, height: pc.h, child: const ColoredBox(color: VStyle.quote)));
      }
      if (b is VGap) continue;
      Widget child;
      if (b is VText) {
        child = ClipRect(
          child: OverflowBox(
            alignment: Alignment.topLeft,
            minHeight: 0,
            maxHeight: double.infinity,
            child: Transform.translate(
              offset: Offset(0, -pc.offset),
              child: SizedBox(
                width: b.width,
                // Text.rich (not RichText) so the SelectionArea around the
                // pages can select and copy it.
                child: Text.rich(
                  b.span(this),
                  textScaler: TextScaler.noScaling,
                  maxLines: b.maxLines,
                  overflow: b.maxLines == null ? TextOverflow.clip : TextOverflow.ellipsis,
                ),
              ),
            ),
          ),
        );
        children.add(Positioned(left: left, top: top, width: b.width, height: pc.h, child: child));
      } else if (b is VBox) {
        children.add(Positioned(left: left, top: top, width: width, height: pc.h, child: b.build(this)));
      }
    }
    return MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.noScaling),
      child: DefaultTextStyle(
        style: st.body,
        child: Container(
          width: VStyle.pageW,
          height: VStyle.pageH,
          color: Colors.white,
          child: Stack(clipBehavior: Clip.hardEdge, children: children),
        ),
      ),
    );
  }
}
