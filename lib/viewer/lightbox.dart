import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:media_kit_video/media_kit_video.dart';

import '../app/keys.dart';
import '../core/model.dart';

/// Full-size photos and videos, one at a time, with zoom and arrows.
class Lightbox extends StatefulWidget {
  const Lightbox({super.key, required this.media, required this.initial, required this.pathOf, this.onDelete});
  final List<Media> media;
  final int initial;
  final String Function(String archivePath) pathOf;

  /// Deletes the file from the library; the viewer shows a placeholder.
  final Future<void> Function(Media m)? onDelete;
  @override
  State<Lightbox> createState() => _LightboxState();
}

class _LightboxState extends State<Lightbox> {
  late final _pc = PageController(initialPage: widget.initial);
  late int _i = widget.initial;
  late final List<Media> _media = List.of(widget.media);
  // Bumped after a delete so the PageView drops its old pages.
  int _gen = 0;

  Future<void> _delete() async {
    final m = _media[_i];
    final what = m.kind == MediaKind.image ? 'photo' : 'video';
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Delete this $what?'),
        content: Text('“${m.path!.split('/').last}” is deleted from your library and can’t be shown again. '
            'Everywhere it appeared, in the viewer, in printing and in exported PDFs, a “Deleted” placeholder takes its place.\n\n'
            'Your original Takeout zip is not changed; importing it again brings the $what back.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await widget.onDelete!(m);
    if (!mounted) return;
    if (_media.length == 1) {
      Navigator.pop(context);
      return;
    }
    setState(() {
      _media.removeAt(_i);
      _i = _i.clamp(0, _media.length - 1);
      _gen++;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _pc.hasClients) _pc.jumpToPage(_i);
    });
  }

  @override
  void dispose() {
    _pc.dispose();
    super.dispose();
  }

  void _go(int d) {
    final n = (_i + d).clamp(0, _media.length - 1);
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
    final m = _media[_i];
    final path = widget.pathOf(m.path!);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.pop(context),
        cmd(LogicalKeyboardKey.bracketLeft): () => Navigator.pop(context),
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _go(-1),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () => _go(1),
        const SingleActivator(LogicalKeyboardKey.home): () => _go(-_media.length),
        const SingleActivator(LogicalKeyboardKey.end): () => _go(_media.length),
        if (widget.onDelete != null) ...{
          const SingleActivator(LogicalKeyboardKey.delete): _delete,
          const SingleActivator(LogicalKeyboardKey.backspace): _delete,
          cmd(LogicalKeyboardKey.backspace): _delete,
        },
        cmd(LogicalKeyboardKey.keyR, shift: true): () => _reveal(path),
      },
      child: Focus(
        autofocus: true,
        child: Material(
          color: Colors.transparent,
          child: Stack(children: [
            PageView.builder(
              key: ValueKey(_gen),
              controller: _pc,
              itemCount: _media.length,
              onPageChanged: (i) => setState(() => _i = i),
              itemBuilder: (_, i) {
                final x = _media[i];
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
                if (widget.onDelete != null)
                  IconButton(tooltip: withKey('Delete from library…', '⌫'), color: Colors.white, onPressed: _delete, icon: const Icon(Icons.delete_outline)),
                IconButton(tooltip: withKey('Show in folder', cmdLabel('R', shift: true)), color: Colors.white, onPressed: () => _reveal(path), icon: const Icon(Icons.folder_open_outlined)),
                IconButton(tooltip: 'Close (Esc)', color: Colors.white, onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close)),
              ]),
            ),
            if (_media.length > 1) ...[
              Positioned(left: 8, top: 0, bottom: 0, child: Center(child: IconButton(tooltip: withKey('Previous', '←'), color: Colors.white, iconSize: 36, onPressed: () => _go(-1), icon: const Icon(Icons.chevron_left)))),
              Positioned(right: 8, top: 0, bottom: 0, child: Center(child: IconButton(tooltip: withKey('Next', '→'), color: Colors.white, iconSize: 36, onPressed: () => _go(1), icon: const Icon(Icons.chevron_right)))),
            ],
            Positioned(
              left: 24,
              right: 24,
              bottom: 16,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                if (m.caption != null) Text(m.caption!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 14)),
                const SizedBox(height: 4),
                Text(
                  '${_i + 1} / ${_media.length}   ·   ${m.path!.split('/').last}${m.width != null ? '   ·   ${m.width} × ${m.height}' : ''}',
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
