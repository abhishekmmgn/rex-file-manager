-- File icons drawn as pictures with the Kitty graphics protocol.
--
-- Each icon is sent to the terminal once as a picture, with an id. The tree
-- then writes Unicode placeholder cells (U+10EEEE) in the colour of that id,
-- and the terminal draws the picture over them, so icons scroll and redraw with
-- the text like any other character.
--
-- The icons are VS Code's Seti theme: its font, drawn to alpha masks by
-- install-deps.sh, and its JSON mapping of file names to glyphs and colours.
local M = { ready = false, enabled = false, waiting = false }

local SIZE = 48 -- mask width and height in pixels
local FIRST_ID, LAST_ID = 16, 255 -- 256-colour ids; below 16 the colour codes differ
local PLACEHOLDER = "\u{10EEEE}\u{0305}\u{0305}\u{10EEEE}\u{0305}\u{030D}" -- row 0, columns 0 and 1

local dir, theme, colors_mode
local palette = {} -- "fg", "bg", or a colour number -> { r, g, b }
local images = {} -- key -> id, or false when it couldn't be drawn
local next_id = FIRST_ID
local masks = {}
local on_ready

-- Extensions and names VS Code gives a language, for Seti's languageIds.
local languages = {
  ts = "typescript", mts = "typescript", cts = "typescript", tsx = "typescriptreact",
  js = "javascript", mjs = "javascript", cjs = "javascript", es6 = "javascript", jsx = "javascriptreact",
  json = "json", webmanifest = "json", jsonc = "jsonc", jsonl = "jsonl",
  html = "html", htm = "html", xhtml = "html", css = "css", scss = "scss", sass = "sass", less = "less",
  styl = "stylus", pcss = "postcss", postcss = "postcss", md = "markdown", markdown = "markdown",
  py = "python", pyw = "python", pyi = "python", rb = "ruby", gemspec = "ruby", rake = "ruby", erb = "erb",
  rs = "rust", go = "go", java = "java", kt = "kotlin", kts = "kotlin", swift = "swift", dart = "dart",
  c = "c", h = "c", cpp = "cpp", cc = "cpp", cxx = "cpp", hpp = "cpp", hh = "cpp", hxx = "cpp",
  cs = "csharp", fs = "fsharp", fsi = "fsharp", fsx = "fsharp", m = "objective-c", mm = "objective-cpp",
  cu = "cuda-cpp", cuh = "cuda-cpp", lua = "lua", pl = "perl", pm = "perl", php = "php", r = "r",
  jl = "julia", hs = "haskell", ex = "elixir", exs = "elixir", elm = "elm", clj = "clojure",
  cljs = "clojure", cljc = "clojure", edn = "clojure", ml = "ocaml", mli = "ocaml", groovy = "groovy",
  gradle = "gradle", sh = "shellscript", bash = "shellscript", zsh = "shellscript", ksh = "shellscript",
  bat = "bat", cmd = "bat", ps1 = "powershell", psm1 = "powershell", psd1 = "powershell", sql = "sql",
  xml = "xml", xsd = "xml", xsl = "xml", plist = "xml", yml = "yaml", yaml = "yaml",
  properties = "properties", cfg = "properties", conf = "properties", env = "dotenv", mk = "makefile",
  dockerfile = "dockerfile", tex = "latex", ltx = "latex", sty = "tex", cls = "tex", vue = "vue",
  cshtml = "razor", hbs = "handlebars", handlebars = "handlebars", mustache = "mustache", pug = "jade",
  jade = "jade", haml = "haml", jinja = "jinja", j2 = "jinja", njk = "nunjucks", tf = "terraform",
  tfvars = "terraform", bicep = "bicep", coffee = "coffeescript", vala = "vala", hx = "haxe",
  res = "rescript", resi = "rescript", gd = "godot",
}
local language_names = {
  dockerfile = "dockerfile", makefile = "makefile", gnumakefile = "makefile", gemfile = "ruby",
  rakefile = "ruby", [".env"] = "dotenv", [".gitignore"] = "ignore", commit_editmsg = "git-commit",
}

-- Seti's colours, and the theme colours that stand in for them.
local stand_ins = {
  ["#519aba"] = { 4 }, ["#498ba7"] = { 4 }, -- blue
  ["#8dc149"] = { 2 }, ["#7fae42"] = { 2 }, -- green
  ["#cbcb41"] = { 3 }, ["#b7b73b"] = { 3 }, -- yellow
  ["#e37933"] = { 1, 3 }, ["#cc6d2e"] = { 1, 3 }, -- orange: between red and yellow
  ["#cc3e44"] = { 1 }, ["#b8383d"] = { 1 }, -- red
  ["#a074c4"] = { 5 }, ["#9068b0"] = { 5 }, -- purple
  ["#f55385"] = { 1, 5 }, ["#dd4b78"] = { 1, 5 }, -- pink
  ["#d4d7d6"] = { "fg" }, ["#bfc2c1"] = { "fg" }, -- white
  ["#4d5a5e"] = { 8 }, ["#455155"] = { 8 }, ["#6d8086"] = { 8 }, ["#627379"] = { 8 }, -- grey
  ["#41535b"] = { 8, "bg" }, ["#3b4b52"] = { 8, "bg" }, -- ignored
}

