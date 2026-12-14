#!/bin/bash
# End-to-end test against a real Rex server, in its own throwaway session.
set -u
P=$(cd "$(dirname "$0")/.." && pwd)
NVIM=${NVIM:-$(command -v nvim)}
DEMO=$(mktemp -d)
DEMO=$(cd "$DEMO" && pwd -P)
mkdir -p "$DEMO/app/api"
echo 'export const a = 1' >"$DEMO/app/api/route.ts"
echo 'export default 1' >"$DEMO/app/page.tsx"
echo 'body{}' >"$DEMO/app/globals.css"

new=$(rex new files-e2e -c "$DEMO" --json) || exit 1
B=$(printf '%s' "$new" | python3 -I -c 'import json,sys;print(json.load(sys.stdin)["initial_windows"][0]["block_ids"][0])')
S=$(rex session inspect "$B" --json | python3 -I -c 'import json,sys;print(json.load(sys.stdin)["session_id"])')
CLOSE=$(mktemp).lua
trap 'rex kill "$S" >/dev/null 2>&1; rm -rf "$DEMO" "$CLOSE"' EXIT

fails=0
labels() { rex block ls -s "$B" --json | python3 -I -c 'import json,sys;print(",".join(sorted(b["label"] for b in json.load(sys.stdin)["blocks"] if b["placement"]=="placed")))'; }
id() { rex block ls -s "$B" --json | python3 -I -c 'import json,sys;print(next((b["block_id"] for b in json.load(sys.stdin)["blocks"] if b["label"]==sys.argv[1] and b["placement"]=="placed"),""))' "$1"; }
screen() { local x; x=$(id "$1"); [ -n "$x" ] && rex capture -s "$B" -b "$x" --trim; }
# key PANE KEY..., type PANE TEXT
key() { local x; x=$(id "$1"); shift; [ -n "$x" ] || return 1; for k in "$@"; do rex send-key -s "$B" -b "$x" "$k"; sleep 0.3; done; }
type_in() { local x; x=$(id "$1"); [ -n "$x" ] || return 1; rex send -s "$B" -b "$x" "$2" </dev/null; sleep 0.3; }
toggle() { rex do "$P/plugin/ctl.lua" -s "$B" -b "$B" --json --args "{\"cmd\":\"toggle\",\"block\":\"$B\",\"plugin\":\"$P\",\"side\":\"${1:-left}\",\"width\":0.3,\"nvim\":\"$NVIM\",\"root\":\"$DEMO\"}" >/dev/null; }
# expect NAME COMMAND: retries for up to 8 seconds.
expect() {
  local name=$1; shift
  for _ in $(seq 32); do "$@" >/dev/null 2>&1 && { echo "ok    $name"; return; }; sleep 0.25; done
  echo "FAIL  $name"; fails=$((fails + 1))
  echo "      panes: $(labels)"
  for p in Explorer Editor; do echo "      --- $p"; screen $p | grep -v '^[~ ]*$' | head -12 | sed 's/^/      /'; done
}
shows() { screen "$1" | grep -qF -- "$2"; }
lacks() { screen "$1" | grep -q . && ! shows "$1" "$2"; }
lacks_disk() { ! grep -q -- "$1" "$DEMO/app/api/route.ts"; }
panes() { [ "$(labels)" = "$1" ]; }
# Puts the tree cursor on row N (1 is the project name) and presses a key.
row() { key Explorer g g; for _ in $(seq 2 "$1"); do key Explorer j; done; key Explorer "$2"; }

toggle
expect "explorer opens" shows Explorer app
row 2 enter; row 3 enter; row 4 enter
expect "file opens in the empty shell" shows shell 'export const a'
expect "no extra pane" panes Explorer,shell
type_in shell ':q'; key shell enter
expect "quitting returns to the shell" lacks shell 'export const a'

# With the shell busy, the editor gets a pane of its own.
type_in shell 'sleep 600'; key shell enter; sleep 1
row 4 enter
expect "busy shell is left alone" shows Editor 'export const a'
expect "a third pane is added" panes Editor,Explorer,shell

type_in Editor 'Aunsaved-work'; key Editor escape
expect "unsaved file is listed" shows Explorer UNSAVED
row 6 enter
expect "another file replaces it in the same pane" shows Editor 'export default'
expect "unsaved file stays listed" shows Explorer UNSAVED

row 5 s
expect "open to the side adds a third pane" panes 'Editor,Explorer,Side editor,shell'

toggle
expect "toggle hides only the explorer" panes 'Editor,Side editor,shell'
toggle right
expect "open folders come back" shows Explorer route.ts

# Close the editor the way the app does: the pane is held for undo, still running.
close_like_app() {
  cat >"$CLOSE" <<'LUA'
assert(rex.session.attach{})
assert(rex.call("block.close", { session_id = rex.session_id, block_id = rex.args.block, undoable = true }))
rex.sleep(tonumber(rex.args.hold))
LUA
  rex do --timeout 60s "$CLOSE" -s "$B" -b "$B" "block=$(id Editor)" hold=12 &
}
sleep 5 # let Neovim write its swap file
close_like_app
expect "editor pane closed" panes 'Explorer,Side editor,shell'
expect "file on disk is untouched" lacks_disk unsaved-work
row 4 enter
expect "closed editor's unsaved edits come back" shows Editor 'unsaved-work'
expect "no error in the explorer" lacks Explorer 'rex-files:'
expect "no swap prompt" lacks Editor E325
wait

# Closed again with another file in front, and left until Rex ends the process.
row 6 enter; expect "switch files" shows Editor 'export default'
sleep 5; close_like_app; wait; sleep 2
expect "unsaved file stays listed after the pane is gone" shows Explorer UNSAVED
expect "file on disk is still untouched" lacks_disk unsaved-work
row 6 enter
expect "asked-for file is shown" shows Editor 'export default'
row 4 enter
expect "the unsaved one is restored too" shows Editor 'unsaved-work'

type_in Editor ':w'; key Editor enter
expect "saving writes the file" grep -q unsaved-work "$DEMO/app/api/route.ts"
expect "unsaved section clears" lacks Explorer UNSAVED

echo 'changed by an agent' >"$DEMO/app/api/route.ts"
expect "outside edits show up" shows Editor 'changed by an agent'

echo "$fails failed"
exit $((fails > 0))
