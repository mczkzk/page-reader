# Page Reader

A Mac app for reading books, English and Japanese, with the translation beside the page. A prototype
in Swift, made to see whether it can take the place of PDF Reader.

```sh
./build-app.sh     # .build/Page Reader.app
swift test         # the library, the number check, telling languages
swift run -c release Probe columns     # reading and marking a page with two columns
./check.sh "find 2 60" "marks 2 60" "2 150"        # book ids and pages
```

The last one works the app as a reader would, with the mouse and the keys, on a copy of the library.
Leave the Mac alone while it runs.

The library is `~/Library/Application Support/io.github.mczkzk.page-reader/library.db`. The first start
copies PDF Reader's library there, which is only read. From then on the two go their own ways.
