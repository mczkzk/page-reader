<p align="center">
  <img src="Resources/icon.png" alt="Page Reader" width="128">
</p>

<h1 align="center">Page Reader</h1>

A Mac app for reading books, PDF and Kindle, with the Japanese translation beside the page. Translation, notes, summaries and quick questions run on your own Mac, so the book never leaves it unless you press a button to ask an outside AI.

The interface is in Japanese. It takes the place of [PDF Reader](https://github.com/mczkzk/pdf-reader), and is written anew in Swift.

## Features

- **Translation beside the page** - Sentence by sentence. Pointing at a sentence on either side marks the other. Saved per page, and the rest of the book is translated ahead
- **Notes on hard English** - Technical terms and difficult words are explained below the paragraph they are in
- **Chapter summaries** - The chapter being read is summed up above the table of contents
- **Ask about the page** - Quick questions to the AI on your Mac, about selected words or the page
- **Ask an outside AI** - Hand a page, several pages or framed parts to ChatGPT, Claude or Gemini as pictures. Only when you press the button
- **Kindle for Mac** - Translates the page Kindle shows and follows as you turn pages. You pick the Kindle window in macOS's own chooser, so no Screen Recording permission is needed. Pictures and the English text are not saved
- **Annotations** - Highlighter, pen, sticky notes, eraser, undo and redo, bookmarks, and a list of everything you marked
- **Reading aloud** - With the Mac's own voices, the sentence being read marked on the page
- **Getting around** - Search, thumbnails, table of contents, links, going back after a jump, and the page numbers printed in the book
- **Library** - Books are referenced, not copied. Reading position, backup and restore, and an automatic daily backup

## How local it is

- No telemetry, and no requests of its own to the internet
- The app itself only talks to [Ollama](https://ollama.com/) at `http://127.0.0.1:11434`. Models that Ollama would run on a server elsewhere are never offered
- Your library (annotations, translations, summaries) is one SQLite file in `~/Library/Application Support/io.github.mczkzk.page-reader/`

## Setup

**Requirements**: macOS 26 or later, and Xcode with Swift 6

There is no download. Build it on your Mac and copy it to Applications:

```sh
./build-app.sh daily
ditto ".build/Page Reader.app" "/Applications/Page Reader.app"
```

With a certificate for development from Apple in your keychain, use `./install.sh` instead. macOS then remembers the permissions of the app from one version to the next.

Translation uses macOS itself. Download English and Japanese under System Settings > General > Language & Region > Translation Languages. Notes, summaries and questions need [Ollama](https://ollama.com/) with a model:

```sh
ollama pull qwen3:8b    # the model the app was built with; any other can be chosen in the AI column
```

Reading, searching and annotating work without either.

### Shortcuts

| Key | Action |
|-----|--------|
| Cmd+F / Cmd+G | Search / next result |
| Cmd+Option+G | Go to a page by its number |
| Cmd+[ / Cmd+] | Back / forward after a jump |
| Cmd+D | Bookmark the page |
| Cmd+\ | Left column (library, pages, contents, search, notes) |
| Cmd+T | Translation column |
| Cmd+J | AI column |
| Cmd+Shift+K | Translate the Kindle window |
| Cmd++ / Cmd+- / Cmd+0 / Cmd+9 | Zoom in / out / 100% / fit the window |
| Cmd+Z / Cmd+Shift+Z | Undo / redo an annotation |

## Development

How it is built, checked and put together is in [DEVELOPMENT.md](DEVELOPMENT.md).

## Icon

An open book with "A" on one page and "あ" on the other. The source is [`Resources/icon.svg`](Resources/icon.svg). The letters are outlines of Noto Sans JP (SIL Open Font License 1.1).

## License

[MIT](LICENSE), except for the word list.

The word list (`Sources/PageText/Resources/words.txt`) is made from the
[New General Service List](https://www.newgeneralservicelist.com) by Browne, C., Culligan, B. and Phillips, J.,
and is under
[CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/), as theirs is.
