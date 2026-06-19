local M = {}

-- ---- Paths ----
local cache_dir = vim.fn.stdpath("data") .. "/sql-runner"
local cmd_file = cache_dir .. "/commands.json"
local conn_file = cache_dir .. "/connections.json"
local query_dir = vim.fn.expand("~/workspace/database/dw/queries")

vim.fn.mkdir(cache_dir, "p")
vim.fn.mkdir(query_dir, "p")

M.selected_command = nil

-- ---- JSON helpers ----
local function load_json(path)
  if vim.fn.filereadable(path) == 0 then
    return {}
  end
  local f = io.open(path, "r")
  if not f then
    return {}
  end
  local content = f:read("*a")
  f:close()
  local ok, data = pcall(vim.json.decode, content)
  if ok and data then
    return data
  end
  return {}
end

local function save_json(path, data)
  local ok, encoded = pcall(vim.json.encode, data)
  if not ok then
    vim.notify("[sql-runner] failed to encode JSON: " .. path, vim.log.levels.ERROR)
    return false
  end
  local f = io.open(path, "w")
  if not f then
    vim.notify("[sql-runner] cannot write: " .. path, vim.log.levels.ERROR)
    return false
  end
  f:write(encoded)
  f:close()
  return true
end

-- ---- Connections ----
-- connections.json shape:
-- { "current": "dvdrental_postgres",
--   "connections": {
--     "dvdrental_postgres": { "type":"postgres","host":"127.0.0.1","port":5432,
--                             "user":"jinheonyoon","password":"jinheonyoon","dbname":"dvdrental" } } }
local function ensure_connections()
  if vim.fn.filereadable(conn_file) == 1 then
    return
  end
  save_json(conn_file, {
    current = "dvdrental_postgres",
    connections = {
      dvdrental_postgres = {
        type = "postgres",
        host = "127.0.0.1",
        port = 5432,
        user = "jinheonyoon",
        password = "jinheonyoon",
        dbname = "dvdrental",
      },
    },
  })
end
ensure_connections()

-- Build a stdin-fed client command from a connection table.
local function build_command(conn)
  if type(conn) == "string" then
    return conn
  end
  local t = tostring(conn.type or "postgres"):lower()
  local function q(v)
    return vim.fn.shellescape(tostring(v))
  end
  if t == "postgres" or t == "pg" then
    return ("PGPASSWORD=%s psql -P pager=off -h %s -p %s -U %s -d %s -f -"):format(
      q(conn.password or conn.pass or ""),
      q(conn.host or "127.0.0.1"),
      q(conn.port or 5432),
      q(conn.user or ""),
      q(conn.dbname or conn.database or "")
    )
  elseif t == "mysql" then
    return ("mysql --table -h%s -P%s -u%s -p%s %s"):format(
      q(conn.host or "127.0.0.1"),
      q(conn.port or 3306),
      q(conn.user or "root"),
      q(conn.password or conn.pass or ""),
      q(conn.dbname or conn.database or "")
    )
  elseif t == "duckdb" then
    return ("duckdb %s"):format(q(conn.path or ""))
  end
  return conn.cmd or ""
end

-- Resolve the active connection (preferred) into { name, cmd }.
function M.get_current_connection()
  local data = load_json(conn_file)
  if type(data) ~= "table" or type(data.connections) ~= "table" then
    return nil
  end
  local cur = data.current
  local conn = cur and data.connections[cur] or nil
  if not conn then
    return nil
  end
  return { name = cur, cmd = build_command(conn), conn = conn }
end

-- Active runner: current connection first, then legacy selected_command.
local function resolve_run()
  local c = M.get_current_connection()
  if c and c.cmd ~= "" then
    return c.name, c.cmd
  end
  if M.selected_command then
    return M.selected_command.alias, M.selected_command.cmd
  end
  return nil, nil
end

-- ---- Telescope helper ----
local function telescope_select(items, title, on_select)
  local ok_pick, pickers = pcall(require, "telescope.pickers")
  local ok_find, finders = pcall(require, "telescope.finders")
  local ok_act, actions = pcall(require, "telescope.actions")
  local ok_st, action_state = pcall(require, "telescope.actions.state")
  local ok_conf, conf = pcall(require, "telescope.config")
  if not (ok_pick and ok_find and ok_act and ok_st and ok_conf) then
    vim.notify("[sql-runner] telescope.nvim is required.", vim.log.levels.ERROR)
    return
  end

  pickers
    .new({
      -- small centered box in the middle of the screen
      layout_strategy = "center",
      layout_config = {
        width = 0.5,
        height = 0.35,
        prompt_position = "top",
      },
      sorting_strategy = "ascending",
      border = true,
    }, {
      prompt_title = title,
      finder = finders.new_table({
        results = items,
        entry_maker = function(entry)
          return { value = entry.value, display = entry.display, ordinal = entry.ordinal }
        end,
      }),
      sorter = conf.values.generic_sorter({}),
      attach_mappings = function(prompt_bufnr, map)
        local select_fn = function()
          local sel = action_state.get_selected_entry()
          if sel then
            on_select(sel.value)
          end
          actions.close(prompt_bufnr)
        end
        map("i", "<CR>", select_fn)
        map("n", "<CR>", select_fn)
        return true
      end,
    })
    :find()