local function hex_rgb(hex)
  return { tonumber(hex:sub(2, 3), 16), tonumber(hex:sub(4, 5), 16), tonumber(hex:sub(6, 7), 16) }
end

local function mix(a, b, t)
  return { a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t }
end

local function is_light()
  local bg = palette.bg
  return bg and (bg[1] * 299 + bg[2] * 587 + bg[3] * 114) / 1000 > 128
end

-- The colour to draw a Seti colour in.
local function color_for(hex)
  local stand_in = stand_ins[hex:lower()]
  if colors_mode == "theme" and stand_in then
    local first, second = palette[stand_in[1]], stand_in[2] and palette[stand_in[2]]
    if first and (second or not stand_in[2]) then
      return second and mix(first, second, 0.5) or first
    end
  end
  return hex_rgb(hex)
end

-- Picture data ----------------------------------------------------------------

local function read_mask(name)
  if masks[name] == nil then
    local file = io.open(dir .. "/masks/" .. name .. ".a8", "rb")
    masks[name] = file and file:read("*a") or false
    if file then file:close() end
  end
  return masks[name] or nil
end

-- A chevron, drawn here so it can take the theme's text colour.
local function chevron(open)
  local points = open and { { 13, 19 }, { 24, 30 }, { 35, 19 } } or { { 19, 13 }, { 30, 24 }, { 19, 35 } }
  local half = 1.7
  local function distance(px, py, a, b)
    local dx, dy = b[1] - a[1], b[2] - a[2]
    local t = math.max(0, math.min(1, ((px - a[1]) * dx + (py - a[2]) * dy) / (dx * dx + dy * dy)))
    local x, y = a[1] + t * dx - px, a[2] + t * dy - py
    return math.sqrt(x * x + y * y)
  end
  local bytes = {}
  for y = 0, SIZE - 1 do
    for x = 0, SIZE - 1 do
      local d = math.min(distance(x + 0.5, y + 0.5, points[1], points[2]), distance(x + 0.5, y + 0.5, points[2], points[3]))
      bytes[#bytes + 1] = string.char(math.floor(math.max(0, math.min(1, half + 0.5 - d)) * 255))
    end
  end
  return table.concat(bytes)
end

local function send(data)
  vim.api.nvim_ui_send(data)
end

-- Sends a mask in `rgb` as picture `id`, placed virtually over two cells.
local function transmit(id, mask, rgb)
  local r, g, b = string.char(math.floor(rgb[1])), string.char(math.floor(rgb[2])), string.char(math.floor(rgb[3]))
  local pixels = {}
  for i = 1, #mask do pixels[i] = r .. g .. b .. mask:sub(i, i) end
  local encoded = vim.base64.encode(table.concat(pixels))
  local chunk = 4096
  for start = 1, #encoded, chunk do
    local more = start + chunk <= #encoded and 1 or 0
    local control = start == 1
        and ("a=T,U=1,f=32,s=%d,v=%d,i=%d,c=2,r=1,q=2,m=%d"):format(SIZE, SIZE, id, more)
      or ("m=%d"):format(more)
    send("\27_G" .. control .. ";" .. encoded:sub(start, start + chunk - 1) .. "\27\\")
  end
end

local pending = {} -- id -> { mask, rgb }, for redrawing after a theme change

-- The text and highlight for a picture, sending it first if needed.
local function picture(key, mask_fn, rgb_fn)
  local id = images[key]
  if id == nil then
    local mask = next_id <= LAST_ID and mask_fn()
    if not mask then
      images[key] = false
      return nil
    end
    id = next_id
    next_id = next_id + 1
    images[key] = id
    pending[id] = { mask = mask_fn, rgb = rgb_fn }
    vim.api.nvim_set_hl(0, "RexFilesImage" .. id, { ctermfg = id })
    transmit(id, mask, rgb_fn())
  end
  if not id then return nil end
  return { text = PLACEHOLDER .. " ", highlight = "RexFilesImage" .. id }
end

-- Lookup ----------------------------------------------------------------------

local function definition(name)
  local light = is_light() and theme.light or {}
  local lower = name:lower()
  local function find(field, key)
    return (light[field] and light[field][key]) or theme[field][key]
  end
  local found = find("fileNames", lower)
  if found then return found end
  -- Longest compound extension first: "d.ts" before "ts".
  local rest = lower
  while true do
    local dot = rest:find(".", 2, true)
    if not dot then break end
    rest = rest:sub(dot + 1)
    found = find("fileExtensions", rest)
    if found then return found end
  end
  local language = language_names[lower] or languages[lower:match("%.([^.]+)$") or ""]
  return (language and find("languageIds", language)) or (light.file or theme.file)
end

-- The icon for a file, or nil when icons are off or couldn't be drawn.
function M.file(name, dim)
  if not M.ready then return nil end
  local key = definition(name)
  local def = theme.iconDefinitions[key]
  if not def or not def.fontCharacter then return nil end
  local glyph = def.fontCharacter:gsub("^\\", ""):upper()
  return picture(key .. (dim and ":dim" or ""), function() return read_mask(glyph) end, function()
    local rgb = color_for(def.fontColor or "#d4d7d6")
    return dim and palette.bg and mix(rgb, palette.bg, 0.45) or rgb
  end)
end

function M.chevron(open, dim)
  if not M.ready then return nil end
  return picture((open and "open" or "closed") .. (dim and ":dim" or ""), function() return chevron(open) end,
    function()
      local rgb = palette.fg or { 197, 197, 197 }
      return dim and palette.bg and mix(rgb, palette.bg, 0.45) or rgb
    end)
end

-- Setup -----------------------------------------------------------------------

local QUERIES = { 1, 2, 3, 4, 5, 8 }

local function parse_rgb(text)
  local r, g, b = text:match("rgb:(%x+)/(%x+)/(%x+)")
  if not r then return nil end
  local function channel(value) return tonumber(value, 16) / (16 ^ #value - 1) * 255 end
  return { channel(r), channel(g), channel(b) }
end

-- Asks the terminal for its colours and whether it draws pictures. Calls
-- `callback` once the answers are in, or after a short wait.
local function probe(callback)
  local done, answers, expected = false, 0, math.huge
  local group = vim.api.nvim_create_augroup("RexFilesIcons", { clear = true })
  local function finish()
    if done then return end
    done = true
    callback()
  end
  vim.api.nvim_create_autocmd("TermResponse", {
    group = group,
    callback = function(event)
      local sequence = event.data and event.data.sequence or event.data or ""
      if type(sequence) ~= "string" then return end
      local index, rest = sequence:match("^\27%]4;(%d+);(.*)")
      if index then palette[tonumber(index)] = parse_rgb(rest) end
      if sequence:match("^\27%]10;") then palette.fg = parse_rgb(sequence) end
      if sequence:match("^\27%]11;") then palette.bg = parse_rgb(sequence) end
      if sequence:match("^\27_Gi=31;OK") then M.enabled = true end
      answers = answers + 1
      if answers >= expected then finish() end
    end,
  })
  local queries = { "\27_Gi=31,s=1,v=1,a=q,t=d,f=24;AAAA\27\\", "\27]10;?\27\\", "\27]11;?\27\\" }
  for _, index in ipairs(QUERIES) do queries[#queries + 1] = ("\27]4;%d;?\27\\"):format(index) end
  expected = #queries
  send(table.concat(queries))
  vim.defer_fn(finish, 600)
end

-- Sends every picture again in the current colours, keeping their ids.
local function recolor()
  for id, entry in pairs(pending) do
    local mask = entry.mask()
    if mask then transmit(id, mask, entry.rgb()) end
  end
end

-- opts: { plugin = path, colors = "seti" | "theme", redraw = function }
function M.setup(opts)
  dir = opts.plugin .. "/deps/seti"
  colors_mode = opts.colors or "seti"
  -- Writing pictures to the terminal needs Neovim 0.12; the masks need install-deps.sh.
  if not vim.api.nvim_ui_send or not vim.uv.fs_stat(dir .. "/masks") then return end
  local file = io.open(dir .. "/vs-seti-icon-theme.json", "r")
  if not file then return end
  theme = vim.json.decode(file:read("*a"))
  file:close()
  on_ready = opts.redraw
  M.waiting = true
  probe(function()
    M.waiting = false
    M.ready = M.enabled
    if M.ready and on_ready then on_ready() end
  end)
  -- The theme may have changed while the pane was in the background.
  vim.api.nvim_create_autocmd("FocusGained", {
    callback = function()
      if not M.ready then return end
      local before = vim.inspect(palette)
      probe(function()
        M.ready = true
        if vim.inspect(palette) ~= before then recolor() end
      end)
    end,
  })
end

return M
