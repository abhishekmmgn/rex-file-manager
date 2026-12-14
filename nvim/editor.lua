-- Loaded into the editor's Neovim, on top of your own config.
local dir, slot = vim.env.REXFILES_DIR, vim.env.REXFILES_SLOT
local state_file = dir .. "/" .. slot .. ".json"

vim.o.hidden = true -- keep unsaved files open when switching
vim.o.confirm = true -- ask before quitting with unsaved files
vim.o.autoread = true -- pick up edits made by agents
vim.o.mouse = "a"
vim.o.number = true
-- A "Press ENTER" message would keep Neovim running after its pane closed.
pcall(function() vim.o.messagesopt = "wait:600,history:500" end)

local function publish()
  local buffers = {}
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    local name = vim.api.nvim_buf_get_name(buf)
    if vim.bo[buf].buflisted and vim.bo[buf].buftype == "" and name ~= "" then
      buffers[#buffers + 1] = { path = name, modified = vim.bo[buf].modified }
    end
  end
  local tmp = state_file .. ".tmp"
  vim.fn.writefile({ vim.json.encode({ block = vim.env.REX_BLOCK, pid = vim.fn.getpid(), buffers = buffers }) }, tmp)
  vim.uv.fs_rename(tmp, state_file)
end

local group = vim.api.nvim_create_augroup("rexfiles", {})
vim.api.nvim_create_autocmd(
  { "BufModifiedSet", "BufWritePost", "BufEnter", "BufAdd", "BufDelete", "BufWipeout" },
  { group = group, callback = function() vim.schedule(publish) end }
)
-- Quitting clears the unsaved list. A closed pane leaves it behind, so the
-- explorer can still show what is unsaved. Only a deliberate quit (`:q`, `:qa!`)
-- fires ExitPre; losing the terminal does not.
local quitting = false
vim.api.nvim_create_autocmd("ExitPre", { group = group, callback = function() quitting = true end })
-- Still running after all: the quit was cancelled.
vim.api.nvim_create_autocmd({ "CursorMoved", "BufEnter" },
  { group = group, callback = function() quitting = false end })
vim.api.nvim_create_autocmd("VimLeavePre", {
  group = group,
  callback = function()
    local unsaved = vim.iter(vim.api.nvim_list_bufs()):any(function(buf) return vim.bo[buf].modified end)
    if quitting or not unsaved then os.remove(state_file) end
  end,
})

-- A swap file left by a closed pane holds unsaved edits: restore them instead
-- of showing Neovim's swap prompt. A swap file is only removed once its text is
-- known to be on disk, in the file or in the new swap file.
local recover = {} -- file path -> swap file (SwapExists has no buffer yet)
local function real(path) return vim.fn.resolve(vim.fn.fnamemodify(path, ":p")) end
vim.api.nvim_create_autocmd("SwapExists", {
  group = group,
  callback = function(event)
    local swap = vim.v.swapname
    local info = vim.fn.swapinfo(swap)
    if info.error or (info.pid > 0 and vim.uv.kill(info.pid, 0) == 0) then return end
    -- Don't trust info.dirty: it can read 0 for a swap that holds changes.
    recover[real(event.file)] = swap
    vim.v.swapchoice = "e"
  end,
})

local function restore(buf, swap)
  local ok, err = pcall(function()
    vim.api.nvim_buf_call(buf, function()
      vim.cmd("silent recover " .. vim.fn.fnameescape(swap))
      local path = vim.api.nvim_buf_get_name(buf)
      local same = vim.fn.filereadable(path) == 1
        and vim.deep_equal(vim.fn.readfile(path), vim.api.nvim_buf_get_lines(buf, 0, -1, false))
      if same then
        vim.bo[buf].modified = false
      else
        vim.cmd("silent preserve") -- write the recovered text to the new swap
        vim.notify("Restored unsaved changes. :w to keep them, :e! to discard.")
      end
      vim.cmd("filetype detect")
    end)
    os.remove(swap)
    -- Neovim only looks for a leftover swap under the first name, which was
    -- taken until now. Move this buffer's swap there.
    if vim.bo[buf].modified then
      vim.bo[buf].swapfile = false
      vim.bo[buf].swapfile = true
      vim.api.nvim_buf_call(buf, function() vim.cmd("silent preserve") end)
    end
  end)
  if not ok then
    vim.notify("Couldn't restore from " .. swap .. ": " .. tostring(err), vim.log.levels.ERROR)
  end
  publish()
end

vim.api.nvim_create_autocmd("BufWinEnter", {
  group = group,
  nested = true,
  callback = function(event)
    local path = real(vim.api.nvim_buf_get_name(event.buf))
    local swap = recover[path]
    if not swap then return end
    recover[path] = nil
    vim.schedule(function() restore(event.buf, swap) end)
  end,
})

function _G.RexFilesOpen(path)
  vim.cmd.stopinsert()
  local ok, err = pcall(vim.cmd, { cmd = "edit", args = { path }, magic = { file = false, bar = false } })
  if not ok then vim.notify(tostring(err), vim.log.levels.WARN) end
  publish()
end

-- Reopen files left unsaved by a closed pane, then return to the one asked for.
vim.api.nvim_create_autocmd("VimEnter", {
  group = group,
  callback = function()
    local ok, queue = pcall(vim.json.decode, vim.env.REXFILES_RESTORE or "[]")
    if not ok or #queue == 0 then return end
    queue[#queue + 1] = vim.api.nvim_buf_get_name(0)
    local function step(i)
      if not queue[i] then return end
      RexFilesOpen(queue[i])
      vim.defer_fn(function() step(i + 1) end, 150) -- recovery runs in between
    end
    vim.schedule(function() step(1) end)
  end,
})

local timer = assert(vim.uv.new_timer())
timer:start(1000, 1000, vim.schedule_wrap(function()
  if vim.api.nvim_get_mode().mode == "n" and vim.fn.getcmdwintype() == "" then
    pcall(vim.cmd, "silent! checktime")
  end
end))

publish()
