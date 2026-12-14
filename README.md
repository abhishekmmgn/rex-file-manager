# Rex Files

A file explorer for [Rex](https://www.superlogical.com/rex). The explorer sits
in its own pane on the left or right, and files open for editing in Neovim in
the pane next to it.

## Requirements

- macOS with [Rex](https://www.superlogical.com/rex), using its local server.
  Remote hosts aren't supported yet.
- [Neovim](https://neovim.io) 0.12 or later (`brew install neovim`).
- Xcode's command line tools (`xcode-select --install`), for `git`, `python3`,
  and `swift`, which draws the file icons. Without Swift everything works,
  but files get text badges instead of icons.

## Install

1. Get the code and its dependencies. The script downloads pinned versions of
   Neo-tree, plenary and nui into `deps/`, plus VS Code's Seti icons:

   ```sh
   git clone https://github.com/abhishekmmgn/rex-file-manager.git ~/rex-file-manager
   cd ~/rex-file-manager
   ./install-deps.sh
   ```

2. Add the plugin to `~/.config/rex/init.lua`, using the folder you cloned to:

   ```lua
   dofile(os.getenv("HOME") .. "/rex-file-manager/plugin/init.lua").setup{}
   ```

3. Load it: `rex config reload`, or restart Rex.

4. Press `shift+cmd+E` in any tab.

## Settings

Everything is optional. These are the defaults:

```lua
dofile(os.getenv("HOME") .. "/rex-file-manager/plugin/init.lua").setup{
  side = "left",        -- or "right"
  width = 0.2,          -- the explorer's share of the tab
  max_width = 34,       -- but never wider than this many columns (false: no limit)
  icons = "seti",       -- or "theme" for the Rex theme's colours, or false
  key = "shift+cmd+e",  -- false for no shortcut
  nvim = "/opt/homebrew/bin/nvim", -- found in Homebrew's folders if left out
}
```

Run `rex config reload` after changing them, then hide and show the explorer.

## Update

```sh
cd ~/rex-file-manager
git pull
./install-deps.sh
rex config reload
```

Then hide and show the explorer in any tab where it's open.

## Uninstall

Remove the `dofile` line from `~/.config/rex/init.lua`, run
`rex config reload`, and delete the folder.

## Use

Toggle with `shift+cmd+E`, or "Files: Toggle Explorer" in the command palette.

| In the explorer | Does |
| --- | --- |
| Click, `Enter`, `o`, `l` | Open the file, or open or close the folder |
| `h` | Close the folder |
| `s` | Open to the side, in a second editor pane |
| `/` | Find a file |
| `a`, `r`, `d` | New, rename, delete |
| `?` | All keys |

- A file opens in an empty shell in the tab if there is one (a prompt with
  nothing running), and the shell is still there after you quit Neovim. A
  half-typed line in it is cleared. Otherwise the editor gets a new pane.
- Unsaved files stay open in the editor when you switch. They're listed under
  **Unsaved** and marked with `●`.
- Closing an editor pane never writes to your files. Unsaved edits stay in
  Neovim's recovery file and remain listed; opening the file restores them.
  After that, Rex's "undo close" can't bring the old pane back.
- The editor is your own Neovim, with your config.
- Panes with something running in them, such as an AI agent, are never reused.

## Layout of the code

| Path | What it is |
| --- | --- |
| `plugin/init.lua` | The Rex action and its shortcut |
| `plugin/panes.lua` | Creating, hiding and focusing panes |
| `nvim/tree.lua` | The explorer: Neo-tree, its look, and sending files to the editor |
| `nvim/editor.lua` | What's added to the editor's Neovim |
| `nvim/icons.lua` | File icons and chevrons, sent to the terminal as pictures |
| `tools/` | Used by `install-deps.sh` to turn the Seti font into icon pictures |

Rows are drawn by the `components` table in `nvim/tree.lua`; colours come from
`highlights()` and use Rex's own palette.

## Test

```sh
tests/e2e.sh
```

It runs against your Rex server in a session of its own and removes it
afterwards.

```sh
tests/recovery.sh
```

Needs only Neovim. It closes an editor with unsaved edits several times and
checks that the edits come back, the file on disk is untouched and the
explorer's unsaved list is kept until you quit.

## Icons

Files get VS Code's Seti icons and folders get chevrons, drawn as pictures
with the Kitty graphics protocol. `./install-deps.sh` downloads Seti from VS
Code 1.150.0 and draws each glyph with Swift. `icons = "theme"` redraws them
in the Rex theme's colours, and `icons = false` goes back to text badges.
Seti is MIT licensed: see `deps/seti/LICENSE.md`.

If you see text badges such as `TS` instead of icons, run `./install-deps.sh`
again and check that its last line says `seti`, not `seti skipped`.
