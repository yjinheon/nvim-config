local M = {}

function M.run_file(command, file)
  local ext = (file or ""):match("%.([^.]+)$")

  if ext == "sql" then
    -- SQL output can be large: give it a full-width bottom split at half the
    -- editor height so results aren't cut off.
    local split_size = math.max(10, math.floor(vim.o.lines / 2))
    vim.cmd("botright " .. split_size .. "split")
  else
    -- Quick code runs: keep the compact 1/4-of-current-window split.
    local split_size = math.floor(vim.fn.winheight(0) / 4)
    vim.cmd(split_size .. "split")
  end

  vim.cmd("autocmd! TermClose <buffer> bdelete!")
  vim.cmd("terminal " .. command .. " " .. vim.fn.shellescape(file))
  vim.cmd("startinsert")
end

return M
