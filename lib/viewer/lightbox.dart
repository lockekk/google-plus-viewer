import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:media_kit_video/media_kit_video.dart';

import '../core/model.dart';

/// Full-size photos and videos, one at a time, with zoom and arrows.
class Lightbox extends StatefulWidget {
  const Lightbox({super.key, required this.media, required this.initial, required this.pathOf});
  final List<Media> media;
  final int initial;
  final String Function(String archivePath) pathOf;
  @override
  State<Lightbox> createState() => _LightboxState();
}

class _LightboxState extends State<Lightbox> {
  late final _pc = PageController(initialPage: widget.initial);
  late int _i = widget.initial;

  @override
  void dispose() {
    _pc.dispose();
    super.dispose();
  }

  void _go(int d) {
    final n = (_i + d).clamp(0, widget.media.length - 1);
    _pc.animateToPage(n, duration: const Duration(milliseconds: 180), curve: Curves.easeOut);
  }

  Future<void> _reveal(String path) async {
    if (Platform.isMacOS) {
      await Process.run('open', ['-R', path]);
    } else if (Platform.isWindows) {
      await Process.run('explorer', ['/select,', path]);
    } else {
      await Process.run('xdg-open', [File(path).parent.path]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.media[_i];
    final path = widget.pathOf(m.path!);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.pop(context),
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _go(-1),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () => _go(1),
      },
      child: Focus(
        autofocus: true,
        child: Material(
          color: Colors.transparent,
          child: Stack(children: [
            PageView.builder(
              controller: _pc,
              itemCount: widget.media.length,
              onPageChanged: (i) => setState(() => _i = i),
              itemBuilder: (_, i) {
                final x = widget.media[i];
                final p = widget.pathOf(x.path!);
                if (x.kind == MediaKind.video || x.kind == MediaKind.audio) return _Player(path: p);
                return InteractiveViewer(
                  maxScale: 8,
                  child: Center(child: Image.file(File(p), fit: BoxFit.contain, filterQuality: FilterQuality.high)),
                );
              },
            ),
            Positioned(
              top: 12,
              right: 12,
              child: Row(children: [
                IconButton(tooltip: 'Show in folder', color: Colors.white, onPressed: () => _reveal(path), icon: const Icon(Icons.folder_open_outlined)),
                IconButton(tooltip: 'Close (Esc)', color: Colors.white, onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close)),
              ]),
            ),
            if (widget.media.length > 1) ...[
              Positioned(left: 8, top: 0, bottom: 0, child: Center(child: IconButton(color: Colors.white, iconSize: 36, onPressed: () => _go(-1), icon: const Icon(Icons.chevron_left)))),
              Positioned(right: 8, top: 0, bottom: 0, child: Center(child: IconButton(color: Colors.white, iconSize: 36, onPressed: () => _go(1), icon: const Icon(Icons.chevron_right)))),
            ],
            Positioned(
              left: 24,
              right: 24,
              bottom: 16,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                if (m.caption != null) Text(m.caption!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 14)),
                const SizedBox(height: 4),
                Text(
                  '${_i + 1} / ${widget.media.length}   ·   ${m.path!.split('/').last}${m.width != null ? '   ·   ${m.width} × ${m.height}' : ''}',
                  style: const TextStyle(color: Colors.white60, fontSize: 12),
                ),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

class _Player extends StatefulWidget {
  const _Player({required this.path});
  final String path;
  @override
  State<_Player> createState() => _PlayerState();
}

class _PlayerState extends State<_Player> {
  late final mk.Player _p = mk.Player();
  late final VideoController _c = VideoController(_p);

  @override
  void initState() {
    super.initState();
    _p.open(mk.Media(Uri.file(widget.path).toString()));
  }

  @override
  void dispose() {
    _p.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.all(48), child: Video(controller: _c, controls: MaterialDesktopVideoControls));
}
