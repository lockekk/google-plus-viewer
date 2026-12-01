// Widgets placed on viewer pages: photos (GIFs animate), videos and audio
// that play in place, link cards, post headers.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:media_kit_video/media_kit_video.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/model.dart';
import 'blocks.dart';
import 'style.dart';

Future<void> openUrl(String url) async {
  final u = Uri.tryParse(url);
  if (u != null) await launchUrl(u);
}

class Avatar extends StatelessWidget {
  const Avatar({super.key, required this.name, required this.size});
  final String name;
  final double size;
  @override
  Widget build(BuildContext context) {
    final t = name.trim();
    final initial = t.isEmpty ? '?' : String.fromCharCode(t.runes.first).toUpperCase();
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: Color(VStyle.avatars[name.hashCode.abs() % VStyle.avatars.length]), shape: BoxShape.circle),
      child: Text(initial, style: TextStyle(color: Colors.white, fontSize: size * 0.46, fontWeight: FontWeight.w700, height: 1)),
    );
  }
}

class Chip2 extends StatelessWidget {
  const Chip2(this.text, this.style, {super.key});
  final String text;
  final VStyle style;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(color: VStyle.accentSoft, borderRadius: BorderRadius.circular(8)),
        child: Text(text, style: style.tiny.copyWith(color: VStyle.accent, height: 1.2)),
      );
}

class PostHeader extends StatefulWidget {
  const PostHeader({super.key, required this.author, required this.meta, this.chip, this.url, required this.scope, this.hideId, this.onAuthor});
  final String author;
  final VoidCallback? onAuthor;
  final String meta;
  final String? chip;
  final String? url;
  final ViewerScope scope;
  final String? hideId;

  @override
  State<PostHeader> createState() => _PostHeaderState();
}

class _PostHeaderState extends State<PostHeader> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final author = w.author, meta = w.meta, chip = w.chip, url = w.url, scope = w.scope, hideId = w.hideId, onAuthor = w.onAuthor;
    final st = scope.style;
    // "Hide" shows while the pointer is over the header, instead of an icon
    // on every post (the toolbar's eye-slash toggle is about something else).
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Row(children: [
      Avatar(name: author, size: 30),
      const SizedBox(width: 10),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
          _NameLink(name: author, style: st.name, onTap: onAuthor),
          const SizedBox(height: 1),
          MouseRegion(
            cursor: url == null ? MouseCursor.defer : SystemMouseCursors.click,
            child: GestureDetector(
              onTap: url == null ? null : () => openUrl(url),
              child: Text(meta, style: st.small, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ),
        ]),
      ),
      if (chip != null) Chip2(chip, st),
      if (hideId != null)
        AnimatedOpacity(
          opacity: _hover ? 1 : 0,
          duration: const Duration(milliseconds: 120),
          child: IgnorePointer(
            ignoring: !_hover,
            child: Tooltip(
              message: 'Hide this post (it is also left out of printing and export)',
              child: TextButton.icon(
                style: TextButton.styleFrom(visualDensity: VisualDensity.compact, foregroundColor: VStyle.muted, textStyle: st.small),
                onPressed: () => scope.toggleHidden(hideId),
                icon: const Icon(Icons.visibility_off_outlined, size: 15),
                label: const Text('Hide'),
              ),
            ),
          ),
        ),
    ]));
  }
}

class HiddenBar extends StatelessWidget {
  const HiddenBar({super.key, required this.item, required this.date, required this.scope});
  final PostItem item;
  final String date;
  final ViewerScope scope;
  @override
  Widget build(BuildContext context) {
    final st = scope.style;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(color: VStyle.card, borderRadius: BorderRadius.circular(6), border: Border.all(color: VStyle.rule, width: 0.6)),
      child: Row(children: [
        const Icon(Icons.visibility_off_outlined, size: 13, color: VStyle.faint),
        const SizedBox(width: 8),
        Text('Hidden post · $date', style: st.tiny.copyWith(color: VStyle.muted)),
        const SizedBox(width: 8),
        Expanded(child: Text(item.title, style: st.tiny, maxLines: 1, overflow: TextOverflow.ellipsis)),
        TextButton(
          style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8), textStyle: st.tiny),
          onPressed: () => scope.toggleHidden(item.id),
          child: const Text('Show'),
        ),
      ]),
    );
  }
}

