#!/bin/bash

# Google+ Archive Viewer build & task runner (macOS and Linux).
# Windows: run_task.bat.
#
#   ./run_task.sh            # menu
#   ./run_task.sh <task>     # one task, e.g. ./run_task.sh test, ./run_task.sh dmg

cd "$(dirname "$0")" || exit 1

# Ensure flutter is in path
if [ -d "$HOME/.local/flutter/bin" ]; then
    export PATH="$HOME/.local/flutter/bin:$PATH"
fi

OS_NAME=$(uname -s)
APP_NAME="Google+ Archive Viewer"
VERSION=$(sed -n 's/^version: *\([^+ ]*\).*/\1/p' pubspec.yaml)

format_duration() {
    local elapsed="$1"
    printf "%dm %02ds" $((elapsed / 60)) $((elapsed % 60))
}

# Flutter re-subsets the icon fonts only when pubspec.yaml or the fonts
# change, so an incremental release build that starts using a new icon ships
# a font without its glyph and the icon draws blank. Dropping the asset
# stamps makes every build subset the fonts again.
reset_icon_font_subset() {
    rm -f .dart_tool/flutter_build/*/*assets.stamp
}

host_device() {
    if [ "$OS_NAME" = "Darwin" ]; then echo macos; else echo linux; fi
}

require_os() {
    if [ "$OS_NAME" != "$1" ]; then
        echo "Error: $2 can only be built on $3."
        return 1
    fi
}

process_input() {
    local input_lower
    input_lower=$(echo "$1" | tr '[:upper:]' '[:lower:]')

    case "$input_lower" in
        1|"run"|"release")
            echo "--- BUILDING & RUNNING ($(host_device), RELEASE) ---"
            reset_icon_font_subset
            flutter run --release -d "$(host_device)" || { echo "Build or run failed."; return 1; }
            ;;
        1d|"debug")
            echo "--- RUNNING ($(host_device), DEBUG, hot reload with r) ---"
            flutter run -d "$(host_device)" || { echo "Run failed."; return 1; }
            ;;
        2|"clean")
            echo "--- CLEANING PROJECT ---"
            flutter clean && flutter pub get || return 1
            echo "Clean complete."
            ;;
        3|"test")
            echo "--- TESTS AND ANALYZER ---"
            flutter test || { echo "Tests failed."; return 1; }
            dart analyze lib test bin tool || { echo "Analyzer found problems."; return 1; }
            ;;
        4|"build")
            echo "--- BUILDING $(host_device | tr '[:lower:]' '[:upper:]') (RELEASE) ---"
            reset_icon_font_subset
            flutter build "$(host_device)" --release || { echo "Release build failed."; return 1; }
            if [ "$OS_NAME" = "Darwin" ]; then
                echo "Output: build/macos/Build/Products/Release/google-plus-viewer.app"
            else
                echo "Output: build/linux/x64/release/bundle/google-plus-viewer"
            fi
            ;;
        5|"linux")
            require_os Linux "DEB / AppImage" Linux || return 1
            echo "1) Build DEB package"
            echo "2) Build AppImage"
            echo "3) Both"
            read -p "Select Linux package: " linux_choice
            case "$linux_choice" in
                1) process_input "deb" || return 1 ;;
                2) process_input "appimage" || return 1 ;;
                3) process_input "deb" && process_input "appimage-nobuild" || return 1 ;;
                *) echo "Invalid Linux selection: $linux_choice"; return 1 ;;
            esac
            ;;
        "deb")
            require_os Linux "DEB" Linux || return 1
            echo "--- BUILDING DEB ---"
            bash linux/packaging/build_deb.sh || return 1
            ;;
        "appimage")
            require_os Linux "AppImage" Linux || return 1
            echo "--- BUILDING APPIMAGE ---"
            bash linux/packaging/build_appimage.sh || return 1
            ;;
        "appimage-nobuild")
            bash linux/packaging/build_appimage.sh --no-build || return 1
            ;;
        6|"dmg")
            require_os Darwin "DMG" macOS || return 1
            echo "--- BUILDING DMG (macOS, unsigned) ---"
            bash macos/packaging/build_dmg.sh || return 1
            ;;
        6i|"dmg-install")
            require_os Darwin "DMG" macOS || return 1
            process_input "dmg" || return 1
            local dmg_file="dist/Google+_Archive_Viewer-${VERSION}-macos.dmg"
            local mount_dir
            echo "--- INSTALLING $dmg_file TO /Applications ---"
            osascript -e "quit app \"$APP_NAME\"" 2>/dev/null
            mount_dir=$(mktemp -d)
            if ! hdiutil attach -nobrowse -readonly -mountpoint "$mount_dir" "$dmg_file" >/dev/null; then
                echo "Error: could not mount $dmg_file"
                return 1
            fi
            rm -rf "/Applications/$APP_NAME.app" &&
                ditto "$mount_dir/$APP_NAME.app" "/Applications/$APP_NAME.app"
            local install_status=$?
            hdiutil detach "$mount_dir" -quiet
            rmdir "$mount_dir" 2>/dev/null
            [ "$install_status" -eq 0 ] || { echo "Install failed."; return 1; }
            # Copied from a local disk image it isn't quarantined, but clear it
            # anyway so Gatekeeper never blocks the unsigned app.
            xattr -dr com.apple.quarantine "/Applications/$APP_NAME.app" 2>/dev/null
            echo "Installed /Applications/$APP_NAME.app"
            ;;
        7|"gatekeeper")
            echo "The DMG is not notarized, so macOS blocks the app the first time it opens."
            echo "To unblock it, run this once in Terminal:"
            echo "  xattr -dr com.apple.quarantine \"/Applications/$APP_NAME.app\""
            echo "Or try to open it once, then click Open Anyway in System Settings > Privacy & Security."
            echo "(Right-click > Open no longer gets past Gatekeeper on macOS 15 and later.)"
            ;;
        q|"quit"|"exit")
            echo "Exiting..."
            return 1
            ;;
        *)
            echo "Invalid selection: $1"
            ;;
    esac
    return 0
}

run_timed_task() {
    local start_time=$SECONDS
    process_input "$@"
    local status=$?
    case "$1" in
        q|quit|exit|7|gatekeeper) return "$status" ;;
    esac
    printf "Task time: "
    format_duration $((SECONDS - start_time))
    printf "\n"
    return "$status"
}

# If argument supplied, run it and exit
if [ "$#" -gt 0 ]; then
    run_timed_task "$@"
    exit $?
fi

# Interactive mode
while true; do
    echo ""
    echo "=================================================="
    echo "     Google+ Archive Viewer Build & Task Runner   "
    echo "=================================================="
    echo "  1)  Build & Run (Release)"
    echo "  1d) Run (Debug, hot reload)"
    echo "  2)  Clean (flutter clean & pub get)"
    echo "  3)  Test (flutter test & dart analyze)"
    echo "  4)  Build Release ($(host_device))"
    echo "  5)  Linux packages (DEB / AppImage)"
    echo "  6)  DMG (macOS, unsigned)"
    echo "  6i) DMG (macOS, unsigned) + install to /Applications"
    echo "  7)  How to open the unsigned macOS app (Gatekeeper)"
    echo "  q)  Quit"
    echo "  Windows: run_task.bat"
    echo ""
    read -p "Select a task (1-7 or q): " input

    case "$input" in
        q|Q|quit|exit) break ;;
    esac
    run_timed_task "$input"
done
