# Page Reader

A Mac app for reading books, English and Japanese, with the translation beside the page. It is
to take the place of PDF Reader.

```sh
./build-app.sh     # .build/Page Reader Dev.app, for trying things out
./install.sh       # /Applications/Page Reader.app, for reading; raise VERSION first
swift test         # the library, the number check, telling languages
swift run -c release Probe columns     # reading and marking a page with two columns
./check.sh kindle kindle-close "notes 1 9" "summary 1 9" "find 1 9" "marks 1 9" "backup 1 9" "pages 1 9" "aloud 1 9" "ask 1 9" "columns 1 9" "1 3" "2 3"
```

The last one works the app as a reader would, with the mouse and the keys, on two books made up on the spot
(`Sources/Probe/TestBooks.swift`). Leave the Mac alone while it runs.

The two apps are apart on purpose, so that each has only what it needs. "Page Reader Dev" is rebuilt all the
time, has a library of its own, and needs neither the reader's books nor a certificate. "Page Reader" is signed
with the certificate for development on this Mac, so macOS remembers what it may do (read an external disk) from
one version to the next. `install.sh` makes macOS ask for the keychain password: "Allow", not "Always Allow".

The library is `~/Library/Application Support/io.github.mczkzk.page-reader/library.db`. The first start
copies PDF Reader's library there, which is only read. From then on the two go their own ways.

It is backed up into a folder chosen once, at the start and every half hour if something changed: one file a
day, the newest seven kept (`Backup.swift`, `Backups.swift`). The folder's name is in `backup.json` beside the
library. Going back to a backup, also one of PDF Reader, first keeps the library as it is in
`library.before-restore-<time>.bak.db`.

Kindle for Mac is read in a window of its own (`Sources/PageReader/Kindle/`). What it keeps to:

- Only the Kindle window the reader picked in macOS's own chooser is watched, never the whole screen or
  another app, and never another window than the one picked. The Screen Recording permission is not asked for.
- Pictures and the English are not saved, only translations and notes, which quote a few words, found
  again by a fingerprint of their paragraph.
- Reading and translating happen on this Mac.
- The reader can stop it at any time, and it ends when Kindle or the translation is closed. A window that is
  only hidden looks the same as one its app closed, so out of sight for a minute counts as closed.
- If Kindle ever hides its pages from this, that is not to be worked around.

Technical terms and hard English words are explained below the paragraph they are in, for PDF and Kindle. The
AI picks the terms. The words are picked by a list of common words (`HardWords.swift`), for a reader who knows
about 3000, because a small AI picks mostly plain ones. The AI is a model in Ollama on this Mac
(`LocalAI.swift`); one that would run on a server elsewhere is never used.

The chapter being read is summed up above the table of contents, by the same AI, whenever it has nothing to do
for the page on the screen (`Summary.swift`, `ChapterSummary.swift`). Summaries made by PDF Reader are kept.

A passage can be asked about in two ways (`Conversation.swift`, `AskOutside.swift`). A column of its own (Cmd+J)
asks the AI on this Mac. The other opens ChatGPT, Claude or Gemini in the browser, only by the reader's click: the
question is typed in by the link, with the title, the chapter and the words selected, and pictures of the pages are
copied for the reader to paste. The app sends nothing by itself and has no key.

The translation (Cmd+T) and the AI open and close on their own, each by the button at the end of its row
(`Columns.swift`). Once the page on the screen is translated, the rest of the book is translated ahead, which can
be paused (`Ahead.swift`). Closed, nothing is translated.

Reading aloud (`ReadAloud.swift`) uses the voices that come with the Mac.

The word list (`Sources/PageText/Resources/words.txt`) is made from the
[New General Service List](https://www.newgeneralservicelist.com) by Browne, C., Culligan, B. and Phillips, J.,
and is under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/), as theirs is.
