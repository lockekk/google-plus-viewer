import 'package:flutter/material.dart';

/// Page geometry and text styles of the viewer. Pages use PDF points
/// (A4 = 595 × 842) and are scaled to the zoom level when shown.
class VStyle {
  VStyle({required this.cjk, this.fs = 10.5});

  final bool cjk;
  final double fs;

  static const pageW = 595.0;
  static const pageH = 842.0;
  static const margin = 54.0;
  static const top = 64.0;
  static const bottom = 52.0;

  double get contentW => pageW - margin * 2;
  double get availH => pageH - top - bottom;

  String get family => cjk ? 'NotoSansSC' : 'NotoSans';
  List<String> get fallback => [
        if (cjk) 'NotoSans' else 'NotoSansSC',
        'NotoSansKR',
        'NotoSansSymbols',
        'NotoSansSymbols2',
        'NotoSansArabic',
        'NotoSansHebrew',
        'NotoSansThai',
        'NotoColorEmoji',
      ];

  static const ink = Color(0xff1f2328);
  static const muted = Color(0xff59636e);
  static const faint = Color(0xff8c959f);
  static const rule = Color(0xffd8dee4);
  static const accent = Color(0xff1a66d6);
  static const accentSoft = Color(0xffe8f0fe);
  static const quote = Color(0xffc6d4ee);
  static const card = Color(0xfff6f8fa);
  static const dark = Color(0xff1f2328);
  static const avatars = [0xff1a73e8, 0xffd93025, 0xff188038, 0xffe37400, 0xff9334e6, 0xff12863f, 0xffc5221f, 0xff1967d2, 0xffb06000, 0xff007b83];

  TextStyle _t(double size, Color color, {FontWeight? weight, double height = 1.5}) => TextStyle(
        fontFamily: family,
        fontFamilyFallback: fallback,
        fontSize: size,
        color: color,
        fontWeight: weight,
        height: height,
        leadingDistribution: TextLeadingDistribution.even,
      );

  late final body = _t(fs, ink, height: 1.62);
  late final small = _t(fs * 0.84, muted, height: 1.5);
  late final smallInk = _t(fs * 0.84, ink, height: 1.5);
  late final tiny = _t(fs * 0.74, faint, height: 1.45);
  late final name = _t(fs, ink, weight: FontWeight.w700, height: 1.3);
  late final title = _t(fs * 1.35, ink, weight: FontWeight.w700, height: 1.3);
  late final opener = _t(fs * 1.7, ink, weight: FontWeight.w700, height: 1.2);
  late final link = const TextStyle(color: accent);
}
