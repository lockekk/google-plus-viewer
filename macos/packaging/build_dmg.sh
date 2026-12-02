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
#   - run xattr -dr com.apple.quarantine "/Applications/Google+ Archive Viewer.app"
#     once in Terminal, or
#   - try to open it once, then click Open Anyway in System Settings >
#     Privacy & Security. (Right-click > Open no longer works on macOS 15+.)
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

To unblock it (once only):

1. Drag "$name" onto Applications.
2. Open Terminal: press Command-Space, type Terminal, and press Return.
3. Copy this whole line, paste it into the Terminal window, and press Return:

   xattr -dr com.apple.quarantine "/Applications/$name.app"

4. If nothing is printed, it worked. Open the app as usual.

If Terminal says "No such file", the app isn't in Applications yet: do
step 1 first, then run the line again. The command doesn't need a password.

Without Terminal: try to open the app once, then go to System Settings >
Privacy & Security and click "Open Anyway" near the bottom.
EOF

mkdir -p dist
out="dist/Google+_Archive_Viewer-$version-macos.dmg"
rm -f "$out"
hdiutil create -volname "$name" -srcfolder "$stage" -format UDZO -ov "$out" >/dev/null
echo "Built $out ($(du -h "$out" | cut -f1))"
echo
echo "Unsigned: to get past Gatekeeper after installing, run this once in Terminal (or use Open Anyway in System Settings > Privacy & Security):"
echo "  xattr -dr com.apple.quarantine \"/Applications/$name.app\""
