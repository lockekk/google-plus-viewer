#!/usr/bin/env bash
# Builds dist/googleplug2pdf_<version>_<arch>.deb from a clean release build.
#
#   linux/packaging/build_deb.sh            # clean build, then package
#   linux/packaging/build_deb.sh --no-build # package the existing bundle
#
# Installs to /opt/googleplug2pdf with a launcher in /usr/bin, a menu entry
# and an icon. Library dependencies (GTK, libmpv, …) come from
# dpkg-shlibdeps, so apt installs them.
set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$root"

if [[ "${1:-}" != "--no-build" ]]; then
  # A clean build: incremental release builds can keep a stale, tree-shaken
  # icon font, which leaves newly used icons blank.
  flutter clean >/dev/null
  flutter pub get >/dev/null
  flutter build linux --release
fi

bundle="build/linux/x64/release/bundle"
[[ -x "$bundle/googleplug2pdf" ]] || { echo "No build at $bundle" >&2; exit 1; }

version="$(sed -n 's/^version: *\([^+ ]*\).*/\1/p' pubspec.yaml)"
arch="$(dpkg --print-architecture)"
stage="build/deb/googleplug2pdf_${version}_${arch}"
rm -rf "$stage"
mkdir -p "$stage/DEBIAN" "$stage/opt/googleplug2pdf" "$stage/usr/bin" \
  "$stage/usr/share/applications" "$stage/usr/share/icons/hicolor/256x256/apps"

cp -a "$bundle/." "$stage/opt/googleplug2pdf/"
ln -s /opt/googleplug2pdf/googleplug2pdf "$stage/usr/bin/googleplug2pdf"
cp linux/packaging/googleplug2pdf.desktop "$stage/usr/share/applications/googleplug2pdf.desktop"
cp linux/runner/resources/app_icon.png "$stage/usr/share/icons/hicolor/256x256/apps/googleplug2pdf.png"

# Work out package dependencies from the binaries' shared libraries.
work="build/deb/shlibs"
rm -rf "$work"
mkdir -p "$work/debian"
cat > "$work/debian/control" <<EOF
Source: googleplug2pdf

Package: googleplug2pdf
Architecture: any
EOF
mapfile -t elfs < <(find "$stage/opt/googleplug2pdf" -type f \( -name '*.so' -o -name googleplug2pdf \) -printf '%p\n')
abs=()
for e in "${elfs[@]}"; do abs+=("$root/$e"); done
depends="$(cd "$work" && dpkg-shlibdeps -O -l"$root/$stage/opt/googleplug2pdf/lib" --ignore-missing-info "${abs[@]}" 2>/dev/null | sed -n 's/^shlibs:Depends=//p')"
# The player is loaded by the media plugin; name it explicitly too.
depends="${depends:+$depends, }libmpv2 | libmpv1, xdg-utils"

size="$(du -sk "$stage" | cut -f1)"
cat > "$stage/DEBIAN/control" <<EOF
Package: googleplug2pdf
Version: $version
Section: utils
Priority: optional
Architecture: $arch
Installed-Size: $size
Depends: $depends
Maintainer: Locke Huang
Homepage: https://github.com/lockekk/google-plus-viewer
Description: Google+ Archive Viewer
 Read, search, print and export a Google Takeout export of Google+:
 paged viewer with photos, GIFs and videos, statistics, search by
 content or person, printing and PDF export. Everything runs locally.
EOF

mkdir -p dist
out="dist/googleplug2pdf_${version}_${arch}.deb"
fakeroot dpkg-deb --build --root-owner-group "$stage" "$out" >/dev/null
echo "Built $out"
dpkg-deb --info "$out" | sed -n 's/^ \(Depends\|Installed-Size\|Version\):/  \1:/p'
