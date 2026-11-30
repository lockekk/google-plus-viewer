import 'package:path/path.dart' as p;

import 'model.dart';
import 'sources.dart';

const imageExts = {'jpg', 'jpeg', 'png', 'gif', 'bmp', 'webp', 'tif', 'tiff', 'heic'};
const videoExts = {'mp4', 'mov', 'm4v', 'avi', 'webm', 'mkv', '3gp', 'wmv', 'mpg', 'mpeg'};
const audioExts = {'mp3', 'm4a', 'aac', 'wav', 'ogg', 'oga', 'opus', 'flac', 'wma', 'amr'};

MediaKind kindOfExt(String ext) => videoExts.contains(ext) ? MediaKind.video : audioExts.contains(ext) ? MediaKind.audio : MediaKind.image;

String extOf(String s) {
  final q = s.split('?').first.split('#').first;
  final i = q.lastIndexOf('.');
  final slash = q.lastIndexOf('/');
  return i > slash && i >= 0 ? q.substring(i + 1).toLowerCase() : '';
}

/// Finds the file an HTML or JSON reference points to.
///
/// Takeout's references don't always match its own folder names (it renamed
/// photo folders after writing the posts), so after the exact path it falls
/// back to the photo id — the file name without extension, which is unique —
/// and then to the bare file name.
class MediaResolver {
  MediaResolver(this.files) {
    for (final f in files.values) {
      final ext = f.lowerExt;
      if (!imageExts.contains(ext) && !videoExts.contains(ext) && !audioExts.contains(ext)) continue;
      final base = f.name.toLowerCase();
      _byName.putIfAbsent(base, () => []).add(f);
      final id = base.split('.').first;
      _byId.putIfAbsent(id, () => []).add(f);
    }
  }

  final Map<String, VFile> files;
  final Map<String, List<VFile>> _byName = {};
  final Map<String, List<VFile>> _byId = {};

  /// Paths of every file some item refers to.
  final Set<String> used = {};
  int found = 0;
  int remote = 0;
  final List<String> missing = [];

  static bool isRemote(String ref) =>
      ref.startsWith('http://') || ref.startsWith('https://') || ref.startsWith('//');

  VFile? lookup(String ref, String fromDir) {
    if (ref.isEmpty || isRemote(ref) || ref.startsWith('data:')) return null;
    String decoded;
    try {
      decoded = Uri.decodeFull(ref);
    } on Object {
      decoded = ref;
    }
    decoded = decoded.split('?').first.split('#').first;
    final candidates = <String>{
      p.posix.normalize(p.posix.join(fromDir, decoded)),
      p.posix.normalize(p.posix.join(fromDir, ref)),
    };
    for (final c in candidates) {
      final f = files[c];
      if (f != null) return f;
    }
    final base = p.posix.basename(decoded).toLowerCase();
    final byName = _byName[base];
    if (byName != null && byName.length == 1) return byName.first;
    final id = base.split('.').first;
    final byId = _byId[id];
    if (byId != null && byId.isNotEmpty) {
      final ext = extOf(base);
      return byId.firstWhere((f) => f.lowerExt == ext, orElse: () => byId.first);
    }
    if (byName != null && byName.isNotEmpty) return byName.first;
    return null;
  }

  /// Builds a [Media] for a reference written in a file in [fromDir].
  Media media(String? src, String fromDir, {MediaKind? kind, String? linkUrl, String? caption}) {
    final ref = (src ?? '').trim();
    final k = kind ?? kindOfExt(extOf(ref));
    if (ref.isEmpty) {
      return Media(kind: k, remoteUrl: linkUrl, linkUrl: linkUrl, caption: caption, ref: ref);
    }
    if (isRemote(ref) || ref.startsWith('data:')) {
      remote++;
      final url = ref.startsWith('//') ? 'https:$ref' : ref;
      return Media(kind: k, remoteUrl: url, linkUrl: linkUrl, caption: caption, ref: ref);
    }
    final f = lookup(ref, fromDir);
    if (f == null) {
      missing.add(ref);
      return Media(kind: k, linkUrl: linkUrl, caption: caption, ref: ref);
    }
    found++;
    used.add(f.path);
    return Media(kind: k, path: f.path, linkUrl: linkUrl, caption: caption, ref: ref, size: f.size);
  }

  /// A media for a file already known to be in the export.
  Media fileMedia(VFile f, {String? caption}) {
    used.add(f.path);
    return Media(
      kind: kindOfExt(f.lowerExt),
      path: f.path,
      caption: caption,
      ref: f.path,
      size: f.size,
    );
  }
}
