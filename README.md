# Page Reader

A Mac app for reading books, English and Japanese, with the translation beside the page. It is
to take the place of PDF Reader.

```sh
./build-app.sh     # .build/Page Reader.app
swift test         # the library, the number check, telling languages
swift run -c release Probe columns     # reading and marking a page with two columns
./check.sh kindle "notes 2 60" "summary 2 60" "find 2 60" "marks 2 60" "2 150"        # book ids and pages
```

The last one works the app as a reader would, with the mouse and the keys, on a copy of the library.
Leave the Mac alone while it runs.

The library is `~/Library/Application Support/io.github.mczkzk.page-reader/library.db`. The first start
copies PDF Reader's library there, which is only read. From then on the two go their own ways.

Kindle for Mac is read in a window of its own (`Sources/PageReader/Kindle/`). What it keeps to:

- Only the Kindle window the reader picked in macOS's own chooser is watched, never the whole screen or
  another app, and never another window than the one picked. The Screen Recording permission is not asked for.
- Pictures and the English are not saved, only translations and notes, which quote a few words, found
  again by a fingerprint of their paragraph.
- Reading and translating happen on this Mac.
- The reader can stop it at any time, and it ends when Kindle or the translation is closed.
- If Kindle ever hides its pages from this, that is not to be worked around.

Technical terms and hard English words are explained below the paragraph they are in, for PDF and Kindle. The
AI picks the terms. The words are picked by a list of common words (`HardWords.swift`), for a reader who knows
about 3000, because a small AI picks mostly plain ones. The AI is a model in Ollama on this Mac
(`LocalAI.swift`); one that would run on a server elsewhere is never used.

The chapter being read is summed up above the table of contents, by the same AI, whenever it has nothing to do
for the page on the screen (`Summary.swift`, `ChapterSummary.swift`). Summaries made by PDF Reader are kept.

The word list (`Sources/PageText/Resources/words.txt`) is made from the
[New General Service List](https://www.newgeneralservicelist.com) by Browne, C., Culligan, B. and Phillips, J.,
and is under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/), as theirs is.
