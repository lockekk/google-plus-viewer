# Google+ Archive Viewer (googleplug2pdf)

A desktop app that turns a **Google Takeout export of Google+** into something you can actually read again: a fast, paged, PDF-like viewer where photos stay sharp, GIFs animate and videos play in place, plus search, statistics, printing and PDF export.

Google+ closed in 2019. Its Takeout export is thousands of dated HTML files with broken photo links. This app reads them without changing them and lays everything out cleanly.

## What it does

- **Import** one or more Takeout `.zip` files (or an extracted folder). It shows what's inside first (posts per year, photos, events, how much disk space the copy needs) and copies nothing until you confirm. Your zip files are only ever read.
- **Library**: imported archives are kept on disk and open instantly next time. Your hidden posts and view settings are remembered.
- **Viewer**: paged sheets like a PDF, with zoom, page numbers, go-to-page, an outline of years and months, and search across everything. Videos and audio play on the page, GIFs animate, and clicking a photo opens it full size.
- **Hide any post** with one click. Hidden posts become a slim bar (or disappear entirely) and are left out of printing and export.
- **Statistics**: activity over time with peak days and events marked, a calendar heatmap, a weekday × hour punch card, streaks and silences, busiest days, peak detection with what each peak was about, post types and audiences over the years, engagement per post, top posts, the people you interacted with (and how that changed year by year), words and hashtags, shared websites, writing length, photos and videos per year, check-in places, events and RSVPs, circles and communities. Click a chart to jump to those posts.
- **Print** a document or a page range through the system print dialog.
- **Export PDF**: one file, or split by section, year, month, post type or audience, with size-limited parts for big archives. Options for paper size, photo quality (original JPEG bytes are embedded unchanged), cover, table of contents, and copying videos and GIFs next to the PDFs.

## What it understands

Posts (text, photos, albums, videos, links, reshares, polls, check-ins, community and collection cards), comments, +1s, reshares, audiences (public, circles, communities, collections, people), events (guests, RSVPs, the event's own posts and photos), activity logs (your comments on other people's posts, +1s, poll votes), communities, collections, circles, +1'd websites, and photos that no post shows.

It recognizes files by their content, not by English folder names, so Takeouts exported in other languages work. HTML and JSON post formats are both read. Photos whose links Takeout broke are found by their file ID. Exports split into several zips are merged, and duplicates are removed.

## Build

Requires Flutter 3.47 or later.

```sh
flutter pub get
flutter run -d macos        # or -d linux, -d windows
flutter build macos
```

### Linux

Tested on Ubuntu 26.04 (x86_64). Install the desktop toolchain and libmpv, then build:

```sh
sudo apt install clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libmpv-dev
flutter build linux        # build/linux/x64/release/bundle/googleplug2pdf
```

The library is kept in `~/.local/share/com.lockekk.googleplug2pdf/Library`. Printing uses the GTK print dialog, and video uses [media_kit](https://github.com/media-kit/media-kit) with `libmpv`. The first build downloads PDFium for the printing plugin, so it needs internet access.

Packages, written to `dist/` (each starts with a clean build):

```sh
linux/packaging/build_deb.sh        # googleplug2pdf_<version>_amd64.deb: /opt/googleplug2pdf, menu entry, apt pulls in GTK and libmpv
linux/packaging/build_appimage.sh   # Google+_Archive_Viewer-<version>-x86_64.AppImage
```

The AppImage script downloads [appimagetool](https://github.com/AppImage/appimagetool) once into `~/.cache/googleplug2pdf-tools`. The AppImage uses the system's libmpv (`sudo apt install libmpv2`); if it's missing, the AppImage says which package to install. It runs on distributions at least as new as the one it was built on.

### Windows

Needs Flutter with Windows desktop support (Visual Studio 2022 with "Desktop development with C++"). In PowerShell:

```powershell
flutter build windows                                            # build\windows\x64\runner\Release\googleplug2pdf.exe
powershell -ExecutionPolicy Bypass -File windows\packaging\build_windows.ps1
```

The script writes a portable zip to `dist\` (with the Visual C++ runtime included) and, if [Inno Setup 6](https://jrsoftware.org/isinfo.php) is installed, an installer. The library is kept in `%APPDATA%\com.lockekk\Google+ Archive Viewer\Library`. Paths longer than 260 characters are supported, and file names Windows can't store (trailing dots, `CON`, `:` and similar) are renamed when importing.

### Command-line export

```sh
dart run bin/gplus2pdf.dart takeout-….zip                 # preview the plan, write nothing
dart run bin/gplus2pdf.dart --split section,year --yes takeout-….zip
```

Run with `--help` for all options.

## Privacy

Everything runs locally. The app never uploads anything, and it never downloads anything unless you turn on "fetch online images". Never commit your Takeout archive or generated PDFs to a repository; `.gitignore` excludes `*.zip` and `*.pdf`.

## Development

```sh
flutter test     # unit tests use small synthetic files, never a real export
dart analyze
```

Code layout:

- `lib/core/`: pure Dart, with no Flutter. It covers the zip reader, sources, parsers, model, planner, statistics, library, and the PDF renderer (`render/`).
- `lib/viewer/`: the native paged viewer, which measures blocks, packs them into pages, and draws media tiles.
- `lib/app/`: screens and the session state.

## License

MIT for the code (see `LICENSE`). The bundled Noto fonts are under the SIL Open Font License (`assets/fonts/OFL.txt`, `assets/fonts/LICENSE-emoji.txt`).
