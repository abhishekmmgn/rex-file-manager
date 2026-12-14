# Rex Files

A file explorer for [Rex](https://www.superlogical.com/rex). The explorer sits
in its own pane on the left or right, and files open for editing in Neovim in
the pane next to it.

Needs Neovim (tested with 0.12) and git, on macOS with a local Rex server.
Remote hosts aren't supported yet.

## Install

```sh
./install-deps.sh
```

Add to `~/.config/rex/init.lua`, then run `rex config reload`:

```lua
dofile("/path/to/rex-file-manager/plugin/init.lua").setup{
  side = "left",        -- or "right"
  width = 0.2,          -- the explorer's share of the tab
  max_width = 34,       -- but never wider than this many columns (false: no limit)
  icons = "seti",       -- or "theme" for the Rex theme's colours, or false
  key = "shift+cmd+e",  -- false for no shortcut
}
```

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
Code 1.150.0 and draws each glyph with Swift (Xcode's command line tools).
`icons = "theme"` redraws them in the Rex theme's colours, and `icons = false`
goes back to text badges. Seti is MIT licensed: see `deps/seti/LICENSE.md`.
