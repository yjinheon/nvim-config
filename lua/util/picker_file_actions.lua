-- File create / delete / rename actions for the Snacks `files` picker,
-- so files can be managed without opening the explorer.
-- Paths typed in prompts are relative to the picker cwd (e.g. LazyVim root dir), not the editor cwd.
local M = {}

local function picker_cwd(picker)
  return vim.fs.normalize(picker:cwd())
end

-- `path` relative to `cwd`, or `path` unchanged when it is outside `cwd`.
local function relative(path, cwd)
  local prefix = cwd:sub(-1) == "/" and cwd or cwd .. "/"
  return path:sub(1, #prefix) == prefix and path:sub(#prefix + 1) or path
end

-- Absolute, normalized path for prompt input. Keeps a trailing "/" out of the result.
local function resolve(value, cwd)
  value = vim.trim(value)
  if value:sub(1, 2) == "~/" then
    value = vim.env.HOME .. value:sub(2)
  end
  return vim.fs.normalize(value:sub(1, 1) == "/" and value or cwd .. "/" .. value)
end

-- Buffer for `path`, compared literally (vim.fn.bufnr treats its argument as a pattern,
-- which breaks on names like `[id].tsx`).
local function find_buf(path)
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    local name = vim.api.nvim_buf_get_name(buf)
    if name ~= "" and vim.fs.normalize(name) == path then
      return buf
    end
  end
end

local function is_blank(value)
  return not value or value:match("^%s*$") ~= nil
end

function M.add(picker)
  local cwd = picker_cwd(picker)
  local item = picker:current()
  local dir = item and vim.fs.normalize(vim.fs.dirname(Snacks.picker.util.path(item))) or cwd
  Snacks.input({
    prompt = 'New file or directory (directories end with "/")',
    default = dir == cwd and "" or relative(dir, cwd) .. "/",
  }, function(value)
    if is_blank(value) then
      return
    end
    local is_dir = vim.trim(value):sub(-1) == "/"
    local path = resolve(value, cwd)
    if not is_dir and vim.uv.fs_stat(path) then
      Snacks.notify.warn("File already exists:\n- `" .. path .. "`")
      return
    end
    vim.fn.mkdir(is_dir and path or vim.fs.dirname(path), "p")
    if is_dir then
      Snacks.notify.info("Created directory `" .. relative(path, cwd) .. "/`")
      picker:find()
      return
    end
    local fd, err = io.open(path, "w")
    if not fd then
      Snacks.notify.error("Failed to create `" .. path .. "`:\n" .. tostring(err))
      return
    end
    fd:close()
    picker:close()
    vim.cmd.edit(vim.fn.fnameescape(path))
  end)
end

function M.delete(picker)
  local paths = vim.tbl_map(Snacks.picker.util.path, picker:selected({ fallback = true }))
  if #paths == 0 then
    return
  end
  local cwd = picker_cwd(picker)
  local what = #paths == 1 and relative(vim.fs.normalize(paths[1]), cwd) or (#paths .. " files")
  Snacks.picker.util.confirm("Delete " .. what .. "?", function()
    for _, path in ipairs(paths) do
      path = vim.fs.normalize(path)
      local buf = find_buf(path)
      if buf then
        Snacks.bufdelete({ buf = buf, force = true, wipe = true })
      end
      if vim.fn.delete(path, "rf") ~= 0 then
        Snacks.notify.error("Failed to delete `" .. path .. "`")
      end
    end
    picker.list:set_selected()
    picker:find()
  end)
end

function M.rename(picker, item)
  if not item then
    return
  end
  local cwd = picker_cwd(picker)
  local from = vim.fs.normalize(Snacks.picker.util.path(item))
  local current = relative(from, cwd)
  Snacks.input({ prompt = "Rename to", default = current }, function(value)
    if is_blank(value) or vim.trim(value) == current then
      return
    end
    local to = resolve(value, cwd)
    if vim.uv.fs_stat(to) then
      Snacks.notify.warn("File already exists:\n- `" .. to .. "`")
      return
    end
    vim.fn.mkdir(vim.fs.dirname(to), "p")
    -- Snacks.rename also sends LSP willRename/didRename and updates open buffers.
    Snacks.rename.rename_file({
      from = from,
      to = to,
      on_rename = function()
        picker:find()
      end,
    })
  end)
end

M.actions = {
  files_add = M.add,
  files_del = M.delete,
  files_rename = M.rename,
}

-- Normal-mode keys (press <Esc> in the prompt first), same as the Snacks explorer.
-- Alt keys are avoided because the herdr multiplexer owns most of them.
M.keys = {
  a = "files_add",
  d = "files_del",
  r = "files_rename",
}

return M
