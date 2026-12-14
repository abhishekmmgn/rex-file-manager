-- The explorer pane: a Neovim that only shows Neo-tree and sends files to the
-- editor pane.
local plugin = assert(vim.env.REXFILES_PLUGIN)
local root = assert(vim.env.REXFILES_ROOT)
local side = vim.env.REXFILES_SIDE or "left"
local width = tonumber(vim.env.REXFILES_WIDTH) or 0.2
local max_width = tonumber(vim.env.REXFILES_MAX_WIDTH) -- columns; nil for no limit
local icon_colors = vim.env.REXFILES_ICONS or "seti" -- "seti", "theme" or "off"
local dir = vim.uv.os_tmpdir() .. "/rexfiles/" .. assert(vim.env.REXFILES_KEY)
vim.fn.mkdir(dir, "p", "0700")

for _, dep in ipairs{ "neo-tree.nvim", "plenary.nvim", "nui.nvim" } do
  vim.opt.runtimepath:prepend(plugin .. "/deps/" .. dep)
end

vim.g.loaded_netrw, vim.g.loaded_netrwPlugin = 1, 1
vim.o.termguicolors = false -- use Rex's own palette, so the theme follows
vim.o.mouse = "a"
vim.o.swapfile = false
vim.o.laststatus = 0
vim.o.statusline = " "
vim.o.showmode = false
vim.o.ruler = false
vim.o.showcmd = false
vim.opt.fillchars:append{ eob = " " }

local unsaved = {} -- path -> true
local tree_state

local function read_json(file)
  local handle = io.open(file, "r")
  if not handle then return nil end
  local text = handle:read("*a")
  handle:close()
  local ok, value = pcall(vim.json.decode, text)
  return ok and value or nil
end

-- Opening files ---------------------------------------------------------------

local channels, pending = {}, {}

local function ctl(args, done)
  args.plugin = plugin
  local me = vim.env.REX_BLOCK
  vim.system(
    { "rex", "do", plugin .. "/plugin/ctl.lua", "-s", me, "-b", me, "--json", "--args", vim.json.encode(args) },
    { text = true },
    vim.schedule_wrap(function(result)
      if result.code ~= 0 then vim.notify(vim.trim(result.stderr), vim.log.levels.ERROR) end
      local ok, value = pcall(vim.json.decode, result.stdout or "")
      if done then done(result.code == 0, ok and value or {}) end
    end)
  )
end

local function connect(slot)
  -- An editor writes its state file while it is usable. A socket without one
  -- belongs to a process left behind by a closed pane.
  if not vim.uv.fs_stat(dir .. "/" .. slot .. ".json") then
    channels[slot] = nil
    return nil
  end
  local channel = channels[slot]
  if channel and vim.api.nvim_get_chan_info(channel).id then return channel end
  local ok, id = pcall(vim.fn.sockconnect, "pipe", dir .. "/" .. slot .. ".sock", { rpc = true })
  channels[slot] = ok and id > 0 and id or nil
  return channels[slot]
end

local function has_open(slot, path)
  local state = read_json(dir .. "/" .. slot .. ".json")
  for _, buffer in ipairs(state and state.buffers or {}) do
    if buffer.path == path then return true end
  end
  return false
end

-- Starts an editor showing `path`, first reopening the `restore` files.
local function spawn(slot, path, restore)
  if pending[slot] then return end
  pending[slot] = true
  local socket = dir .. "/" .. slot .. ".sock"
  local state_file = dir .. "/" .. slot .. ".json"
  os.remove(socket)
  os.remove(state_file)
  channels[slot] = nil
  local main = slot == "side" and (read_json(dir .. "/main.json") or {}).block or nil
  ctl({
    cmd = "editor", tree = vim.env.REX_BLOCK, side = side, width = width, main = main, cwd = root,
    script = dir .. "/" .. slot .. ".sh",
    command = {
      "/usr/bin/env", "REXFILES_DIR=" .. dir, "REXFILES_SLOT=" .. slot,
      "REXFILES_RESTORE=" .. vim.json.encode(restore or {}),
      vim.v.progpath, "--listen", socket,
      "--cmd", "lua dofile([[" .. plugin .. "/nvim/editor.lua]])",
      "--", path,
    },
  }, function()
    -- Ignore further clicks until the editor is up.
    local tries = 0
    local function release()
      tries = tries + 1
      if vim.uv.fs_stat(state_file) or tries > 50 then pending[slot] = false
      else vim.defer_fn(release, 100) end
    end
    release()
  end)