end

-- ---- Window helper ----
local function find_win_by_path(abs_path)
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    local buf = vim.api.nvim_win_get_buf(win)
    local name = vim.api.nvim_buf_get_name(buf)
    if name == abs_path then
      return win
    end
  end
  return nil
end

-- ---- Run query via stdin -> client ----
local function run_query(name, cmd, query_text)
  if not cmd or cmd == "" then
    vim.notify("[sql-runner] No command configured.", vim.log.levels.ERROR)
    return
  end

  local outfile = cache_dir .. "/sql.out"
  local abs_out = vim.fn.fnamemodify(outfile, ":p")

  local t0 = vim.loop.hrtime()
  vim.api.nvim_echo({ { "[sql-runner] Running " .. name .. " query…", "ModeMsg" } }, false, {})

  -- Example: PGPASSWORD=xxx psql -h ... -U ... -d ... -f -   (stdin)
  local result = vim.system({ vim.o.shell, "-c", cmd }, { stdin = query_text, text = true }):wait()

  if result.code ~= 0 then
    local msg = ("[sql-runner] command failed (code=%s)\n%s"):format(tostring(result.code), result.stderr or "")
    vim.notify(msg, vim.log.levels.ERROR)
    return
  end

  local f = io.open(outfile, "w")
  if not f then
    vim.notify("[sql-runner] cannot open output file", vim.log.levels.ERROR)
    return
  end
  f:write(result.stdout or "")
  f:close()

  local win = find_win_by_path(abs_out)
  if win then
    vim.api.nvim_set_current_win(win)
    vim.cmd("noautocmd edit!")
  else
    -- bottom split so the result panel is consistent regardless of layout
    vim.cmd("botright split " .. vim.fn.fnameescape(outfile))
  end

  -- Give the result window half of the editor height and stop line-wrapping
  -- so wide tables aren't visually "cut off".
  vim.cmd("resize " .. math.max(10, math.floor(vim.o.lines / 2)))
  vim.wo.wrap = false
  vim.wo.number = false
  vim.wo.relativenumber = false
  vim.wo.signcolumn = "no"
  vim.bo.filetype = "sql_output"
  vim.cmd("normal! gg")

  local ms = math.floor((vim.loop.hrtime() - t0) / 1e6)
  vim.api.nvim_echo({ { string.format("[sql-runner] %s query done in %d ms", name, ms), "ModeMsg" } }, false, {})
end

-- ---- Autoload first alias from commands.json ----
local function autoload_first_alias()
  local commands = load_json(cmd_file)
  for alias, cmd in pairs(commands) do
    M.selected_command = { alias = alias, cmd = cmd }
    break
  end
end
autoload_first_alias()

-- ---- Public API: select alias via Telescope ----
function M.select_command()
  local commands = load_json(cmd_file)
  if vim.tbl_isempty(commands) then
    vim.notify("[sql-runner] No commands in " .. cmd_file, vim.log.levels.WARN)
    return
  end
  local items = {}
  for alias, cmd in pairs(commands) do
    table.insert(items, {
      display = (M.selected_command and M.selected_command.alias == alias) and (alias .. " [current]") or alias,
      ordinal = alias,
      value = { alias = alias, cmd = cmd },
    })
  end
  telescope_select(items, "Select SQL Command", function(choice)
    M.selected_command = choice
    vim.notify(string.format('[sql-runner] Selected "%s"', choice.alias), vim.log.levels.INFO)
  end)
end

-- ---- Run: visual selection ----
function M.run_sql_selection()
  local name, cmd = resolve_run()
  if not cmd then
    vim.notify("[sql-runner] No connection/command selected.", vim.log.levels.ERROR)
    return
  end
  local query_text = table.concat(vim.fn.getline("'<", "'>"), "\n")
  run_query(name, cmd, query_text)
end

-- ---- Run: entire buffer ----
function M.run_sql_buffer()
  local name, cmd = resolve_run()
  if not cmd then
    vim.notify("[sql-runner] No connection/command selected.", vim.log.levels.ERROR)
    return
  end
  local bufnr = vim.api.nvim_get_current_buf()
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  run_query(name, cmd, table.concat(lines, "\n"))
end

-- ---- Query files workflow (~/database/work/queries) ----
local function list_sql_files()
  local pattern = query_dir .. "/**/*.sql"
  local files = vim.fn.glob(pattern, true, true)
  table.sort(files)
  return files
end

function M.save_query_file()
  vim.ui.input({ prompt = "Save as (without .sql): " }, function(name)
    if not name or name == "" then
      return
    end
    local path = query_dir .. "/" .. name .. ".sql"
    local lines = vim.fn.getline("'<", "'>")
    local f = io.open(path, "w")
    if not f then
      vim.notify("[sql-runner] Failed to save file: " .. path, vim.log.levels.ERROR)
      return
    end
    f:write(table.concat(lines, "\n"))
    f:close()
    vim.notify("[sql-runner] Saved: " .. path, vim.log.levels.INFO)
  end)
