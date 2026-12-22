-- Конспект: сохранять примеры кода и объяснения в markdown-файл.
--   M.ask_claude()      — попросить Claude Code (в терминале nvim) записать последний ответ (/note)
--   M.save_selection()  — дописать выделенный текст (из любого буфера, в т.ч. терминала)
--   M.open()            — открыть конспект
local M = {}

local config = {
  file = vim.fn.expand("~/notes/python.md"),
  lang = "python",
  prefix = "<leader>k",
  claude_command = "/note",
}

local function ensure_file()
  vim.fn.mkdir(vim.fn.fnamemodify(config.file, ":h"), "p")
  if vim.fn.filereadable(config.file) == 0 then
    vim.fn.writefile({ "# Конспект по Python", "" }, config.file)
  end
end

local function append(lines)
  ensure_file()
  local f = io.open(config.file, "a")
  if not f then
    vim.notify("Не удалось открыть " .. config.file, vim.log.levels.ERROR)
    return false
  end
  f:write(table.concat(lines, "\n") .. "\n")
  f:close()
  -- если конспект открыт в буфере — перечитать
  local buf = vim.fn.bufnr(config.file)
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

  vim.ui.input({ prompt = "Заголовок: " }, function(title)
    if title == nil then return end
    if title == "" then title = as_code and "Пример" or "Заметка" end
    local block = { "", "## " .. title, "", "_" .. os.date("%Y-%m-%d") .. "_", "" }
    if as_code then table.insert(block, "```" .. config.lang) end
    vim.list_extend(block, lines)
    if as_code then table.insert(block, "```") end
    if append(block) then
      vim.notify("✓ Сохранено в " .. vim.fn.fnamemodify(config.file, ":~"))
    end
  end)
end

function M.open()
  ensure_file()
  if vim.bo.buftype == "terminal" or vim.api.nvim_buf_get_name(0) ~= "" then
    vim.cmd("vsplit")
  end
  vim.cmd.edit(vim.fn.fnameescape(config.file))
  vim.cmd("normal! G")
end

function M.setup(opts)
  config = vim.tbl_deep_extend("force", config, opts or {})
  config.file = vim.fn.expand(config.file)
  local p = config.prefix

  vim.keymap.set("n", p .. "k", M.ask_claude, { desc = "Конспект: Claude сохраняет последний ответ" })
  vim.keymap.set("n", p .. "o", M.open, { desc = "Конспект: открыть" })
  vim.keymap.set("x", p .. "s", function() M.save_selection(false) end, { desc = "Конспект: выделенное как текст" })
  vim.keymap.set("x", p .. "c", function() M.save_selection(true) end, { desc = "Конспект: выделенное как код" })

  vim.api.nvim_create_user_command("Notes", M.open, {})

  -- Подсветка кода внутри ```python ... ``` через treesitter (injections)
  vim.api.nvim_create_autocmd({ "BufReadPost", "BufNewFile" }, {
    pattern = vim.fn.fnamemodify(config.file, ":h") .. "/*.md",
    callback = function(args)
      pcall(vim.treesitter.start, args.buf, "markdown")
      vim.wo.conceallevel = 2
    end,
  })
end

return M
