// Post HTML as runs of styled text, independent of any renderer.

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as hp;

class RichRun {
  RichRun(this.text, {this.bold = false, this.italic = false, this.strike = false, this.underline = false, this.url, this.mention = false, this.person, this.tag});
  String text;
  final bool bold, italic, strike, underline, mention;
  final String? url;

  /// A person's name: clicking it searches for them (their Google+ profile
  /// link no longer works).
  final String? person;

  /// A hashtag without '#': clicking it searches for it.
  final String? tag;

  bool sameStyle(RichRun o) =>
      bold == o.bold && italic == o.italic && strike == o.strike && underline == o.underline && url == o.url && mention == o.mention && person == o.person && tag == o.tag;
}

// Google+ formatting typed as text: *bold*, _italic_, -strikethrough-.
// Takeout usually turned these into <b>, <i> and <del> already, but left them
// as typed in some events, activity entries and posts. A marker opens at the
// start of the text or after a space or opening punctuation, and closes before
// the end, a space or punctuation; the text between can't start or end with
// a space.
final _plusMarkup = RegExp(
  r'''(?<=^|[\s(\[{"'“‘（【「『《])([*_-])(?!\1)(?=\S)([^\n]*?[^\s])\1(?=$|[\s.,!?;:)\]}"'”’，。！？；：、）】」』》])''',
);

/// Turns typed Google+ markup in [root]'s text into <b>, <i> and <del>
/// elements, leaving links and code alone. Used by the viewer and the PDF
/// renderer so both show it the same way.
void applyPlusMarkup(dom.Node root) {
  for (final n in List.of(root.nodes)) {
    if (n is dom.Element) {
      if (const {'a', 'code', 'pre', 'script', 'style'}.contains(n.localName)) continue;
      applyPlusMarkup(n);
      continue;
    }
    if (n is! dom.Text) continue;
    final text = n.text;
    final matches = _plusMarkup.allMatches(text).where((m) {
      final inner = m[2]!;
      // Leave web addresses alone, and dashes around numbers or dates.
      if (inner.contains('://') || inner.contains('www.')) return false;
      if (m[1] == '-' && !RegExp(r'[^\d\s.,:/-]').hasMatch(inner)) return false;
      if (m[1] == '_' && RegExp(r'^\w+$').hasMatch(inner) && inner.contains(RegExp(r'\d'))) return false;
      return true;
    }).toList();
    if (matches.isEmpty) continue;
    final parent = n.parentNode!;
    var at = 0;
    final out = <dom.Node>[];
    for (final m in matches) {
      if (m.start > at) out.add(dom.Text(text.substring(at, m.start)));
      final el = dom.Element.tag(switch (m[1]) { '*' => 'b', '_' => 'i', _ => 'del' });
      el.append(dom.Text(m[2]!));
      applyPlusMarkup(el);
      out.add(el);
      at = m.end;
    }
    if (at < text.length) out.add(dom.Text(text.substring(at)));
    for (final o in out) {
      parent.insertBefore(o, n);
    }
    n.remove();
  }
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

  void walk(dom.Node n, {bool b = false, bool i = false, bool s = false, bool u = false, String? url, bool mention = false, String? person, String? hashtag}) {
    if (n is dom.Text) {
      add(RichRun(n.text.replaceAll(RegExp(r'[\r\n\t ]+'), ' '), bold: b, italic: i, strike: s, underline: u, url: url, mention: mention, person: person, tag: hashtag));
      return;
    }
    if (n is! dom.Element) {
      for (final c in n.nodes) {
        walk(c, b: b, i: i, s: s, u: u, url: url, mention: mention, person: person, hashtag: hashtag);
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
    var np = person, nt = hashtag;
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
        final label = n.text.trim();
        if (n.classes.contains('proflink')) np = label.replaceFirst(RegExp(r'^\+'), '').trim();
        if (n.classes.contains('ot-hashtag')) nt = label.replaceFirst(RegExp(r'^#'), '').trim();
      case 'span':
        // <span class="proflinkWrapper"><span class="proflinkPrefix">+</span><a class="proflink">Name</a></span>:
        // the whole "+Name" searches for the person.
        if (n.classes.contains('proflinkWrapper')) {
          final a = n.querySelector('a.proflink');
          if (a != null) {
            np = a.text.trim().replaceFirst(RegExp(r'^\+'), '').trim();
            nurl = a.attributes['href'];
            nm = true;
          }
        }
        if (n.classes.contains('proflinkPrefix')) {
          add(RichRun('+', mention: true, url: url, person: person));
          return;
        }
    }
    final block = const {'p', 'div', 'li', 'h1', 'h2', 'h3', 'blockquote', 'ul', 'ol'}.contains(tag);
    if (block && runs.isNotEmpty && !runs.last.text.endsWith('\n')) add(RichRun('\n'));
    if (tag == 'li') add(RichRun('• '));
    for (final c in n.nodes) {
      walk(c, b: nb, i: ni, s: ns, u: nu, url: nurl, mention: nm, person: np, hashtag: nt);
    }
    if (block && runs.isNotEmpty && !runs.last.text.endsWith('\n')) add(RichRun('\n'));
  }

  final frag = hp.parseFragment(html);
  applyPlusMarkup(frag);
  for (final c in frag.nodes) {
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
