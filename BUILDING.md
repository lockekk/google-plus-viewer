# Building Google+ Archive Viewer

Requires Flutter 3.47 or later.

```sh
flutter pub get
flutter run -d macos        # or -d linux, -d windows
```

Release builds and packages start from `flutter clean`: incremental release builds can keep a stale, tree-shaken icon font, which leaves newly used icons blank.

## Task runner

`run_task.sh` (macOS, Linux) and `run_task.bat` (Windows) wrap the usual tasks, like score-cut's. Run with no argument for a menu, or name a task:

| Task | `run_task.sh` | `run_task.bat` |
|---|---|---|
| Build & run (release) | `1` / `run` | `1` / `run` |
| Run (debug, hot reload) | `1d` / `debug` | `1d` / `debug` |
| Run the last build | | `1n` / `launch` |
| Clean (`flutter clean` + `pub get`) | `2` / `clean` | `2` / `clean` |
| Tests and analyzer | `3` / `test` | `3` / `test` |
| Release build for this OS | `4` / `build` | `4` / `build` |
| Linux .deb / AppImage (on Linux) | `5`, `deb`, `appimage` | |
| macOS .dmg, unsigned (on macOS) | `6` / `dmg` | |
| .dmg and install to /Applications | `6i` / `dmg-install` | |
| How to open the unsigned Mac app | `7` / `gatekeeper` | |
| Windows portable zip + installer | | `5` / `pack` |

Packages go to `dist/`. Release builds drop Flutter's asset stamps first: an incremental release build can keep a stale, tree-shaken icon font, which leaves newly used icons blank.

## macOS

```sh
flutter build macos             # build/macos/Build/Products/Release/google-plus-viewer.app
macos/packaging/build_dmg.sh    # dist/Google+_Archive_Viewer-<version>-macos.dmg
```

The DMG holds "Google+ Archive Viewer.app", an Applications link and a short note. The app is signed ad hoc, not with a Developer ID, and isn't notarized, so no certificate or keychain is needed to build it. Gatekeeper blocks it the first time it's opened after downloading. To unblock it, run this once in Terminal:

```sh
xattr -dr com.apple.quarantine "/Applications/Google+ Archive Viewer.app"
```

Or try to open the app once, then click **Open Anyway** in System Settings → Privacy & Security. Right-clicking the app and choosing **Open** no longer gets past Gatekeeper on macOS 15 and later. The README walks users through these steps.

