[简体中文](README.md) · [繁體中文](README.zh-TW.md) · **English**

<img src="assets/icon/app_icon_source.png" width="96" alt="Google+ Archive Viewer icon">

# Google+ Archive Viewer

A desktop app for browsing, searching and exporting the Google+ data in a Google Takeout export. Runs on macOS, Linux and Windows; everything is processed locally.

## Screenshots

<table>
<tr>
<td width="50%"><img src="docs/screenshots/en-dual.jpg" alt="Two-page reading"><br><sub>Two-page reading</sub></td>
<td width="50%"><img src="docs/screenshots/en-dark.jpg" alt="Dark theme"><br><sub>Dark theme</sub></td>
</tr>
<tr>
<td width="50%"><img src="docs/screenshots/en-single.jpg" alt="Single page with the document list"><br><sub>Single page with the document list</sub></td>
<td width="50%"><img src="docs/screenshots/en-prefs.jpg" alt="Preferences"><br><sub>Preferences</sub></td>
</tr>
<tr>
<td width="50%"><img src="docs/screenshots/en-home.png" alt="Library"><br><sub>Library</sub></td>
<td width="50%"><img src="docs/screenshots/en-stats2.png" alt="Posting hours and post types"><br><sub>Posting hours and post types</sub></td>
</tr>
</table>

<img src="docs/screenshots/en-stats1.png" alt="Statistics overview">
<p><sub>Statistics overview</sub></p>

## Features

- **Reading**: paged layout, one or two pages side by side; photos, GIFs, video and audio play in place; long posts fold.
- **Search**: by content or by person, with a date range and sort order; search history and back/forward navigation.
- **Statistics**: activity timeline with peak days, calendar heatmap, posting hours, most active contacts, frequent words and hashtags, places and events.
- **Export**: print or create PDFs split by year, month, section, post type or audience, with a cover and table of contents.
- **Curation**: hide posts and delete individual photos or videos; the original zip files are never modified.
- **Preferences**: light, dark or automatic theme; Simplified Chinese, Traditional Chinese and English.

## Supported data

Posts (text, photos, albums, videos, links, reshares, polls, check-ins), comments, +1s, reshares, audiences, events, the activity log, communities, collections, circles and +1s on websites. Takeouts in any language are supported, in both HTML and JSON format; exports split across several zips are merged, and photos with broken links are recovered.

## Installation

You need a Google+ export from Google Takeout made before April 2019 (`takeout-….zip`).

- **macOS**: open the `.dmg` and drag the app to Applications. The app isn't notarized, so macOS blocks it the first time it opens. To unblock it with Terminal (once only):
  1. Open Terminal: press ⌘ + Space, type `Terminal`, and press Return.
  2. Copy this whole line, paste it into the Terminal window, and press Return:
     ```
     xattr -dr com.apple.quarantine "/Applications/Google+ Archive Viewer.app"
     ```
  3. If nothing is printed, it worked: open the app as usual. If it says `No such file`, the app isn't in Applications yet: drag it there first, then run the line again.

  Without Terminal: try to open the app once, then go to **System Settings** → **Privacy & Security** and click **Open Anyway** near the bottom.
- **Linux**: install the `.deb`, or run the `.AppImage` (requires `libmpv2`).
- **Windows**: run the installer, or use the portable build.

Choose **Import zip files** in the app; after confirmation the data is copied into a local library and opens without the original files. See [BUILDING.md](BUILDING.md) to build from source.

## Privacy

The app neither uploads nor downloads any data.

## License

MIT for the code (see `LICENSE`). The bundled Noto fonts are under the SIL Open Font License (`assets/fonts/OFL.txt`, `assets/fonts/LICENSE-emoji.txt`).
