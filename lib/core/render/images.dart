// Loads and prepares images for the PDF.
//
// In Original quality a JPEG is embedded byte for byte (PDF stores JPEG
// natively), so nothing is lost. PNG and GIF are embedded losslessly. The
// other qualities scale big photos down.

import 'dart:typed_data';

import 'package:image/image.dart' as im;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../options.dart';

class PreparedImage {
  PreparedImage(this.provider, this.width, this.height, {this.animated = false, this.frames = const []});
  final pw.ImageProvider provider;

  /// Displayed size in pixels (after EXIF rotation).
  final double width;
  final double height;
  final bool animated;

  /// Extra frames for a GIF frame strip.
  final List<pw.ImageProvider> frames;

  double get aspect => height == 0 ? 1 : width / height;
}

enum _Fmt { jpeg, png, gif, other }

_Fmt _sniff(Uint8List b) {
  if (b.length > 3 && b[0] == 0xff && b[1] == 0xd8) return _Fmt.jpeg;
  if (b.length > 8 && b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4e && b[3] == 0x47) return _Fmt.png;
  if (b.length > 6 && b[0] == 0x47 && b[1] == 0x49 && b[2] == 0x46) return _Fmt.gif;
  return _Fmt.other;
}

bool _rotated(PdfImageOrientation o) =>
    o == PdfImageOrientation.leftTop || o == PdfImageOrientation.rightTop || o == PdfImageOrientation.rightBottom || o == PdfImageOrientation.leftBottom;

/// Prepares [bytes] for embedding. Returns null when the image can't be read.
PreparedImage? prepareImage(Uint8List bytes, ImageQuality quality, GifMode gifMode) {
  try {
    final fmt = _sniff(bytes);
    final maxEdge = switch (quality) {
      ImageQuality.original => 0,
      ImageQuality.high => 2400,
      ImageQuality.compact => 1600,
    };
    final jpegQ = quality == ImageQuality.compact ? 80 : 90;

    if (fmt == _Fmt.jpeg) {
      final info = PdfJpegInfo(bytes);
      final w = (info.width ?? 0).toDouble(), h = info.height.toDouble();
      final rot = _rotated(info.orientation);
      final dw = rot ? h : w, dh = rot ? w : h;
      if (maxEdge == 0 || (w <= maxEdge && h <= maxEdge) || w == 0) {
        return PreparedImage(pw.MemoryImage(bytes), dw, dh);
      }
      final decoded = im.decodeJpg(bytes);
      if (decoded == null) return PreparedImage(pw.MemoryImage(bytes), dw, dh);
      final baked = im.bakeOrientation(decoded);
      final scaled = _fit(baked, maxEdge);
      return PreparedImage(pw.MemoryImage(im.encodeJpg(scaled, quality: jpegQ)), scaled.width.toDouble(), scaled.height.toDouble());
    }

    if (fmt == _Fmt.gif) {
      final anim = im.decodeGif(bytes);
      if (anim == null) return null;
      final frames = anim.frames;
      final first = frames.isEmpty ? anim : frames.first;
      final firstImg = _scaledLossless(first, maxEdge);
      final animated = frames.length > 1;
      var strip = <pw.ImageProvider>[];
      if (animated && gifMode == GifMode.frameStrip) {
        const n = 4;
        for (var k = 1; k < n; k++) {
          final f = frames[(frames.length * k / n).floor().clamp(0, frames.length - 1)];
          strip.add(pw.MemoryImage(im.encodePng(_fit(f, maxEdge == 0 ? 800 : maxEdge))));
        }
      }
      return PreparedImage(pw.MemoryImage(im.encodePng(firstImg)), firstImg.width.toDouble(), firstImg.height.toDouble(), animated: animated, frames: strip);
    }

    if (fmt == _Fmt.png && maxEdge == 0) {
      final info = im.PngDecoder().startDecode(bytes);
      if (info != null) return PreparedImage(pw.MemoryImage(bytes), info.width.toDouble(), info.height.toDouble());
    }

    // PNG (scaled), BMP, WebP, TIFF, …: decode and re-encode.
    final decoded = im.decodeImage(bytes);
    if (decoded == null) return null;
    final img = _scaledLossless(im.bakeOrientation(decoded), maxEdge);
    final hasAlpha = img.hasAlpha;
    final out = hasAlpha || maxEdge == 0 ? im.encodePng(img) : im.encodeJpg(img, quality: jpegQ);
    return PreparedImage(pw.MemoryImage(out), img.width.toDouble(), img.height.toDouble());
  } on Object {
    return null;
  }
}

im.Image _fit(im.Image img, int maxEdge) {
  if (maxEdge <= 0 || (img.width <= maxEdge && img.height <= maxEdge)) return img;
  return img.width >= img.height
      ? im.copyResize(img, width: maxEdge, interpolation: im.Interpolation.average)
      : im.copyResize(img, height: maxEdge, interpolation: im.Interpolation.average);
}

im.Image _scaledLossless(im.Image img, int maxEdge) => _fit(img, maxEdge);