end

local function open(path, to_side)
  local slot = to_side and "side" or "main"
  local other = to_side and "main" or "side"
  -- One file is only ever edited in one pane.
  if has_open(other, path) and connect(other) then slot = other end
  if slot == "side" and not connect("main") then slot = "main" end

  local channel = connect(slot)
  local state = read_json(dir .. "/" .. slot .. ".json")

  -- Starts a new editor, reopening whatever the old one had unsaved.
  local function replace()
    local restore = {}
    for _, buffer in ipairs(state and state.buffers or {}) do
      if buffer.modified and buffer.path ~= path then restore[#restore + 1] = buffer.path end
    end
    spawn(slot, path, restore)
  end
  if not (channel and state and state.block) then return replace() end

  ctl({ cmd = "focus", block = state.block }, function(ok, result)
    if not ok then return end
    if result.shown and pcall(vim.rpcnotify, channel, "nvim_exec_lua", "_G.RexFilesOpen(...)", { path }) then
      return
    end
    -- The pane was closed. Stop the old editor, which makes it write its swap
    -- files, so a new one can restore them. `channel` shows the pid is still its.
    if state.pid then vim.uv.kill(state.pid, "sighup") end
    vim.wait(3000, function() return not state.pid or vim.uv.kill(state.pid, 0) ~= 0 end, 50)
    replace()
  end)
end

-- Look ------------------------------------------------------------------------

local badges = {
  ts = { "TS", "Blue" }, tsx = { "<>", "Cyan" }, js = { "JS", "Yellow" }, jsx = { "<>", "Cyan" },
  json = { "{}", "Yellow" }, css = { "# ", "Blue" }, html = { "<>", "Red" }, md = { "M↓", "Blue" },
  lua = { "LU", "Blue" }, py = { "PY", "Yellow" }, rs = { "RS", "Red" }, go = { "GO", "Cyan" },
  sh = { "$ ", "Green" }, yml = { "Y ", "Magenta" }, yaml = { "Y ", "Magenta" }, toml = { "T ", "Magenta" },
  svg = { "★ ", "Yellow" }, png = { "★ ", "Yellow" }, jpg = { "★ ", "Yellow" }, ico = { "★ ", "Yellow" },
}

local function highlights()
  local set = function(group, spec) vim.api.nvim_set_hl(0, group, spec) end
  for name, color in pairs{ Red = 1, Green = 2, Yellow = 3, Blue = 4, Magenta = 5, Cyan = 6, Grey = 8 } do
    set("RexBadge" .. name, { ctermfg = color })
  end
  for _, group in ipairs{ "NeoTreeNormal", "NeoTreeNormalNC", "NeoTreeFileName", "NeoTreeDirectoryName",
    "NeoTreeDotfile", "NeoTreeEndOfBuffer" } do
    set(group, {})
  end
  set("NeoTreeRootName", { bold = true, cterm = { bold = true } })
  for _, group in ipairs{ "NeoTreeDirectoryIcon", "NeoTreeFileIcon", "NeoTreeIndentMarker", "NeoTreeDimText",
    "NeoTreeExpander", "NeoTreeMessage", "NeoTreeGitIgnored", "NeoTreeIgnored", "NeoTreeHiddenByName" } do
    set(group, { ctermfg = 8 })
  end
  set("NeoTreeCursorLine", { ctermbg = 8 })
  set("NeoTreeModified", { ctermfg = 11 })
  for group, color in pairs{ Added = 2, Untracked = 2, Modified = 3, Unstaged = 3, Staged = 2, Renamed = 3,
    Deleted = 1, Conflict = 1 } do
    set("NeoTreeGit" .. group, { ctermfg = color })
  end
end

local common = require("neo-tree.sources.common.components")

local icons = dofile(plugin .. "/nvim/icons.lua")

local components = {
  icon = function(_, node)
    local dim = node.filtered_by ~= nil and next(node.filtered_by) ~= nil
    if icons.waiting then return { text = "   " } end
    if node.type == "directory" then
      return icons.chevron(node:is_expanded(), dim)
        or { text = node:is_expanded() and "▾  " or "▸  ", highlight = "NeoTreeDirectoryIcon" }
    end
    local picture = icons.file(node.name, dim)
    if picture then return picture end
    local badge = badges[(node.name:match("%.([^.]+)$") or ""):lower()] or { "· ", "Grey" }
    return { text = badge[1] .. " ", highlight = "RexBadge" .. badge[2] }
  end,
  modified = function(_, node)
    local dirty = unsaved[node.path]
    if not dirty and node.type == "directory" and not node:is_expanded() then
      for path in pairs(unsaved) do
        if vim.startswith(path, node.path .. "/") then dirty = true break end
      end
    end
    return dirty and { text = "● ", highlight = "NeoTreeModified" } or {}
  end,
  name = function(config, node, state)
    local item = common.name(config, node, state)
    if node:get_depth() == 1 and node.type == "directory" then
      item.text = vim.fs.basename(node.path):upper()
    end
    return item
  end,
}

-- Unsaved section -------------------------------------------------------------

local panel = { buf = nil, win = nil, paths = {} }

local function panel_open()
  local path = panel.paths[vim.api.nvim_win_get_cursor(0)[1]]
  if path then open(path) end
end

local function render_panel()
  local paths = vim.tbl_keys(unsaved)
  table.sort(paths)
  if #paths == 0 then
    if panel.win and vim.api.nvim_win_is_valid(panel.win) then vim.api.nvim_win_close(panel.win, true) end
    panel.win = nil
    return
  end
  if not (panel.buf and vim.api.nvim_buf_is_valid(panel.buf)) then
    panel.buf = vim.api.nvim_create_buf(false, true)
    vim.keymap.set("n", "<CR>", panel_open, { buffer = panel.buf })
    vim.keymap.set("n", "<LeftRelease>", panel_open, { buffer = panel.buf })
  end
  local lines, rows = { "UNSAVED" }, {}
  for i, path in ipairs(paths) do
    lines[i + 1] = "● " .. vim.fs.basename(path)
    rows[i + 1] = path
  end
  panel.paths = rows
  vim.bo[panel.buf].modifiable = true
  vim.api.nvim_buf_set_lines(panel.buf, 0, -1, false, lines)
  vim.bo[panel.buf].modifiable = false

  local height = math.min(#lines, 8)
  if not (panel.win and vim.api.nvim_win_is_valid(panel.win)) then
    local tree_win = tree_state and tree_state.winid or 0
    panel.win = vim.api.nvim_open_win(panel.buf, false, { split = "above", win = tree_win, height = height })
    for option, value in pairs{ number = false, relativenumber = false, wrap = false, cursorline = true,
      signcolumn = "no", winfixheight = true } do
      vim.wo[panel.win][option] = value
    end
  else
    vim.api.nvim_win_set_height(panel.win, height)
  end
end

-- Tree ------------------------------------------------------------------------

local saved = read_json(dir .. "/tree.json")

local function open_node(to_side)
  return function(state)
    local node = state.tree:get_node()
    if not node then return end
    if node.type == "directory" then
      require("neo-tree.sources.filesystem.commands").toggle_node(state)
    elseif node.type == "file" or node.type == "link" then
      open(node.path, to_side)
    end
  end
end

require("neo-tree").setup{
  sources = { "filesystem" },
  enable_diagnostics = false,
  enable_modified_markers = false,
  popup_border_style = "rounded",
  default_component_configs = {
    container = { enable_character_fade = false },
    indent = { indent_size = 2, padding = 0, with_markers = true, last_indent_marker = "│" },
    git_status = { symbols = {
      added = "A", modified = "M", deleted = "D", renamed = "R", untracked = "U", conflict = "!",
      ignored = "", staged = "", unstaged = "",
    } },
    file_size = { enabled = false },
    type = { enabled = false },
    last_modified = { enabled = false },
  },
  renderers = {
    directory = {
      { "indent" }, { "icon" }, { "current_filter" },
      { "container", content = {
        { "name", zindex = 10 },
        { "modified", zindex = 20, align = "right" },
        { "git_status", zindex = 10, align = "right", hide_when_expanded = true },
      } },
    },
    file = {
      { "indent" }, { "icon" },
      { "container", content = {
        { "name", zindex = 10 },
        { "clipboard", zindex = 10 },
        { "modified", zindex = 20, align = "right" },
        { "git_status", zindex = 10, align = "right" },
      } },
    },
  },
  window = {
    position = "current",
    mappings = {
      ["<cr>"] = open_node(false), ["o"] = open_node(false), ["l"] = open_node(false),
      ["<LeftRelease>"] = open_node(false), ["<2-LeftMouse>"] = "noop",
      ["s"] = open_node(true), ["h"] = "close_node",
      ["S"] = "noop", ["t"] = "noop", ["w"] = "noop", ["P"] = "noop", ["q"] = "noop", ["e"] = "noop",
    },
  },
  filesystem = {
    components = components,
    use_libuv_file_watcher = true,
    hijack_netrw_behavior = "disabled",
    filtered_items = {
      visible = true,
      show_hidden_count = false,
      hide_dotfiles = false,
      hide_gitignored = true,
      never_show = { ".git", ".DS_Store" },
    },
  },
  event_handlers = {
    -- Safety net: anything in Neo-tree that opens a file (search, quick jump)
    -- goes to the editor pane, never the explorer.
    { event = "file_open_requested", handler = function(args)
      open(args.path, args.open_cmd == "vsplit")
      return { handled = true }
    end },
    { event = "before_render", handler = function(state)
      tree_state = state
    end },
  },
}
highlights()

-- Reopen the folders that were open before the explorer was hidden. This has to
-- be set before the first scan.
if saved and #saved.expanded > 0 then
  local manager = require("neo-tree.sources.manager")
  manager.get_state("filesystem", nil, vim.api.nvim_get_current_win()).force_open_folders = saved.expanded
end
require("neo-tree.command").execute{ source = "filesystem", position = "current", dir = root }

local renderer = require("neo-tree.ui.renderer")
if icon_colors ~= "off" then
  icons.setup{ plugin = plugin, colors = icon_colors, redraw = function()
    if tree_state and tree_state.tree then renderer.redraw(tree_state) end
  end }
end
local last_editors, last_expanded = "", ""

local function tick()
  local paths = {}
  for _, slot in ipairs{ "main", "side" } do
    local state = read_json(dir .. "/" .. slot .. ".json")
    for _, buffer in ipairs(state and state.buffers or {}) do
      if buffer.modified then paths[#paths + 1] = buffer.path end
    end
  end
  table.sort(paths)
  local key = table.concat(paths, "\n")
  if key ~= last_editors and tree_state and tree_state.tree then
    last_editors = key
    unsaved = {}
    for _, path in ipairs(paths) do unsaved[path] = true end
    renderer.redraw(tree_state)
    render_panel()
  end

  if tree_state and tree_state.tree then
    local expanded = vim.json.encode({ expanded = renderer.get_expanded_nodes(tree_state.tree) })
    if expanded ~= last_expanded then
      last_expanded = expanded
      vim.fn.writefile({ expanded }, dir .. "/tree.json")
    end
  end
end

local timer = assert(vim.uv.new_timer())
timer:start(400, 400, vim.schedule_wrap(tick))

-- Width -----------------------------------------------------------------------

-- Keep to `max_width` when the explorer opens and when the tab is resized.
local tab_columns -- the tab's width at the last check
local settling = 0 -- resizes of our own still taking effect
local function fit()
  local force = settling > 0
  ctl({ cmd = "fit", block = vim.env.REX_BLOCK, columns = vim.o.columns, max = max_width,
        total = not force and tab_columns or nil }, function(ok, value)
    if not ok then return end
    tab_columns = value.total
    settling = value.resized and settling < 3 and settling + 1 or 0
  end)
end

if max_width then
  local debounce = assert(vim.uv.new_timer())
  local function later() debounce:start(150, 0, vim.schedule_wrap(fit)) end
  vim.api.nvim_create_autocmd("VimResized", { callback = later })
  later()
end
