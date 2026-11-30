// Post HTML as runs of styled text, independent of any renderer.

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as hp;

class RichRun {
  RichRun(this.text, {this.bold = false, this.italic = false, this.strike = false, this.underline = false, this.url, this.mention = false});
  String text;
  final bool bold, italic, strike, underline, mention;
  final String? url;

  bool sameStyle(RichRun o) => bold == o.bold && italic == o.italic && strike == o.strike && underline == o.underline && url == o.url && mention == o.mention;
}

List<RichRun> parseRich(String html) {
  if (html.trim().isEmpty) return const [];
  final runs = <RichRun>[];
  void add(RichRun r) {
    if (r.text.isEmpty) return;
    if (runs.isNotEmpty && runs.last.sameStyle(r)) {
      runs.last.text += r.text;
    } else {
      runs.add(r);
    }
  }

  void walk(dom.Node n, {bool b = false, bool i = false, bool s = false, bool u = false, String? url, bool mention = false}) {
    if (n is dom.Text) {
      add(RichRun(n.text.replaceAll(RegExp(r'[\r\n\t ]+'), ' '), bold: b, italic: i, strike: s, underline: u, url: url, mention: mention));
      return;
    }
    if (n is! dom.Element) {
      for (final c in n.nodes) {
        walk(c, b: b, i: i, s: s, u: u, url: url, mention: mention);
      }
      return;
    }
    final tag = n.localName;
    switch (tag) {
      case 'br':
        add(RichRun('\n'));
        return;
      case 'img':
      case 'script':
      case 'style':
        return;
    }
    var nb = b, ni = i, ns = s, nu = u, nm = mention;
    var nurl = url;
    switch (tag) {
      case 'b' || 'strong':
        nb = true;
      case 'i' || 'em':
        ni = true;
      case 's' || 'del' || 'strike':
        ns = true;
      case 'u':
        nu = true;
      case 'a':
        nurl = n.attributes['href'];
        nm = n.classes.contains('proflink') || n.classes.contains('ot-hashtag');
      case 'span':
        if (n.classes.contains('proflinkPrefix')) {
          add(RichRun('+', mention: true));
          return;
        }
    }
    final block = const {'p', 'div', 'li', 'h1', 'h2', 'h3', 'blockquote', 'ul', 'ol'}.contains(tag);
    if (block && runs.isNotEmpty && !runs.last.text.endsWith('\n')) add(RichRun('\n'));
    if (tag == 'li') add(RichRun('• '));
    for (final c in n.nodes) {
      walk(c, b: nb, i: ni, s: ns, u: nu, url: nurl, mention: nm);
    }
    if (block && runs.isNotEmpty && !runs.last.text.endsWith('\n')) add(RichRun('\n'));
  }

  for (final c in hp.parseFragment(html).nodes) {
    walk(c);
  }
  // Invisible characters Takeout left in (BOM, zero-width space).
  for (final r in runs) {
    r.text = r.text.replaceAll('﻿', '').replaceAll(RegExp(r'\n{3,}'), '\n\n');
  }
  final out = runs.where((r) => r.text.isNotEmpty).toList();
  while (out.isNotEmpty && out.first.text.trim().isEmpty) {
    out.removeAt(0);
  }
  while (out.isNotEmpty && out.last.text.trim().isEmpty) {
    out.removeLast();
  }
  if (out.isEmpty) return out;
  out.first.text = out.first.text.replaceFirst(RegExp(r'^\s+'), '');
  out.last.text = out.last.text.replaceFirst(RegExp(r'\s+$'), '');
  return out;
}