/// Under a long post: "Show more" (folded) or "Show less".
class FoldBar extends StatelessWidget {
  const FoldBar({super.key, required this.folded, required this.more, required this.style, required this.onTap});
  final bool folded;

  /// Lines the fold leaves out.
  final int more;
  final VStyle style;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final t = style.small.copyWith(color: VStyle.accent, fontWeight: FontWeight.w600);
    return Align(
      alignment: Alignment.centerLeft,
      child: Tooltip(
        message: folded ? 'Show the whole post' : 'Fold this post back to its first $foldTo lines',
        waitDuration: const Duration(milliseconds: 500),
        child: TextButton.icon(
          style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 6), foregroundColor: VStyle.accent, textStyle: t),
          onPressed: onTap,
          icon: Icon(folded ? Icons.expand_more : Icons.expand_less, size: style.fs * 1.2),
          label: Text(folded ? 'Show more  ·  $more more ${more == 1 ? 'line' : 'lines'}' : 'Show less'),
        ),
      ),
    );
  }
}

/// A person's name; clicking it searches for everything they were part of.
class _NameLink extends StatelessWidget {
  const _NameLink({required this.name, required this.style, this.onTap});
  final String name;
  final TextStyle style;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final t = Text(name, style: style, maxLines: 1, overflow: TextOverflow.ellipsis);
    if (onTap == null) return t;
    return Tooltip(
      message: 'Search for everything $name was part of',
      waitDuration: const Duration(milliseconds: 500),
      child: MouseRegion(cursor: SystemMouseCursors.click, child: GestureDetector(onTap: onTap, child: t)),
    );
  }
}

class CommentHeader extends StatelessWidget {
  const CommentHeader({super.key, required this.name, required this.time, required this.style, this.onName});
  final String name;
  final String time;
  final VStyle style;
  final VoidCallback? onName;
  @override
  Widget build(BuildContext context) => Row(children: [
        Avatar(name: name, size: 20),
        const SizedBox(width: 8),
        Flexible(child: _NameLink(name: name, style: style.smallInk.copyWith(fontWeight: FontWeight.w700, height: 1.2), onTap: onName)),
        const SizedBox(width: 6),
        Text(time, style: style.tiny.copyWith(height: 1.2)),
      ]);
}

class ActivityHeader extends StatelessWidget {
  const ActivityHeader({super.key, required this.heading, required this.time, this.url, required this.style, required this.scope});
  final String heading;
  final String time;
  final String? url;
  final VStyle style;
  final ViewerScope scope;
  @override
  Widget build(BuildContext context) => Row(children: [
        Expanded(
          child: MouseRegion(
            cursor: url == null ? MouseCursor.defer : SystemMouseCursors.click,
            child: GestureDetector(
              onTap: url == null ? null : () => openUrl(url!),
              child: Text(heading, style: style.smallInk.copyWith(fontWeight: FontWeight.w700, height: 1.2), maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(time, style: style.tiny.copyWith(height: 1.2)),
      ]);
}

class TitleBlock extends StatelessWidget {
  const TitleBlock({super.key, required this.chip, required this.title, this.sub, this.url, required this.style, required this.scope});
  final String chip;
  final String title;
  final String? sub;
  final String? url;
  final VStyle style;
  final ViewerScope scope;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Chip2(chip, style),
        const SizedBox(height: 6),
        MouseRegion(
          cursor: url == null ? MouseCursor.defer : SystemMouseCursors.click,
          child: GestureDetector(
            onTap: url == null ? null : () => openUrl(url!),
            child: Text(title, style: style.title, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ),
        if (sub != null) ...[const SizedBox(height: 3), Text(sub!, style: style.small, maxLines: 1, overflow: TextOverflow.ellipsis)],
      ]);
}

/// Stands where a photo or video was before the user deleted it; keeps the
/// same size so the page layout doesn't move.
class DeletedTile extends StatelessWidget {
  const DeletedTile({super.key, required this.width, required this.height, required this.style});
  final double width;
  final double height;
  final VStyle style;
  @override
  Widget build(BuildContext context) => Container(
        width: width,
        height: height,
        decoration: BoxDecoration(color: VStyle.card, borderRadius: BorderRadius.circular(4), border: Border.all(color: VStyle.rule, width: 0.6)),
        alignment: Alignment.center,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.hide_image_outlined, size: 22, color: VStyle.faint),
              const SizedBox(height: 4),
              Text('Deleted', style: style.small),
            ]),
          ),
        ),
      );
}