end

function M.open_query_file()
  local files = list_sql_files()
  if not files or vim.tbl_isempty(files) then
    vim.notify("[sql-runner] No .sql files in " .. query_dir, vim.log.levels.WARN)
    return
  end
  local items = {}
  for _, path in ipairs(files) do
    local disp = vim.fn.fnamemodify(path, ":~:.")
    table.insert(items, { display = disp, ordinal = disp, value = path })
  end
  telescope_select(items, "Open SQL File", function(path)
    vim.cmd("edit " .. vim.fn.fnameescape(path))
  end)
end

function M.remove_query_file()
  local files = list_sql_files()
  if not files or vim.tbl_isempty(files) then
    vim.notify("[sql-runner] No .sql files to remove.", vim.log.levels.WARN)
    return
  end
  local items = {}
  for _, path in ipairs(files) do
    local disp = vim.fn.fnamemodify(path, ":~:.")
    table.insert(items, { display = disp, ordinal = disp, value = path })
  end
  telescope_select(items, "Remove SQL File", function(path)
    local ok, err = os.remove(path)
    if ok then
      vim.notify("[sql-runner] Removed: " .. path, vim.log.levels.INFO)
    else
      vim.notify("[sql-runner] Failed: " .. (err or path), vim.log.levels.ERROR)
    end
  end)
end

-- ---- NEW: pick .sql from query_dir and RUN immediately ----
function M.run_sql_from_dir()
  local run_name, run_cmd = resolve_run()
  if not run_cmd then
    vim.notify("[sql-runner] No connection/command selected.", vim.log.levels.ERROR)
    return
  end
  local files = list_sql_files()
  if not files or vim.tbl_isempty(files) then
    vim.notify("[sql-runner] No .sql files in " .. query_dir, vim.log.levels.WARN)
    return
  end
  local items = {}
  for _, path in ipairs(files) do
    local disp = vim.fn.fnamemodify(path, ":~:.")
    table.insert(items, { display = disp, ordinal = disp, value = path })
  end
  telescope_select(items, "Run SQL From Dir", function(path)
    local lines = vim.fn.readfile(path)
    local sql = table.concat(lines or {}, "\n")
    local fname = vim.fn.fnamemodify(path, ":t")
    run_query(run_name and (run_name .. ":" .. fname) or fname, run_cmd, sql)
  end)
end

-- ---- Public API: select active DB connection via Telescope ----
-- Operates on the SAME config the F5 runner (scripts/sql-runner.py) uses, so
-- switching `current` here actually changes what F5 executes.
local function runner_config_path()
  local p = os.getenv("NVIM_SQL_RUNNER_CONFIG")
  if p and p ~= "" then
    return vim.fn.expand(p)
  end
  return vim.fn.expand("~/.config/nvim/sql-runner.json")
end

function M.select_connection()
  local cfg_path = runner_config_path()
  local data = load_json(cfg_path)
  if type(data) ~= "table" or type(data.connections) ~= "table" or vim.tbl_isempty(data.connections) then
    vim.notify("[sql-runner] No connections in " .. cfg_path, vim.log.levels.WARN)
    return
  end

  local items = {}
  for cname, conn in pairs(data.connections) do
    -- driver/dsn schema (config) with graceful fallback to host/db fields
    local meta = conn.dsn
      or string.format(
        "%s://%s:%s/%s",
        conn.driver or "?",
        conn.host or conn.database or conn.path or "?",
        tostring(conn.port or ""),
        conn.database or conn.dbname or ""
      )
    local label = string.format("%-22s [%s] %s", cname, conn.driver or "?", meta)
    table.insert(items, {
      display = (data.current == cname) and (label .. "  ◀ current") or label,
      ordinal = cname,
      value = cname,
    })
  end
  table.sort(items, function(a, b)
    return a.ordinal < b.ordinal
  end)

  telescope_select(items, "Select DB Connection", function(cname)
    -- Targeted replace of the `current` value to preserve the file's formatting.
    local f = io.open(cfg_path, "r")
    if not f then
      vim.notify("[sql-runner] cannot read: " .. cfg_path, vim.log.levels.ERROR)
      return
    end
    local raw = f:read("*a")
    f:close()

    local new_raw, n = raw:gsub('("current"%s*:%s*)"[^"]*"', '%1"' .. cname .. '"', 1)
    if n == 0 then
      -- no existing `current` key: fall back to decode→encode
      data.current = cname
      if save_json(cfg_path, data) then
        vim.notify(string.format('[sql-runner] Connection -> "%s"', cname), vim.log.levels.INFO)
      end
      return
    end

    local wf = io.open(cfg_path, "w")
    if not wf then
      vim.notify("[sql-runner] cannot write: " .. cfg_path, vim.log.levels.ERROR)
      return
    end
    wf:write(new_raw)
    wf:close()
    vim.notify(string.format('[sql-runner] Connection -> "%s"', cname), vim.log.levels.INFO)
  end)
end

return M
