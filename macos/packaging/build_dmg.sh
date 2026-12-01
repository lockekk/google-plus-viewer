#!/usr/bin/env bash
# Builds dist/Google+_Archive_Viewer-<version>-macos.dmg: the app and an
# Applications link, from a release build.
#
#   macos/packaging/build_dmg.sh            # release build, then package
#   macos/packaging/build_dmg.sh --no-build # package the existing build
#
# The app is not signed with a Developer ID or notarized; it is signed "ad
# hoc", which needs no certificate or keychain. macOS Gatekeeper therefore
# blocks it the first time it is opened after downloading. To open it:
#   - right-click the app in Applications, choose Open, then Open again, or
#   - xattr -dr com.apple.quarantine "/Applications/Google+ Archive Viewer.app"
set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$root"
name="Google+ Archive Viewer"

if [[ "${1:-}" != "--no-build" ]]; then
  # Incremental release builds can keep a stale, tree-shaken icon font
  # (newly used icons draw blank); dropping the asset stamps re-subsets it.
  rm -f .dart_tool/flutter_build/*/*assets.stamp
  flutter build macos --release
fi

built="build/macos/Build/Products/Release/google-plus-viewer.app"
[[ -d "$built" ]] || { echo "No build at $built" >&2; exit 1; }

version="$(sed -n 's/^version: *\([^+ ]*\).*/\1/p' pubspec.yaml)"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
ditto "$built" "$stage/$name.app"
# One consistent ad-hoc signature over the renamed bundle (Apple silicon
# refuses to run unsigned code).
codesign --force --deep --sign - "$stage/$name.app"
ln -s /Applications "$stage/Applications"
cat > "$stage/If macOS blocks the app.txt" <<EOF
$name is not notarized by Apple, so the first time you open it macOS may say
it "can't be opened" or "is damaged". It isn't; it just wasn't signed with a
paid Apple developer certificate.

1. Drag "$name" onto Applications.
2. Either right-click it in Applications, choose Open, then click Open,
   or run this in Terminal:

   xattr -dr com.apple.quarantine "/Applications/$name.app"

After that it opens normally.
EOF

mkdir -p dist
out="dist/Google+_Archive_Viewer-$version-macos.dmg"
rm -f "$out"
hdiutil create -volname "$name" -srcfolder "$stage" -format UDZO -ov "$out" >/dev/null
echo "Built $out ($(du -h "$out" | cut -f1))"
echo
echo "Unsigned: to get past Gatekeeper after installing, right-click the app and choose Open, or run:"
echo "  xattr -dr com.apple.quarantine \"/Applications/$name.app\""
