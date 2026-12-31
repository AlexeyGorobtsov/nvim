-- Конспект: сохранять примеры кода и объяснения в markdown-файлы по темам
-- (notes/git.md, notes/python.md, ... в папке конфига). Тема = имя файла.
--   M.ask_claude()      — попросить Claude Code (в терминале nvim) записать последний ответ (/note)
--   M.save_selection()  — дописать выделенный текст (из любого буфера, в т.ч. терминала)
--   M.open(topic)       — открыть конспект (без темы — выбор из списка)
local M = {}

local config = {
  dir = vim.fn.stdpath("config") .. "/notes",
  -- тема → язык блока кода; для остальных тем язык = имя темы
  topics = { git = "bash", python = "python", js = "javascript" },
  prefix = "<leader>k",
  claude_command = "/note",
}

local NEW_TOPIC = "+ новая тема"

-- Темы из настроек + все файлы, которые уже лежат в папке
local function list_topics()
  local set = {}
  for topic in pairs(config.topics) do set[topic] = true end
  for _, path in ipairs(vim.fn.glob(config.dir .. "/*.md", true, true)) do
    set[vim.fn.fnamemodify(path, ":t:r")] = true
  end
  local topics = vim.tbl_keys(set)
  table.sort(topics)
  return topics
end

local function pick_topic(callback)
  local items = list_topics()
  table.insert(items, NEW_TOPIC)
  vim.ui.select(items, { prompt = "Тема конспекта:" }, function(choice)
    if not choice then return end
    if choice ~= NEW_TOPIC then return callback(choice) end
    vim.ui.input({ prompt = "Новая тема: " }, function(name)
      name = vim.trim(name or ""):gsub("[/%s]+", "-")
      if name ~= "" then callback(name) end
    end)
  end)
end

-- Путь к файлу темы; если файла ещё нет — создаёт
local function ensure_file(topic)
  local file = config.dir .. "/" .. topic .. ".md"
  vim.fn.mkdir(config.dir, "p")
  if vim.fn.filereadable(file) == 0 then
    vim.fn.writefile({ "# Конспект: " .. topic, "" }, file)
  end
  return file
end

local function append(file, lines)
  local f = io.open(file, "a")
  if not f then
    vim.notify("Не удалось открыть " .. file, vim.log.levels.ERROR)
    return false
  end
  f:write(table.concat(lines, "\n") .. "\n")
  f:close()
  -- если конспект открыт в буфере — перечитать
  local buf = vim.fn.bufnr(file)
  if buf ~= -1 and not vim.bo[buf].modified then
    vim.api.nvim_buf_call(buf, function() vim.cmd("checktime") end)
  end
  return true
end

-- Убрать артефакты вывода Claude Code в терминале: маркер «⏺», хвостовые
-- пробелы, общий отступ и пустые строки по краям.
local function clean(lines)
  local out = {}
  for _, l in ipairs(lines) do
    l = l:gsub("^%s*⏺%s?", ""):gsub("%s+$", "")
    table.insert(out, l)
  end
  while #out > 0 and out[1] == "" do table.remove(out, 1) end
  while #out > 0 and out[#out] == "" do table.remove(out) end
  local indent
  for _, l in ipairs(out) do
    if l ~= "" then
      local n = #l:match("^%s*")
      indent = indent and math.min(indent, n) or n
    end
  end
  if indent and indent > 0 then
    for i, l in ipairs(out) do out[i] = l:sub(indent + 1) end
  end
  return out
end

-- Терминал, где запущен Claude Code: текущий, если это он; иначе ищем
-- терминал, у процесса которого есть потомок «claude».
local function find_claude_term()
  local terms = {}
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(b) and vim.bo[b].buftype == "terminal" then
      table.insert(terms, b)
    end
  end
  if #terms == 0 then return nil end

  local children = {}
  for _, row in ipairs(vim.fn.systemlist({ "ps", "-A", "-o", "pid=,ppid=,comm=" })) do
    local pid, ppid, comm = row:match("^%s*(%d+)%s+(%d+)%s+(.+)$")
    if pid then
      children[ppid] = children[ppid] or {}
      table.insert(children[ppid], { pid = pid, comm = comm })
    end
  end
  local function has_claude(pid, depth)
    for _, c in ipairs(children[pid] or {}) do
      if c.comm:match("claude") or (depth < 3 and has_claude(c.pid, depth + 1)) then
        return true
      end
    end
    return false
  end

  local cur = vim.api.nvim_get_current_buf()
  table.sort(terms, function(a, b) return a == cur and b ~= cur end)
  for _, b in ipairs(terms) do
    local pid = vim.b[b].terminal_job_pid
    if pid and has_claude(tostring(pid), 0) then return b end
  end
  return nil
