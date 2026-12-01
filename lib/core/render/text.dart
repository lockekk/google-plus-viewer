// Text for the PDF: HTML to styled spans, script-aware line breaking, and
// removal of characters no bundled font can draw.

import 'dart:typed_data';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as hp;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../rich.dart' show applyPlusMarkup;

/// The fonts used to draw text, plus the set of characters they cover.
class FontKit {
  FontKit._(this.base, this.bold, this.italic, this.boldItalic, this.fallback, this._coverage);

  final pw.Font base;
  final pw.Font bold;
  final pw.Font italic;
  final pw.Font boldItalic;
  final List<pw.Font> fallback;
  final Set<int> _coverage;

  int dropped = 0;

  /// [fonts] maps file names (as bundled in assets/fonts) to their bytes.
  /// [cjkFirst] makes the CJK font the base font, which is much faster and
  /// keeps CJK punctuation consistent for mostly-CJK archives.
  factory FontKit.load(Map<String, Uint8List> fonts, {required bool cjkFirst}) {
    pw.Font f(String name) => pw.Font.ttf(ByteData.sublistView(fonts[name]!));
    final latin = f('NotoSans-Regular.ttf');
    final latinBold = f('NotoSans-Bold.ttf');
    final latinItalic = f('NotoSans-Italic.ttf');
    final latinBoldItalic = f('NotoSans-BoldItalic.ttf');
    final sc = f('NotoSansSC-Regular.ttf');
    final scBold = f('NotoSansSC-Bold.ttf');
    final others = <pw.Font>[
      for (final n in [
        'NotoSansKR-Regular.ttf',
        'NotoSansSymbols-Regular.ttf',
        'NotoSansSymbols2-Regular.ttf',
        'NotoSansArabic-Regular.ttf',
        'NotoSansHebrew-Regular.ttf',
        'NotoSansThai-Regular.ttf',
        'NotoColorEmoji.ttf',
      ])
        if (fonts.containsKey(n)) f(n),
      for (final e in fonts.entries)
        if (e.key.startsWith('custom:')) pw.Font.ttf(ByteData.sublistView(e.value)),
    ];
    final coverage = <int>{};
    for (final e in fonts.entries) {
      if (!e.key.endsWith('.ttf') && !e.key.startsWith('custom:')) continue;
      try {
        coverage.addAll(TtfParser(ByteData.sublistView(e.value)).charToGlyphIndexMap.keys);
      } on Object {
        // A font that can't be parsed simply adds no coverage.
      }
    }
    if (cjkFirst) {
      return FontKit._(sc, scBold, sc, scBold, [latin, ...others], coverage);
    }
    return FontKit._(latin, latinBold, latinItalic, latinBoldItalic, [sc, ...others], coverage);
  }

  pw.ThemeData theme(double size) => pw.ThemeData.withFont(
        base: base,
        bold: bold,
        italic: italic,
        boldItalic: boldItalic,
        fontFallback: fallback,
      ).copyWith(
        defaultTextStyle: pw.TextStyle(font: base, fontBold: bold, fontItalic: italic, fontBoldItalic: boldItalic, fontFallback: fallback, fontSize: size, lineSpacing: size * 0.42),
      );

  /// Removes characters that no font has (variation selectors, zero-width
  /// joiners, private-use glyphs, …) so they don't print as boxes.
  String clean(String s) {
    final b = StringBuffer();
    for (final r in s.runes) {
      if (r == 0x0a || r == 0x20) {
        b.writeCharCode(r);
      } else if (r == 0x09 || r == 0xa0 || r == 0x3000 || (r >= 0x2000 && r <= 0x200a)) {
        b.writeCharCode(0x20);
      } else if (r == 0x200b || r == 0xfeff || r == 0x200c || r == 0x200d || r == 0x2060 || (r >= 0xfe00 && r <= 0xfe0f) || (r >= 0xe0100 && r <= 0xe01ef) || r < 0x20) {
        // invisible: drop silently
      } else if (_coverage.contains(r)) {
        b.writeCharCode(r);
      } else {
        dropped++;
      }
    }
    return b.toString();
  }
}

// ---------------------------------------------------------------------------
// Line breaking

