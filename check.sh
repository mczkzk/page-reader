#!/bin/sh
# Works the app as a reader would, on books made up for it: ./check.sh "marks 1 9" "2 3"
# (book 1 is in English and has 25 pages, book 2 in Japanese and has 8). It is the app for trying
# things out, "Page Reader Dev", which never opens the reader's own library.
# Each is a book's id and a page; with "marks", the tools, page arrangements and
# window sizes; with "find", the contents, searching, links and going back;
# with "notes", the notes on hard English, and with "summary", the chapter's summary, by the real AI; "kindle" alone, reading from another window.
# The window comes to the front and has to stay there: do not click or type meanwhile.
cd "$(dirname "$0")"
work=$(mktemp -d)
failed=0
.build/release/Probe books "$work" || exit 1
for what in "$@"; do
  echo "== $what"
  # Started as from the Finder, or macOS leaves it behind other windows, where it gets no clicks.
  # The last argument keeps macOS from asking, after a crash, whether to open the windows again.
  # Nothing listens at port 9.
  case "$what" in *-off*) port=9 ;; *) port=11434 ;; esac
  open -W -n --env LIBRARY="$work/library.db" --env OLLAMA=$port --env CHECK="$what $work/$(echo "$what" | tr ' ' '-').png" --stdout "$work/out" --stderr "$work/err" ".build/Page Reader Dev.app" --args -ApplePersistenceIgnoreState YES
  cat "$work/out"
  if grep -aq FAILED "$work/out" || ! grep -aq . "$work/out"; then failed=1; fi
  : > "$work/out"
done
echo "Pictures: $work"
exit $failed
