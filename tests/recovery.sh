#!/bin/bash
# Unsaved edits must survive an editor being hung up, any number of times.
# Needs only Neovim.
set -u
P=$(cd "$(dirname "$0")/.." && pwd)
W=$(mktemp -d "${TMPDIR:-/tmp}/rexfiles-rec.XXXXXX") || exit 1
W=$(cd "$W" && pwd -P) && cd "$W" || exit 1
export XDG_STATE_HOME="$W/state"
mkdir dir
echo original >f.ts
fails=0

# run TAG [nvim arguments]: opens f.ts, then records its first line.
run() {
  local tag=$1; shift
  REXFILES_DIR="$W/dir" REXFILES_SLOT=main nvim --headless -i NONE \
    --cmd "luafile $P/nvim/editor.lua" -c 'sleep 800m' "$@" \
    -c "lua vim.fn.writefile({ vim.api.nvim_get_current_line() }, '$W/$tag')" \
    -c 'lua vim.uv.kill(vim.uv.os_getpid(), "sighup") vim.wait(3000)' -- f.ts >/dev/null 2>&1
}
expect() {
  if [ "$(cat "$2" 2>/dev/null)" = "$3" ]; then echo "ok    $1"
  else echo "FAIL  $1: got '$(cat "$2" 2>/dev/null)'"; fails=$((fails + 1)); fi
}

run first -c 'set swapfile' -c 'normal Aedited'
for n in 1 2 3; do
  run "again$n"
  expect "edits restored after close $n" "again$n" originaledited
done
expect "file on disk is untouched" f.ts original

# The explorer reads this list: kept after a hang-up, cleared by a quit.
grep -q '"modified":true' dir/main.json 2>/dev/null && listed=yes || listed=no
echo "$listed" >listed
expect "unsaved file is still listed" listed yes
REXFILES_DIR="$W/dir" REXFILES_SLOT=main nvim --headless -i NONE \
  --cmd "luafile $P/nvim/editor.lua" -c 'sleep 800m' -c 'qa!' -- f.ts >/dev/null 2>&1
[ -e dir/main.json ] && listed=yes || listed=no
echo "$listed" >listed
expect "quitting and discarding clears the list" listed no

echo "$fails failed"
exit $((fails > 0))
