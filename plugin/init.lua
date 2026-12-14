-- Rex Files. Load from ~/.config/rex/init.lua:
--
--   dofile("/path/to/rex-file-manager/plugin/init.lua").setup{ side = "left" }

local M = {}

local plugin = debug.getinfo(1, "S").source:match("^@?(.*)/plugin/init%.lua$")

local function find_nvim()
  for _, path in ipairs{ "/opt/homebrew/bin/nvim", "/usr/local/bin/nvim", "/usr/bin/nvim" } do
    local file = io.open(path, "r")
    if file then file:close() return path end
  end
  return "nvim"
end

-- side: "left" or "right". width: the explorer's share of the tab.
-- max_width: the widest it opens, in columns, or false for no limit.
-- icons: "seti" for Seti's own colours, "theme" for the Rex theme's, or false.
-- key: the toggle shortcut, or false for none.
function M.setup(opts)
  opts = opts or {}
  local config = {
    plugin = plugin,
    side = opts.side or "left",
    width = opts.width or 0.2,
    max_width = opts.max_width == nil and 34 or opts.max_width,
    icons = opts.icons == nil and "seti" or opts.icons or "off",
    nvim = opts.nvim or find_nvim(),
  }

  rex.action{
    name = "files_toggle",
    title = "Files: Toggle Explorer",
    category = "Files",
    keywords = "file explorer tree sidebar",
    run = function(ctx)
      if ctx.server ~= nil then error("rex-files: remote hosts aren't supported yet", 0) end
      return dofile(plugin .. "/plugin/panes.lua").toggle(ctx.block_id, config)
    end,
  }

  if opts.key ~= false then rex.bind(opts.key or "shift+cmd+e", "files_toggle") end
end

return M
