#!/bin/sh
# Downloads the pinned Neovim libraries into deps/, and VS Code's Seti icons,
# drawn to alpha masks for the explorer (needs Swift, from Xcode's command line
# tools).
set -eu
cd "$(dirname "$0")"

fetch() {
  name=${1#*/}
  rm -rf "deps/$name"
  mkdir -p "deps/$name"
  curl -sfL "https://codeload.github.com/$1/tar.gz/$2" | tar -xz -C "deps/$name" --strip-components=1
  echo "$name $2"
}

fetch nvim-neo-tree/neo-tree.nvim 1a14083046d96e88e361d1da00761c40d45012f3
fetch nvim-lua/plenary.nvim 74b06c6c75e4eeb3108ec01852001636d85a932b
fetch MunifTanjim/nui.nvim 10fc361835c856ba4233ef5ea135b919bf3dce97

# Seti, as VS Code ships it: the font, its file mapping, and its licence.
VSCODE=1.150.0
SETI=deps/seti
rm -rf "$SETI"
if ! command -v swift >/dev/null 2>&1; then
  echo "seti skipped: Swift not found, so files get text badges (run xcode-select --install, then this again)"
  exit 0
fi
mkdir -p "$SETI"
for file in seti.woff vs-seti-icon-theme.json; do
  curl -sfL -o "$SETI/$file" "https://raw.githubusercontent.com/microsoft/vscode/$VSCODE/extensions/theme-seti/icons/$file"
done
curl -sfL -o "$SETI/LICENSE.md" \
  https://raw.githubusercontent.com/jesseweed/seti-ui/2d6c5e68b4ded73c92dac291845ee44e1182d511/LICENSE.md
python3 -I tools/woff2ttf.py "$SETI/seti.woff" "$SETI/seti.ttf"
glyphs=$(python3 -I -c 'import json,sys
d = json.load(open(sys.argv[1]))
print(" ".join(sorted({v["fontCharacter"].lstrip("\\").upper() for v in d["iconDefinitions"].values() if "fontCharacter" in v})))' \
  "$SETI/vs-seti-icon-theme.json")
cache=${TMPDIR:-/tmp}/rexfiles-swift
mkdir -p "$cache"
# shellcheck disable=SC2086
CLANG_MODULE_CACHE_PATH="$cache" swift -module-cache-path "$cache" tools/masks.swift "$SETI/seti.ttf" "$SETI/masks" 48 $glyphs
echo "seti $VSCODE ($(ls "$SETI/masks" | wc -l | tr -d ' ') icons)"