The library is kept in `~/Library/Application Support/com.lockekk.googleplusviewer/Library`. Versions before the rename to google-plus-viewer used the id `com.lockekk.googleplug2pdf`; on first start the app moves that folder (and a moved library's location) across.

## Linux

Tested on Ubuntu 26.04 (x86_64). Install the desktop toolchain and libmpv, then build:

```sh
sudo apt install clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libmpv-dev
flutter build linux         # build/linux/x64/release/bundle/google-plus-viewer
```

The library is kept in `~/.local/share/com.lockekk.googleplusviewer/Library` (moved from `com.lockekk.googleplug2pdf` on first start, with the settings). Printing uses the GTK print dialog, and video uses [media_kit](https://github.com/media-kit/media-kit) with libmpv. The first build downloads PDFium for the printing plugin, so it needs internet access.

Packages, written to `dist/` (each starts with a clean build; `--no-build` packages the existing build):

```sh
linux/packaging/build_deb.sh        # google-plus-viewer_<version>_amd64.deb
linux/packaging/build_appimage.sh   # Google+_Archive_Viewer-<version>-x86_64.AppImage
```

- **.deb**: installs to `/opt/google-plus-viewer` with a `google-plus-viewer` command, a menu entry and an icon. Its dependencies (GTK, libmpv, …) come from `dpkg-shlibdeps`, so apt installs them.
- **AppImage**: the Flutter bundle and an `AppRun`, packed by [appimagetool](https://github.com/AppImage/appimagetool) (downloaded once into `~/.cache/google-plus-viewer-tools`), the same way as score-cut's `scripts/create_appimage.sh`. It uses the system's libmpv; when that's missing, it says which package to install. A bundled libmpv mixed its codec libraries with the system's and aborted when a video started. It runs on distributions at least as new as the one it was built on.

## Windows

Needs Flutter with Windows desktop support: Visual Studio 2022 with "Desktop development with C++", or, without the IDE, [Build Tools for Visual Studio 2022](https://aka.ms/vs/17/release/vs_BuildTools.exe) with its "Desktop development with C++" workload. `run_task.bat` finds either. In PowerShell:

```powershell
flutter build windows                                            # build\windows\x64\runner\Release\google-plus-viewer.exe
powershell -ExecutionPolicy Bypass -File windows\packaging\build_windows.ps1
```

The script writes a portable zip to `dist\`, with the Visual C++ runtime included, and an installer when [Inno Setup 6](https://jrsoftware.org/isinfo.php) is installed (`winget install JRSoftware.InnoSetup`). The library is kept in `%APPDATA%\com.lockekk\Google+ Archive Viewer\Library`. Paths longer than 260 characters are supported, and file names Windows can't store (trailing dots or spaces, `CON`, `:` and similar) are renamed when importing.

## Command-line export

```sh
dart run bin/gplus2pdf.dart takeout-….zip                 # preview the plan, write nothing
dart run bin/gplus2pdf.dart --split section,year --yes takeout-….zip
```

Run with `--help` for all options.

## Development

```sh
flutter test     # unit tests use small synthetic files, never a real export
dart analyze
```

Never commit a Takeout archive or generated PDFs; `.gitignore` excludes `*.zip`, `*.pdf` and `dist/`.

Code layout:

- `lib/core/`: pure Dart, with no Flutter: zip reader, sources, parsers, model, planner, search, statistics, library, and the PDF renderer (`render/`).
- `lib/l10n/`: the app's text in 简体中文 (the default), 繁體中文 and English; pure Dart too, so the command-line tools use it (they follow `LANG`).
- `lib/viewer/`: the native paged viewer, which measures blocks, packs them into pages, and draws media tiles.
- `lib/app/`: screens, the session state (including Back/Forward history) and keyboard shortcuts.
- `run_task.sh`, `run_task.bat`: task runners; `macos/packaging/`, `linux/packaging/`, `windows/packaging/`: package scripts.
- `tool/`: developer tools (`search_check.dart` runs a search against a library).

### Languages

All text the app shows is in `lib/l10n/app_en.arb` (the template, which declares placeholders), `app_zh.arb` (简体中文) and `app_zh_TW.arb` (繁體中文). Code uses it through the global `tr` (`tr.search`, `tr.countPosts(n)`), so non-widget code and isolates can too. After changing the .arb files, regenerate the Dart class and commit both:

```sh
dart run tool/gen_strings.dart   # writes lib/l10n/strings.dart
```

`flutter test` fails when `strings.dart` is out of date or a language lacks a string. Post types and audience names are stored in English (View options filter on them); `typeLabel()` and `audienceLabel()` translate them for display.

### Dev harness

With `GP2P_DEV_DIR=<dir>` set, the app reads one command at a time from `<dir>/cmd` and can save screenshots of itself, so layouts can be checked from scripts; see `lib/app/dev_harness.dart` for the commands. `GP2P_OPEN=1` opens the newest archive at launch, and `GP2P_LIBRARY=<dir>` uses another library folder (for example a copy to test deleting on). On macOS, `GP2P_WINDOW=1600x1000` opens the window at that size, for screenshots. The harness `theme light|dark|system`, `lang zh|zh_TW|en` and `prefs` / `prefs close` commands switch the theme and language and open Preferences; note that the harness also runs whatever is left in `<dir>/cmd` when the app starts, so clear it first.
