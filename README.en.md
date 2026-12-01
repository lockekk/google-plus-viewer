[简体中文](README.md) · [繁體中文](README.zh-TW.md) · **English**

<img src="assets/icon/app_icon_source.png" width="128" alt="Google+ Archive Viewer icon">

# Google+ Archive Viewer

Read your old Google+ again.

Google+ closed in 2019. If you saved your posts with Google Takeout, what you have is a zip of thousands of HTML files with broken photo links, impossible to browse. This desktop app opens that zip and turns it into something you can read, search and keep: your posts, photos, videos, comments, events and communities, laid out as clean pages like a book.

It runs on macOS, Linux and Windows, entirely on your computer. Nothing is uploaded. The app speaks Simplified Chinese (the default), Traditional Chinese and English; switch with the language menu on the library screen.

## What you can do with it

- **Read your whole Google+ history** as paged sheets, one or two pages side by side. Photos are sharp, GIFs move, videos and audio play right on the page, and a click opens a photo full size. Posts longer than 20 lines are folded, with "Show more" to open them; one toolbar switch folds or unfolds them all.
- **Find anything.** Search by words (posts, comments, links, places, captions, hashtags) or by person: everything someone wrote, commented on, +1'd, reshared or was invited to. Narrow it to a time range, sort it, and fold the hits about one post into a single row. Every search is kept in a history table. Click any name or hashtag in your posts to search for it.
- **Go back and forth** like in a browser: open a search result, then press Back (or your mouse's back button) to return to the results exactly as you left them. Back stops at the first place you visited instead of closing the archive; the Library button takes you to your archives.
- **See your story in numbers.** Activity over the years with peak days explained, a calendar heatmap, when in the week you posted, streaks and silences, your top posts, the people you talked with most and how that changed, words and hashtags, places, events, circles and communities. Click a chart to jump to those posts, or save the whole page as an image.
- **Keep it tidy.** Hide posts you'd rather not see, show or hide comments, and delete a photo or video you don't want kept; a placeholder takes its place.
- **Print or make PDFs**: one document or everything, split by year, month, section, post type or audience, with a cover and table of contents. Original photo quality is kept, and videos and GIFs can be copied next to the PDFs.
- **Copy text** from any page.

## What it understands

Posts (text, photos, albums, videos, links, reshares, polls, check-ins, community and collection cards), comments, +1s, reshares, who a post was shared with, events (guests, RSVPs, their posts and photos), your activity log (comments and +1s on other people's posts, poll votes), communities, collections, circles, +1'd websites, and photos that no post shows.

It works with Takeouts in any language, reads both the HTML and JSON formats, finds photos whose links Takeout broke, merges exports split into several zips, and shows Google+'s own formatting (`*bold*`, `_italic_`, `-strike-`).

## Getting started

1. Get your Google+ export (a `takeout-….zip`). Takeouts made before April 2019 have it; Google no longer offers Google+ exports.
2. Install the app for your system (see [BUILDING.md](BUILDING.md) to build it):
   - **macOS**: open the `.dmg` and drag the app to Applications. It isn't notarized, so the first time, right-click it and choose **Open** (or run `xattr -dr com.apple.quarantine "/Applications/Google+ Archive Viewer.app"`).
   - **Linux**: install the `.deb`, or run the `.AppImage` (it needs `libmpv2`: `sudo apt install libmpv2`).
   - **Windows**: run the installer, or unzip the portable version.
3. Click **Import zip files…** (or drop the zip on the window). The app shows what's inside and how much space the copy needs, and copies nothing until you confirm. Your zip is only ever read, never changed.
4. Open the archive and start reading. Next time it opens instantly, where you left off.

Press **⌘/** (Ctrl+/ on Linux and Windows) on any screen to see its keyboard shortcuts.

## Privacy

Everything stays on your computer. The app never uploads or downloads anything. (The command-line PDF tool in [BUILDING.md](BUILDING.md) tries to download photos that were never in the export only when you pass `--fetch`.)

## License

MIT for the code (see `LICENSE`). The bundled Noto fonts are under the SIL Open Font License (`assets/fonts/OFL.txt`, `assets/fonts/LICENSE-emoji.txt`).