end

function M.ask_claude()
  local buf = find_claude_term()
  if not buf then
    vim.notify("Не нашёл терминал с Claude Code. Можно набрать " .. config.claude_command .. " прямо в нём.",
      vim.log.levels.WARN)
    return
  end
  vim.ui.input({ prompt = "Тема (Enter — Claude придумает сам): " }, function(topic)
    if topic == nil then return end
    local chan = vim.bo[buf].channel
    local text = config.claude_command .. (topic ~= "" and (" " .. topic) or "")
    vim.api.nvim_chan_send(chan, text)
    -- Enter отдельно: иначе TUI примет всё как вставку и не отправит
    vim.defer_fn(function() vim.api.nvim_chan_send(chan, "\r") end, 150)
    vim.notify("→ Claude: " .. text)
  end)
end

function M.save_selection(as_code)
  local mode = vim.fn.mode()
  local lines = vim.fn.getregion(vim.fn.getpos("v"), vim.fn.getpos("."), { type = mode })
  vim.api.nvim_feedkeys(vim.keycode("<Esc>"), "nx", false)
  lines = clean(lines)
  if #lines == 0 then return end

  pick_topic(function(topic)
    vim.ui.input({ prompt = "Заголовок: " }, function(title)
      if title == nil then return end
      if title == "" then title = as_code and "Пример" or "Заметка" end
      local block = { "", "## " .. title, "", "_" .. os.date("%Y-%m-%d") .. "_", "" }
      if as_code then table.insert(block, "```" .. (config.topics[topic] or topic)) end
      vim.list_extend(block, lines)
      if as_code then table.insert(block, "```") end
      local file = ensure_file(topic)
      if append(file, block) then
        vim.notify("✓ Сохранено в " .. vim.fn.fnamemodify(file, ":~"))
      end
    end)
  end)
end

function M.open(topic)
  if not topic or topic == "" then return pick_topic(M.open) end
  local file = ensure_file(topic)
  if vim.bo.buftype == "terminal" or vim.api.nvim_buf_get_name(0) ~= "" then
    vim.cmd("vsplit")
  end
  vim.cmd.edit(vim.fn.fnameescape(file))
  vim.cmd("normal! G")
end

-- Парсера bash в nvim нет, и treesitter красит весь блок ```bash как комментарий.
-- Выделяем сами команды; пояснения после # остаются серыми.
local ns = vim.api.nvim_create_namespace("notes_commands")
local SHELL = { bash = true, sh = true, zsh = true }

local function highlight_commands(buf)
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  local inside, shell = false, false
  for row, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
    local lang = line:match("^%s*```(%w*)")
    if lang then
      inside = not inside
      shell = inside and SHELL[lang] or false
    elseif shell then
      local comment = line:match("^%s*()#") or line:match("%s()#%s")
      local len = comment and comment - 1 or #line
      if len > 0 then
        vim.api.nvim_buf_set_extmark(buf, ns, row - 1, 0, { end_col = len, hl_group = "NotesCommand", priority = 200 })
      end
    end
  end
end

function M.setup(opts)
  config = vim.tbl_deep_extend("force", config, opts or {})
  config.dir = vim.fn.expand(config.dir)
  local p = config.prefix

  vim.keymap.set("n", p .. "k", M.ask_claude, { desc = "Конспект: Claude сохраняет последний ответ" })
  vim.keymap.set("n", p .. "o", function() M.open() end, { desc = "Конспект: открыть" })
  vim.keymap.set("x", p .. "s", function() M.save_selection(false) end, { desc = "Конспект: выделенное как текст" })
  vim.keymap.set("x", p .. "c", function() M.save_selection(true) end, { desc = "Конспект: выделенное как код" })

  vim.api.nvim_create_user_command("Notes", function(cmd) M.open(cmd.args) end, {
    nargs = "?",
    complete = function(lead)
      return vim.tbl_filter(function(t) return vim.startswith(t, lead) end, list_topics())
    end,
  })

  -- Подсветка кода внутри ```python ... ``` через treesitter (injections)
  vim.api.nvim_create_autocmd({ "BufReadPost", "BufNewFile" }, {
    pattern = config.dir .. "/*.md",
    callback = function(args)
      pcall(vim.treesitter.start, args.buf, "markdown")
      vim.wo.conceallevel = 2
    end,
  })

  vim.api.nvim_set_hl(0, "NotesCommand", { link = "String", default = true })
  vim.api.nvim_create_autocmd({ "BufReadPost", "TextChanged", "InsertLeave" }, {
    pattern = config.dir .. "/*.md",
    callback = function(args) highlight_commands(args.buf) end,
  })
end

return M
