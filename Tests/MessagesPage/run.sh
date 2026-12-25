#!/bin/bash
# Walks through the Messages page, in the window and over the local server, with made-up chats.
#   Tests/MessagesPage/run.sh [out-dir]      pictures of the page go to <out-dir>/shots
#   MINE=1 Tests/MessagesPage/run.sh         draws all of your own chats too, and prints counts only
# Needs a logged-in Mac: it uses WebKit. Nothing shows on the screen.
# MESSAGES_PAGE=<folder>: another copy of the page's files, to see the walk fail on a broken one.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$HERE/../.."
OUT="${1:-$(mktemp -d)}"; mkdir -p "$OUT/src" "$OUT/shots"
rm -f "$OUT"/src/*.swift
for f in "$ROOT"/Sources/EphedrineCore/*.swift; do cp "$f" "$OUT/src/core-$(basename "$f")"; done
for f in MessagesFeed MessagesAPI MessagesWindow MessagesServer; do sed 's/^import EphedrineCore$//' "$ROOT/Sources/Ephedrine/$f.swift" > "$OUT/src/$f.swift"; done
swiftc -Onone "$OUT"/src/*.swift "$HERE/main.swift" "$HERE/walk.swift" "$HERE/mine.swift" "$HERE/replies.swift" "$HERE/runs.swift" "$HERE/files.swift" "$HERE/shelf.swift" "$HERE/plans.swift" -o "$OUT/walk"
rm -rf "$OUT/Messages"; cp -R "${MESSAGES_PAGE:-$ROOT/Resources/Messages}" "$OUT/Messages"
status=0
for n in one two three four; do python3 -I "$HERE/chats.py" "$OUT/$n"; done
python3 -I "$HERE/chats.py" "$OUT/five" files
python3 -I "$HERE/chats.py" "$OUT/six" shelf
python3 -I "$HERE/chats.py" "$OUT/seven" plans
"$OUT/walk" "$OUT/one" "$OUT/shots" & window=$!
"$OUT/walk" "$OUT/three" "$OUT/shots" replies & replies=$!
"$OUT/walk" "$OUT/four" "$OUT/shots" runs & runs=$!
"$OUT/walk" "$OUT/five" "$OUT/shots" files & files=$!
"$OUT/walk" "$OUT/six" "$OUT/shots" shelf & shelf=$!
"$OUT/walk" "$OUT/seven" "$OUT/shots" plans & plans=$!
"$OUT/walk" "$OUT/two" "$OUT/shots" browser || status=1
wait $runs || status=1
wait $files || status=1
wait $shelf || status=1
wait $plans || status=1
wait $replies || status=1
wait $window || status=1
if [ -n "${MINE:-}" ]; then   # its own state folder: nothing of yours is marked as seen
    mkdir -p "$OUT/mine/.claude/ephedrine"; ln -sfn "$HOME/.claude/projects" "$OUT/mine/.claude/projects"
    "$OUT/walk" "$OUT/mine" "$OUT/shots" mine || status=1
fi
exit $status