bool _isCjk(int c) =>
    (c >= 0x2e80 && c <= 0x9fff) || (c >= 0xac00 && c <= 0xd7af) || (c >= 0xf900 && c <= 0xfaff) || (c >= 0xff00 && c <= 0xffef) || (c >= 0x20000 && c <= 0x3134f) || (c >= 0x1f000 && c <= 0x1faff) || (c >= 0x2600 && c <= 0x27bf);

/// Characters that must not start a line.
const _noStart = '、。，．・：；？！ー」』）】〕〉》〗〙〛’”）〜‐゠–—…‥,.:;?!)]}%·';

/// Characters that must not end a line.
const _noEnd = '「『（【〔〈《〖〘〚‘“（([{\$#';

/// Splits a line into pieces that may wrap independently: each CJK character
/// is its own piece (keeping punctuation rules), and other text is split after
/// whitespace, with the whitespace kept in the piece so word spacing can be 0.
List<String> lineSplitter(String line) {
  final out = <String>[];
  final buf = StringBuffer();
  void flush() {
    if (buf.isNotEmpty) {
      out.add(buf.toString());
      buf.clear();
    }
  }

  final runes = line.runes.toList();
  for (var i = 0; i < runes.length; i++) {
    final c = runes[i];
    final ch = String.fromCharCode(c);
    if (c == 0x20) {
      buf.write(ch);
      // Break after a run of spaces.
      if (i + 1 >= runes.length || runes[i + 1] != 0x20) flush();
      continue;
    }
    if (_isCjk(c)) {
      final prev = buf.isEmpty ? '' : buf.toString().substring(buf.length - 1);
      if (buf.isNotEmpty && !_noEnd.contains(prev) && !_noStart.contains(ch)) flush();
      buf.write(ch);
      continue;
    }
    // Non-CJK after CJK: allow a break unless punctuation forbids it.
    if (buf.isNotEmpty) {
      final lastRune = buf.toString().runes.last;
      if (_isCjk(lastRune) && !_noStart.contains(ch) && !_noEnd.contains(String.fromCharCode(lastRune))) flush();
    }
    buf.write(ch);
    // Allow a break after a slash or hyphen inside long URLs.
    if ((ch == '/' || ch == '-' || ch == '&' || ch == '?' || ch == '=') && buf.length > 20) flush();
  }
  flush();
  return out;
}

// ---------------------------------------------------------------------------
// HTML to spans

class TextStyleSet {
  TextStyleSet({required this.base, required this.link, required this.mention});
  final pw.TextStyle base;
  final pw.TextStyle link;
  final pw.TextStyle mention;
}

/// A paragraph-sized run of spans. Long text is cut into blocks so that
/// widgets around it (indents, quote bars) can still break across pages.
class TextBlock {
  TextBlock(this.spans);
  final List<pw.InlineSpan> spans;
}

class _Run {
  _Run(this.text, this.style, this.url);
  String text;
  final pw.TextStyle style;
  final String? url;
}

