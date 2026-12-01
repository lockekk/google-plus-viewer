#!/usr/bin/env bash
# Builds dist/Google+_Archive_Viewer-<version>-<arch>.AppImage from a clean
# release build.
#
#   linux/packaging/build_appimage.sh            # clean build, then package
#   linux/packaging/build_appimage.sh --no-build # package the existing bundle
#
# Same approach as score-cut's scripts/create_appimage.sh: the Flutter
# bundle plus a small AppRun, packed by appimagetool. Video uses the
# system's libmpv (Ubuntu/Debian: libmpv2, Fedora: mpv-libs, Arch: mpv);
# bundling libmpv mixes its codec libraries with the system's and makes
# mpv abort when a video starts. If libmpv is missing, AppRun says which
# package to install.
#
# Downloads appimagetool once into ~/.cache/google-plus-viewer-tools.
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
[[ -x "$bundle/google-plus-viewer" ]] || { echo "No build at $bundle" >&2; exit 1; }

if ! { command -v ldconfig >/dev/null && ldconfig -p || /sbin/ldconfig -p; } 2>/dev/null | grep -q 'libmpv\.so\.[12]'; then
  echo "Warning: libmpv is not installed here (sudo apt install libmpv2); the AppImage still needs it on the PC that runs it." >&2
fi

arch="$(uname -m)"
tools="$HOME/.cache/google-plus-viewer-tools"
tool="$tools/appimagetool-$arch.AppImage"
if [[ ! -x "$tool" ]]; then
  mkdir -p "$tools"
  curl -fL --retry 3 -o "$tool.part" "https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-$arch.AppImage"
  chmod +x "$tool.part"
  mv "$tool.part" "$tool"
fi

version="$(sed -n 's/^version: *\([^+ ]*\).*/\1/p' pubspec.yaml)"
appdir="build/appimage/AppDir"
rm -rf "$appdir"
mkdir -p "$appdir/usr/bin" "$appdir/usr/share/applications" "$appdir/usr/share/icons/hicolor/256x256/apps"

# Flutter's bundle must stay together: the binary finds lib/ and data/ next to it.
cp -a "$bundle/." "$appdir/usr/bin/"
cp linux/packaging/google-plus-viewer.desktop "$appdir/usr/share/applications/"
cp linux/packaging/google-plus-viewer.desktop "$appdir/"
cp linux/runner/resources/app_icon.png "$appdir/usr/share/icons/hicolor/256x256/apps/google-plus-viewer.png"
cp linux/runner/resources/app_icon.png "$appdir/google-plus-viewer.png"
cp linux/runner/resources/app_icon.png "$appdir/.DirIcon"

cat > "$appdir/AppRun" <<'EOF'
#!/bin/sh
# Starts Google+ Archive Viewer from inside the AppImage.
HERE="$(dirname "$(readlink -f "$0")")"
# ldconfig is in /sbin, which isn't on a normal user's PATH on Debian.
LDCONFIG="$(command -v ldconfig || ls /sbin/ldconfig /usr/sbin/ldconfig 2>/dev/null | head -n1)"
have_mpv() {
  if [ -n "$LDCONFIG" ]; then
    "$LDCONFIG" -p 2>/dev/null | grep -q 'libmpv\.so\.[12]'
  else
    ls /usr/lib/libmpv.so.[12]* /usr/lib/*/libmpv.so.[12]* /usr/lib64/libmpv.so.[12]* >/dev/null 2>&1
  fi
}
if ! have_mpv; then
  msg="Google+ Archive Viewer needs libmpv for video playback.

Install it, then start the app again:
  Ubuntu, Debian:  sudo apt install libmpv2
  Fedora:          sudo dnf install mpv-libs
  Arch:            sudo pacman -S mpv"
  if command -v zenity >/dev/null 2>&1; then
    zenity --error --title="Google+ Archive Viewer" --text="$msg" 2>/dev/null
  elif command -v kdialog >/dev/null 2>&1; then
    kdialog --error "$msg" 2>/dev/null
  fi
  echo "$msg" >&2
  exit 1
fi
exec "$HERE/usr/bin/google-plus-viewer" "$@"
EOF
chmod +x "$appdir/AppRun"

mkdir -p dist
out="dist/Google+_Archive_Viewer-$version-$arch.AppImage"
rm -f "$out"
# No FUSE needed: the tool unpacks itself to a temporary folder.
ARCH="$arch" APPIMAGE_EXTRACT_AND_RUN=1 "$tool" --no-appstream "$appdir" "$out" >/dev/null
chmod +x "$out"
echo "Built $out ($(du -h "$out" | cut -f1))"
