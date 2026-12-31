# Page Reader

A Mac app for reading books, English and Japanese, with the translation beside the page. A prototype
in Swift, made to see whether it can take the place of PDF Reader.

```sh
./build-app.sh                                          # .build/Page Reader.app
swift run -c release Probe columns                      # reading and marking a page with two columns
CHECK="<book id> <page> <picture.png>" ".build/Page Reader.app/Contents/MacOS/PageReader"
```

It lists the books of PDF Reader's library, which it only reads.
