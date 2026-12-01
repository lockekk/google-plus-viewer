#!/usr/bin/env bash
# Builds dist/Google+_Archive_Viewer-<version>-<arch>.AppImage from a clean
# release build.
#
#   linux/packaging/build_appimage.sh            # clean build, then package
#   linux/packaging/build_appimage.sh --no-build # package the existing bundle
#
# libmpv and the codecs it needs are bundled, so videos play without
# installing anything. GTK, graphics, audio and the C/C++ runtime come from
# the system, as every desktop has them and bundled copies often break.
# Runs on distributions at least as new as the one it was built on.
#
# Downloads linuxdeploy once into ~/.cache/googleplug2pdf-tools.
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

arch="$(uname -m)"
tools="$HOME/.cache/googleplug2pdf-tools"
ld="$tools/linuxdeploy-$arch.AppImage"
if [[ ! -x "$ld" ]]; then
  mkdir -p "$tools"
  curl -fL --retry 3 -o "$ld.part" "https://github.com/linuxdeploy/linuxdeploy/releases/download/continuous/linuxdeploy-$arch.AppImage"
  chmod +x "$ld.part"
  mv "$ld.part" "$ld"
fi
# No FUSE needed: the tools unpack themselves to a temporary folder.
export APPIMAGE_EXTRACT_AND_RUN=1

version="$(sed -n 's/^version: *\([^+ ]*\).*/\1/p' pubspec.yaml)"
appdir="build/appimage/AppDir"
rm -rf "$appdir"
mkdir -p "$appdir/usr/lib/googleplug2pdf" "$appdir/usr/share/applications" "$appdir/usr/share/icons/hicolor/256x256/apps"
# Flutter's bundle must stay together: the binary finds lib/ and data/ next to it.
cp -a "$bundle/." "$appdir/usr/lib/googleplug2pdf/"
cp linux/packaging/googleplug2pdf.desktop "$appdir/usr/share/applications/"
cp linux/runner/resources/app_icon.png "$appdir/usr/share/icons/hicolor/256x256/apps/googleplug2pdf.png"

cat > build/appimage/AppRun <<'EOF'
#!/bin/sh
# Starts the app from inside the AppImage, using the libraries bundled in it.
HERE="$(dirname "$(readlink -f "$0")")"
export LD_LIBRARY_PATH="$HERE/usr/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
exec "$HERE/usr/lib/googleplug2pdf/googleplug2pdf" "$@"
EOF
chmod +x build/appimage/AppRun

# Libraries taken from the system instead of bundled.
exclude=(
  'libgtk-3.so*' 'libgdk-3.so*' 'libglib-2.0.so*' 'libgobject-2.0.so*' 'libgio-2.0.so*' 'libgmodule-2.0.so*'
  'libpango*' 'libcairo*' 'libgdk_pixbuf*' 'libatk*' 'libatspi*' 'libepoxy*' 'libharfbuzz*' 'libfontconfig*'
  'libfreetype*' 'libfribidi*' 'libwayland*' 'libxkbcommon*' 'libX*' 'libxcb*' 'libdrm*' 'libgbm*' 'libGL*'
  'libEGL*' 'libGLX*' 'libGLdispatch*' 'libvulkan*' 'libva*' 'libvdpau*' 'libasound*' 'libpulse*'
  'libpipewire*' 'libjack*' 'libsystemd*' 'libdbus*' 'libudev*' 'libstdc++*' 'libgcc_s*'
)
args=()
for e in "${exclude[@]}"; do args+=(--exclude-library "$e"); done

mkdir -p dist
out="dist/Google+_Archive_Viewer-$version-$arch.AppImage"
rm -f "$out"
LDAI_OUTPUT="$out" OUTPUT="$out" "$ld" \
  --appdir "$appdir" \
  --deploy-deps-only "$appdir/usr/lib/googleplug2pdf/googleplug2pdf" \
  --deploy-deps-only "$appdir/usr/lib/googleplug2pdf/lib" \
  --desktop-file "$appdir/usr/share/applications/googleplug2pdf.desktop" \
  --icon-file "$appdir/usr/share/icons/hicolor/256x256/apps/googleplug2pdf.png" \
  --custom-apprun build/appimage/AppRun \
  "${args[@]}" \
  --output appimage
chmod +x "$out"
echo "Built $out ($(du -h "$out" | cut -f1))"