/// A photo. Animated GIFs play, a click opens the full-size viewer.
class MediaTile extends StatelessWidget {
  const MediaTile({super.key, required this.media, required this.siblings, required this.width, required this.height, required this.scope, this.cell = false});
  final Media media;
  final List<Media> siblings;
  final double width;
  final double height;
  final ViewerScope scope;
  final bool cell;

  @override
  Widget build(BuildContext context) {
    final st = scope.style;
    if (!media.isLocal) {
      final host = Uri.tryParse(media.remoteUrl ?? '')?.host ?? '';
      final missing = media.isMissing;
      return Container(
        width: width,
        height: cell ? height : null,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(color: VStyle.card, borderRadius: BorderRadius.circular(4)),
        child: Row(children: [
          Icon(missing ? Icons.image_not_supported_outlined : Icons.cloud_off_outlined, size: 14, color: VStyle.faint),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              missing ? 'This photo is not in the archive${media.ref == null ? '' : ' (${Uri.decodeFull(media.ref!.split('/').last)})'}' : 'Photo hosted online${host.isEmpty ? '' : ' at $host'}, not in the archive',
              style: st.small,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ]),
      );
    }
    if (scope.isDeleted(media.path!)) return DeletedTile(width: width, height: height, style: st);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    // Decode near the shown size; round up so zooming in stays sharp.
    final target = ((width * scope.zoom * dpr) / 256).ceil() * 256;
    final file = File(scope.diskPath(media.path!));
    final isGif = media.path!.toLowerCase().endsWith('.gif');
    Widget img = Image(
      image: ResizeImage(FileImage(file), width: target, policy: ResizeImagePolicy.fit, allowUpscaling: false),
      width: width,
      height: height,
      fit: BoxFit.contain,
      alignment: cell ? Alignment.center : Alignment.topLeft,
      filterQuality: FilterQuality.medium,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => Container(
        width: width,
        height: height,
        color: VStyle.card,
        alignment: Alignment.center,
        child: Text('This file could not be shown', style: st.small),
      ),
    );
    if (cell) img = Container(width: width, height: height, color: VStyle.card, child: img);
    return MouseRegion(
      cursor: SystemMouseCursors.zoomIn,
      child: GestureDetector(
        onTap: () => scope.openMedia(media, siblings),
        child: Stack(children: [
          img,
          if (isGif)
            Positioned(
              left: 6,
              top: 6,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(3)),
                child: const Text('GIF', style: TextStyle(color: Colors.white, fontSize: 8, fontWeight: FontWeight.w700)),
              ),
            ),
        ]),
      ),
    );
  }
}

/// A video that plays on the page. The player is created on first play and
/// released when the page scrolls away.
class VideoTile extends StatefulWidget {
  const VideoTile({super.key, required this.media, required this.width, required this.height, required this.scope});
  final Media media;
  final double width;
  final double height;
  final ViewerScope scope;
  @override
  State<VideoTile> createState() => _VideoTileState();
}

class _VideoTileState extends State<VideoTile> {
  mk.Player? _player;
  VideoController? _controller;

  @override
  void dispose() {
    _player?.dispose();
    super.dispose();
  }

