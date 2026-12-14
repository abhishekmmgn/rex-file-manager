-- Pane operations. Runs in Rex's Lua (5.1), from the config action and from
-- `rex do ctl.lua`.
local M = {}

local SHELL = "com.superlogical.terminal.shell"
M.EXPLORER = "Explorer"

local function check(result, err, what)
  if result == nil then error("rex-files: couldn't " .. what .. ": " .. tostring(err), 0) end
  return result
end

-- The tiled window holding `block_id`, or the active window.
local function find_window(block_id)
  local view = check(rex.session.view{}, nil, "read the layout")
  local active
  for _, window in ipairs(view.windows or {}) do
    local layer = window.layers[1]
    if window.window_id == view.active_window_id then active = window end
    for _, block in ipairs(layer.blocks or {}) do
      if block.block_id == block_id then return window end
    end
  end
  return active
end

local function node_id(node)
  return node.block_id or node.split.split_id
end

-- The node sharing a split with `block_id`, and whether it sits after it.
local function sibling(node, block_id)
  if node == nil or node.split == nil then return nil end
  local before, after = node.split.before, node.split.after
  if before.block_id == block_id then return after, true end
  if after.block_id == block_id then return before, false end
  local found, is_after = sibling(before, block_id)
  if found then return found, is_after end
  return sibling(after, block_id)
end

local function split(anchor, side, ratio, label, command, cwd)
  local result, err = rex.session.new_split{
    anchor_id = anchor,
    direction = "horizontal",
    side = side,
    ratio = ratio,
    focus = true,
    layout = { block = { flavor = SHELL, label = label, options = { command = command, cwd = cwd } } },
  }
  return check(result, err, "open a pane")
end

local function working_dir(block_id)
  local info = rex.block.call("com.superlogical.terminal", "process", { block_id = block_id })
  local dir = info and info.foreground and info.foreground.cwd
  if not dir or dir == "" then return os.getenv("HOME") end
  local git = rex.exec({ "git", "-C", dir, "rev-parse", "--show-toplevel" })
  if git and git.ok then return (git.stdout:gsub("%s+$", "")) end
  return dir
end

-- The leaf node of `block_id`, its parent split, and whether it comes first.
local function find_node(node, block_id, parent)
  if node == nil then return nil end
  if node.block_id == block_id then
    return node, parent, parent ~= nil and parent.split.before == node
  end
  if node.split == nil then return nil end
  local found, up, first = find_node(node.split.before, block_id, node)
  if found then return found, up, first end
  return find_node(node.split.after, block_id, node)
end

local function first_leaf(node)
  while node.split do node = node.split.before end
  return node.block_id
end

-- The tab's width in columns, read from any terminal in it.
local function window_columns(layer)
  for _, block in ipairs(layer.blocks or {}) do
    local size = rex.block.call("com.superlogical.terminal", "size", { block_id = block.block_id })
    local node = find_node(layer.layout, block.block_id)
    if size and size.columns and node and node.rect[3] > 0 then return size.columns / node.rect[3] end
  end
end

-- Keeps the explorer at most `max` columns wide. `columns` is its width now and
-- `total` the tab's width when it was last checked: if the tab hasn't changed
-- size, the border was dragged by hand and is left where it is.
function M.fit(args)
  local window = check(find_window(args.block), "no window", "find the window")
  local node, parent, first = find_node(window.layers[1].layout, args.block)
  if not node or not parent or parent.split.direction ~= "horizontal" or node.rect[3] <= 0 then return {} end
  local total = args.columns / node.rect[3]
  if args.total and math.abs(total - args.total) < 2 then return { total = args.total } end
  if args.columns <= args.max then return { total = total } end

  local share = args.max * node.rect[3] / args.columns / parent.rect[3]
  local other = first_leaf(first and parent.split.after or parent.split.before)
  check(rex.call("session.resize_pane", {
    session_id = rex.session.view{}.session_id,
    direction = "horizontal",
    before_block_id = first and args.block or other,
    after_block_id = first and other or args.block,
    ratio = first and share or 1 - share,
  }), nil, "resize the explorer")
  return { total = total, resized = true }
end