/// Converts Google+ post HTML into blocks of styled text.
List<TextBlock> htmlToBlocks(String html, TextStyleSet s, FontKit fonts, {int maxChars = 700, int maxLines = 14}) {
  if (html.trim().isEmpty) return const [];
  final frag = hp.parseFragment(html);
  applyPlusMarkup(frag);
  final runs = <_Run>[];

  void add(String text, pw.TextStyle style, String? url) {
    if (text.isEmpty) return;
    if (runs.isNotEmpty && runs.last.style == style && runs.last.url == url) {
      runs.last.text += text;
    } else {
      runs.add(_Run(text, style, url));
    }
  }

  void walk(dom.Node n, pw.TextStyle style, String? url) {
    if (n is dom.Text) {
      add(n.text.replaceAll(RegExp(r'[\r\n\t ]+'), ' '), style, url);
      return;
    }
    if (n is! dom.Element) {
      for (final c in n.nodes) {
        walk(c, style, url);
      }
      return;
    }
    final tag = n.localName;
    var st = style;
    var u = url;
    switch (tag) {
      case 'br':
        add('\n', style, null);
        return;
      case 'b':
      case 'strong':
        st = st.copyWith(fontWeight: pw.FontWeight.bold);
      case 'i':
      case 'em':
        st = st.copyWith(fontStyle: pw.FontStyle.italic);
      case 's':
      case 'del':
      case 'strike':
        st = st.copyWith(decoration: pw.TextDecoration.lineThrough);
      case 'u':
        st = st.copyWith(decoration: pw.TextDecoration.underline);
      case 'a':
        final href = n.attributes['href'];
        final isMention = n.classes.contains('proflink') || n.classes.contains('ot-hashtag');
        st = isMention ? s.mention.merge(_weightOf(style)) : s.link.merge(_weightOf(style));
        u = href;
      case 'span':
        if (n.classes.contains('proflinkPrefix')) {
          add('+', s.mention, null);
          return;
        }
      case 'img':
        return;
    }
    final block = const {'p', 'div', 'li', 'h1', 'h2', 'h3', 'blockquote'}.contains(tag);
    if (block && runs.isNotEmpty && !runs.last.text.endsWith('\n')) add('\n', style, null);
    if (tag == 'li') add('• ', st, null);
    for (final c in n.nodes) {
      walk(c, st, u);
    }
    if (block && runs.isNotEmpty && !runs.last.text.endsWith('\n')) add('\n', style, null);
  }

  for (final c in frag.nodes) {
    walk(c, s.base, null);
  }

  // Clean text and normalize blank lines.
  for (final r in runs) {
    r.text = fonts.clean(r.text);
  }
  var all = runs.where((r) => r.text.isNotEmpty).toList();
  // Trim leading/trailing whitespace and newlines.
  while (all.isNotEmpty && all.first.text.trim().isEmpty) {
    all.removeAt(0);
  }
  while (all.isNotEmpty && all.last.text.trim().isEmpty) {
    all.removeLast();
  }
  if (all.isEmpty) return const [];
  all.first.text = all.first.text.replaceFirst(RegExp(r'^[\s]+'), '');
  all.last.text = all.last.text.replaceFirst(RegExp(r'[\s]+$'), '');

  // Cut into blocks at line breaks once a block is long enough.
  final blocks = <TextBlock>[];
  var cur = <pw.InlineSpan>[];
  var len = 0;
  var lines = 0;
  void push(String t, _Run r) {
    if (t.isEmpty) return;
    cur.add(pw.TextSpan(text: t, style: r.style, annotation: r.url == null || r.url!.isEmpty ? null : pw.AnnotationUrl(r.url!)));
    len += t.length;
  }

  void cut() {
    if (cur.isNotEmpty) blocks.add(TextBlock(cur));
    cur = [];
    len = 0;
    lines = 0;
  }

  for (final r in all) {
    var text = r.text.replaceAll(RegExp(r'\n{3,}'), '\n\n');
    while (text.isNotEmpty) {
      final nl = text.indexOf('\n');
      if (nl < 0) {
        // Hard-cut a single very long line.
        while (len + text.length > maxChars * 1.5) {
          final take = (maxChars - len).clamp(50, text.length);
          push(text.substring(0, take), r);
          text = text.substring(take);
          cut();
        }
        push(text, r);
        text = '';
      } else {
        push(text.substring(0, nl), r);
        text = text.substring(nl + 1);
        lines++;
        if (len >= maxChars || lines >= maxLines) {
          cut();
          while (text.startsWith('\n')) {
            text = text.substring(1);
          }
        } else {
          push('\n', r);
        }
      }
    }
  }
  cut();
  // Drop trailing newline spans inside blocks.
  return blocks;
}

pw.TextStyle _weightOf(pw.TextStyle s) => pw.TextStyle(fontWeight: s.fontWeight, fontStyle: s.fontStyle);

/// Our line splitter keeps spaces inside the pieces, so word spacing is 0.
const _noWordSpacing = pw.TextStyle(wordSpacing: 0);

pw.Widget blockWidget(TextBlock b, {pw.TextStyle? style}) => pw.RichText(
      text: pw.TextSpan(children: b.spans, style: (style ?? const pw.TextStyle()).merge(_noWordSpacing)),
      lineSplitter: lineSplitter,
    );

/// Plain text as a widget, with cleaning and CJK-aware wrapping.
pw.Widget plain(String text, pw.TextStyle style, FontKit fonts, {String? url, int? maxLines}) => pw.RichText(
      text: pw.TextSpan(text: fonts.clean(text), style: style.merge(_noWordSpacing), annotation: url == null || url.isEmpty ? null : pw.AnnotationUrl(url)),
      lineSplitter: lineSplitter,
      maxLines: maxLines,
      overflow: maxLines == null ? pw.TextOverflow.visible : pw.TextOverflow.clip,
    );

PdfColor hexColor(int rgb) => PdfColor.fromInt(0xff000000 | rgb);