  void _play() {
    final p = mk.Player();
    final c = VideoController(p);
    p.open(mk.Media(Uri.file(widget.scope.diskPath(widget.media.path!)).toString()));
    setState(() {
      _player = p;
      _controller = c;
    });
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.media;
    final st = widget.scope.style;
    if (m.isLocal && widget.scope.isDeleted(m.path!)) return DeletedTile(width: widget.width, height: widget.height, style: st);
    if (_controller != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: SizedBox(width: widget.width, height: widget.height, child: Video(controller: _controller!, controls: MaterialDesktopVideoControls)),
      );
    }
    final label = m.caption ?? (m.path?.split('/').last ?? 'Video');
    final playable = m.isLocal;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: playable ? _play : (m.linkUrl ?? m.remoteUrl) == null ? null : () => openUrl(m.linkUrl ?? m.remoteUrl!),
        child: Container(
          width: widget.width,
          height: widget.height,
          decoration: BoxDecoration(color: VStyle.dark, borderRadius: BorderRadius.circular(6)),
          child: Stack(children: [
            Center(
              child: Container(
                width: 52,
                height: 52,
                decoration: const BoxDecoration(color: Colors.white24, shape: BoxShape.circle),
                child: Icon(playable ? Icons.play_arrow_rounded : Icons.open_in_new, color: Colors.white, size: 30),
              ),
            ),
            Positioned(
              left: 12,
              right: 12,
              bottom: 10,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(label, style: st.small.copyWith(color: Colors.white), maxLines: 2, overflow: TextOverflow.ellipsis),
                Text(
                  playable ? 'Video · ${_mb(m.size)}' : 'Online video${m.linkUrl == null ? '' : ' · ${Uri.tryParse(m.linkUrl!)?.host ?? ''}'}',
                  style: st.tiny.copyWith(color: Colors.white70),
                ),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

String _mb(int b) => b >= 1 << 20 ? '${(b / (1 << 20)).toStringAsFixed(1)} MB' : '${(b / 1024).ceil()} KB';

class AudioTile extends StatefulWidget {
  const AudioTile({super.key, required this.media, required this.scope});
  final Media media;
  final ViewerScope scope;
  @override
  State<AudioTile> createState() => _AudioTileState();
}

class _AudioTileState extends State<AudioTile> {
  mk.Player? _player;

  @override
  void dispose() {
    _player?.dispose();
    super.dispose();
  }

  Future<void> _toggle() async {
    if (_player == null) {
      final p = mk.Player();
      setState(() => _player = p);
      await p.open(mk.Media(Uri.file(widget.scope.diskPath(widget.media.path!)).toString()));
      return;
    }
    await _player!.playOrPause();
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.scope.style;
    final m = widget.media;
    final name = m.caption ?? m.path?.split('/').last ?? 'Audio';
    return Container(
      height: 44,
      padding: const EdgeInsets.only(left: 4, right: 14),
      decoration: BoxDecoration(color: VStyle.card, borderRadius: BorderRadius.circular(22), border: Border.all(color: VStyle.rule, width: 0.6)),
      child: Row(children: [
        if (_player == null)
          IconButton(tooltip: m.isLocal ? 'Play' : 'Not in the archive', onPressed: m.isLocal ? _toggle : null, icon: const Icon(Icons.play_arrow_rounded, color: VStyle.accent))
        else
          StreamBuilder<bool>(
            stream: _player!.stream.playing,
            builder: (_, s) => IconButton(tooltip: s.data == true ? 'Pause' : 'Play', onPressed: _toggle, icon: Icon(s.data == true ? Icons.pause_rounded : Icons.play_arrow_rounded, color: VStyle.accent)),
          ),
        Expanded(
          child: _player == null
              ? Text(name, style: st.small, maxLines: 1, overflow: TextOverflow.ellipsis)
              : StreamBuilder<Duration>(
                  stream: _player!.stream.position,
                  builder: (_, s) {
                    final pos = s.data ?? Duration.zero;
                    final dur = _player!.state.duration;
                    return Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(name, style: st.tiny.copyWith(color: VStyle.ink), maxLines: 1, overflow: TextOverflow.ellipsis),
                      const SizedBox(height: 3),
                      LinearProgressIndicator(value: dur.inMilliseconds == 0 ? 0 : pos.inMilliseconds / dur.inMilliseconds, minHeight: 2),
                    ]);
                  },
                ),
        ),
        const SizedBox(width: 10),
        Text(_mb(m.size), style: st.tiny),
      ]),
    );
  }
}

class LinkCardTile extends StatelessWidget {
  const LinkCardTile({super.key, required this.card, required this.width, required this.scope});
  final LinkCard card;
  final double width;
  final ViewerScope scope;
  @override
  Widget build(BuildContext context) {
    final st = scope.style;
    final host = Uri.tryParse(card.url)?.host ?? card.url;
    final img = card.image;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: () => openUrl(card.url),
        child: Container(
          width: width,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(6), border: Border.all(color: VStyle.rule, width: 0.7)),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (img != null && img.isLocal) ...[
              Container(
                width: 48,
                height: 48,
                color: VStyle.card,
                child: Image.file(File(scope.diskPath(img.path!)), fit: BoxFit.cover, cacheWidth: 160, errorBuilder: (_, _, _) => const SizedBox()),
              ),
              const SizedBox(width: 10),
            ] else ...[
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(color: VStyle.accentSoft, borderRadius: BorderRadius.circular(6)),
                child: const Icon(Icons.link, size: 16, color: VStyle.accent),
              ),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(card.title ?? host, style: st.name.copyWith(fontSize: st.fs * 0.92), maxLines: 1, overflow: TextOverflow.ellipsis),
                if (card.description != null) Text(card.description!, style: st.small, maxLines: 2, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 2),
                Text(host, style: st.tiny.copyWith(color: VStyle.accent), maxLines: 1, overflow: TextOverflow.ellipsis),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

class EntityTile extends StatelessWidget {
  const EntityTile({super.key, required this.card, required this.width, required this.scope});
  final EntityCard card;
  final double width;
  final ViewerScope scope;
  @override
  Widget build(BuildContext context) {
    final st = scope.style;
    final c = card.cover;
    return MouseRegion(
      cursor: card.url == null ? MouseCursor.defer : SystemMouseCursors.click,
      child: GestureDetector(
        onTap: card.url == null ? null : () => openUrl(card.url!),
        child: Container(
          width: width,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(6), border: Border.all(color: VStyle.rule, width: 0.7)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (c != null && c.isLocal) SizedBox(width: width, height: 146, child: Image.file(File(scope.diskPath(c.path!)), fit: BoxFit.cover, errorBuilder: (_, _, _) => const SizedBox())),
            Padding(
              padding: const EdgeInsets.all(10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(card.title ?? '', style: st.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                if (card.subtitle != null) Text(card.subtitle!, style: st.small, maxLines: 1),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

class PlaceTile extends StatelessWidget {
  const PlaceTile({super.key, required this.place, required this.scope});
  final Place place;
  final ViewerScope scope;
  @override
  Widget build(BuildContext context) {
    final st = scope.style;
    return MouseRegion(
      cursor: place.url == null ? MouseCursor.defer : SystemMouseCursors.click,
      child: GestureDetector(
        onTap: place.url == null ? null : () => openUrl(place.url!),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Padding(padding: EdgeInsets.only(top: 2), child: Icon(Icons.place_outlined, size: 14, color: VStyle.accent)),
          const SizedBox(width: 6),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (place.name != null) Text(place.name!, style: st.smallInk, maxLines: 1, overflow: TextOverflow.ellipsis),
              if (place.address != null) Text(place.address!, style: st.tiny, maxLines: 1, overflow: TextOverflow.ellipsis),
            ]),
          ),
        ]),
      ),
    );
  }
}

class PollBar extends StatelessWidget {
  const PollBar({super.key, required this.choice, required this.style});
  final PollChoice choice;
  final VStyle style;
  @override
  Widget build(BuildContext context) {
    final pct = ((choice.percent ?? 0).clamp(0, 100)) / 100;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(4), border: Border.all(color: VStyle.rule, width: 0.6)),
      child: Stack(children: [
        FractionallySizedBox(widthFactor: pct.toDouble(), child: Container(color: VStyle.accentSoft)),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(children: [
            if (choice.selected) const Padding(padding: EdgeInsets.only(right: 6), child: Icon(Icons.check, size: 13, color: VStyle.accent)),
            Expanded(child: Text(choice.text, style: style.body.copyWith(height: 1.2), maxLines: 1, overflow: TextOverflow.ellipsis)),
            Text('${choice.percent == null ? '' : '${choice.percent!.round()}%'}${choice.votes == null ? '' : '  ·  ${choice.votes}'}', style: style.small.copyWith(height: 1.2)),
          ]),
        ),
      ]),
    );
  }
}