-- Shows or hides the explorer in the window of `block_id`.
function M.toggle(block_id, opts)
  local window = check(find_window(block_id), "no window", "find the window")
  local layer = window.layers[1]
  for _, block in ipairs(layer.blocks or {}) do
    if block.label == M.EXPLORER then
      check(rex.call("block.close", { session_id = rex.session.view{}.session_id, block_id = block.block_id }),
        nil, "close the explorer")
      return { hidden = block.block_id }
    end
  end

  local root = opts.root or working_dir(block_id)
  local command = {
    "/usr/bin/env",
    "REXFILES_PLUGIN=" .. opts.plugin,
    "REXFILES_SIDE=" .. opts.side,
    "REXFILES_WIDTH=" .. tostring(opts.width),
    "REXFILES_MAX_WIDTH=" .. tostring(opts.max_width or ""),
    "REXFILES_ICONS=" .. tostring(opts.icons or "seti"),
    "REXFILES_KEY=" .. window.window_id:sub(-12),
    "REXFILES_ROOT=" .. root,
    opts.nvim, "-u", opts.plugin .. "/nvim/tree.lua", "-i", "NONE", "-n",
  }
  local left = opts.side ~= "right"
  local width = opts.width
  local columns = opts.max_width and window_columns(layer)
  if columns then width = math.min(width, opts.max_width / columns) end
  -- Anchoring on the whole layout makes the explorer full height.
  local result = split(node_id(layer.layout), left and "before" or "after",
    left and width or 1 - width, M.EXPLORER, command, root)
  return { shown = result.block_ids and result.block_ids[1], root = root }
end

-- "placed", "detached", or nil when the block no longer exists.
local function placement(block_id)
  local listed = check(rex.session.list_blocks{}, nil, "list the panes")
  for _, block in ipairs(listed.blocks or {}) do
    if block.block_id == block_id then return block.placement end
  end
end

local SHELLS = { sh = true, bash = true, zsh = true, fish = true, dash = true, ksh = true, nu = true }

-- A shell waiting at its prompt, with nothing running in it.
local function idle_shell(block_id)
  local info = rex.block.call("com.superlogical.terminal", "process", { block_id = block_id })
  local front, child = info and info.foreground, info and info.child
  if not front or not SHELLS[front.name] then return false end
  if child and front.pid == child.pid then return true end
  -- Only `login` may sit above it; a script run from a shell has a shell there.
  for _, parent in ipairs(info.ancestors or {}) do
    if parent.name ~= "login" then return false end
  end
  local modes = rex.block.call("com.superlogical.terminal", "modes", { block_id = block_id })
  return not (modes and modes.screen == "alternate")
end

local function quote(word) return "'" .. word:gsub("'", "'\\''") .. "'" end

-- Starts `command` from the prompt of an idle shell, so the shell is still
-- there after quitting. A script file keeps the typed line short.
local function run_in(block_id, command, cwd, script)
  local words = {}
  for i, word in ipairs(command) do words[i] = quote(word) end
  local file = assert(io.open(script, "w"))
  file:write("cd " .. quote(cwd) .. " && exec " .. table.concat(words, " ") .. "\n")
  file:close()
  local _, err = rex.block.call("com.superlogical.terminal", "write",
    { block_id = block_id, data = "\21 sh " .. quote(script) .. "\r" }) -- ctrl-u clears the line
  if err then error("rex-files: couldn't start the editor: " .. tostring(err), 0) end
  M.focus_block(block_id)
end

-- Puts an editor in an idle shell if the tab has one. Otherwise splits: the
-- first editor takes half of the explorer's neighbour, the second half of the
-- first.
function M.editor(args)
  local window = check(find_window(args.tree), "no window", "find the window")
  local left = args.side ~= "right"
  local main = args.main and placement(args.main) == "placed" and args.main or nil

  for _, block in ipairs(window.layers[1].blocks or {}) do
    if block.label ~= M.EXPLORER and block.block_id ~= main and idle_shell(block.block_id) then
      run_in(block.block_id, args.command, args.cwd, args.script)
      return { block = block.block_id }
    end
  end

  local result
  if main then
    result = split(main, "after", 0.5, "Side editor", args.command, args.cwd)
  else
    local other, is_after = sibling(window.layers[1].layout, args.tree)
    if other then
      result = split(node_id(other), is_after and "before" or "after", 0.5, "Editor", args.command, args.cwd)
    else
      result = split(args.tree, left and "after" or "before",
        left and args.width or 1 - args.width, "Editor", args.command, args.cwd)
    end
  end
  return { block = result.block_ids and result.block_ids[1] }
end

function M.focus_block(block_id)
  local result, err = rex.session.focus_block{ block_id = block_id }
  check(result, err, "focus the editor")
end

-- Focuses an editor if its pane is still on screen. A pane closed in the app is
-- kept running, unlisted, for about a minute so the close can be undone.
function M.focus(block_id)
  if placement(block_id) ~= "placed" then return { shown = false } end
  M.focus_block(block_id)
  return { shown = true }
end

return M
