-- Краткое объяснение выделенного или ответ на вопрос («как отменить последний коммит?») в окне справа.
--   M.ask()   — visual: про выделенное (пустой вопрос = «объясни»);
--               normal: вопрос без кода (пустой = открыть прошлый ответ);
--               в окне ответа: уточнение, прошлый вопрос и ответ уходят вместе с ним
--   M.history() — открыть файл со всеми вопросами и ответами
-- Отвечает первый установленный агент из списка agents, запуск разовый.

local M = {}

local config = {
  -- cmd — чем запускать, запрос идёт в stdin;
  -- system_flag — флаг для инструкции (без него она идёт в начале запроса);
  -- stream_json — агент печатает события stream-json, а не просто текст
  agents = {},
  keymap = "<leader>x",
  history_keymap = "<leader>X",
  -- не в репозитории конфига: сюда попадает выделенный код из любых проектов
  history = vim.fn.stdpath("data") .. "/explain/history.md",
}

local SYSTEM = [[
Ты — справка внутри Neovim. Отвечай по-русски, кратко: обычно 2–6 строк, без вступлений и выводов.
Если просят команду — сначала она сама в блоке кода, готовая к запуску, затем по строке на каждый неочевидный флаг.
Если просят объяснить код или команду — сначала одной фразой, что делает, затем только неочевидное: подвохи, побочные эффекты.
Необратимые и опасные команды помечай. Не уверен — так и скажи.
Не запускай инструменты и не меняй файлы: нужен только текст ответа.
Система: %s, shell: %s.]]

local last -- последний ответ: { buf, win, agent, prompt, entry, text, job }

local function find_agent()
  for _, agent in ipairs(config.agents) do
    if vim.fn.executable(agent.cmd[1]) == 1 then return agent end
  end
end

-- ── окно ──────────────────────────────────────────────────

local function visible(a)
  return a.win and vim.api.nvim_win_is_valid(a.win) and vim.api.nvim_win_get_buf(a.win) == a.buf
end

local function set_title(a, status)
  if visible(a) then vim.wo[a.win][0].winbar = " " .. a.agent.name .. status end
end

local function render(a, text)
  if not vim.api.nvim_buf_is_valid(a.buf) then return end
  vim.bo[a.buf].modifiable = true
  vim.api.nvim_buf_set_lines(a.buf, 0, -1, false, vim.split(vim.trim(text), "\n"))
  vim.bo[a.buf].modifiable = false
end

-- Окно справа с ответом или историей в текущей вкладке
local function side_win()
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.b[vim.api.nvim_win_get_buf(win)].explain_side then return win end
  end
end

-- Показать буфер справа на всю высоту: в уже открытом окне или в новом сплите
local function show(buf)
  local current, win = vim.api.nvim_get_current_win(), side_win()
  vim.b[buf].explain_side = true
  if win then
    if vim.api.nvim_win_get_buf(win) ~= buf then vim.api.nvim_win_set_buf(win, buf) end
    vim.api.nvim_set_current_win(win)
  else
    win = vim.api.nvim_open_win(buf, true, {
      split = "right",
      win = -1,
      width = math.min(90, math.max(50, math.floor(vim.o.columns * 0.4))),
    })
  end
  if win ~= current then vim.w[win].explain_from = current end -- куда вернуться после закрытия
  -- [0] — только для этого буфера: файл, открытый потом в этом окне, настройки не унаследует
  local wo = vim.wo[win][0]
  wo.wrap, wo.linebreak, wo.spell, wo.foldenable, wo.conceallevel = true, true, false, false, 2
  wo.number, wo.relativenumber, wo.signcolumn = false, false, "no"
  return win
end

local function open_win(a)
  a.win = show(a.buf)
  vim.wo[a.win][0].statusline = " Enter копировать · " .. config.keymap .. " уточнить · q закрыть"
  set_title(a, a.job and " · думает…" or "")
end

local function close()
  if #vim.api.nvim_tabpage_list_wins(0) == 1 then
    vim.cmd("silent! bprevious") -- последнее окно закрыть нельзя
    return
  end
  local from = vim.w.explain_from
  vim.api.nvim_win_close(0, false)
  if from and vim.api.nvim_win_is_valid(from) then vim.api.nvim_set_current_win(from) end
end

-- Первый блок кода; если его нет — весь ответ
local function copy(a)
  local code = {}
  local fence
  for _, line in ipairs(vim.split(a.text, "\n")) do
    if fence then
      if vim.trim(line) == fence then break end
      table.insert(code, line)
    else
      fence = line:match("^%s*(```+)")
    end
  end
  local text = #code > 0 and vim.trim(table.concat(code, "\n")) or vim.trim(a.text)
  if text == "" then return end
  vim.fn.setreg("+", text)
  vim.fn.setreg("0", text) -- p в этом конфиге вставляет из "0
  close()
  vim.notify("Скопировано: " .. vim.split(text, "\n")[1])
end

-- ── история ───────────────────────────────────────────────

-- entry: { question, where, code, filetype }
local function save(a)
  local e = a.entry
  local title = { os.date("%Y-%m-%d %H:%M"), a.agent.name }
  if e.where then table.insert(title, 2, e.where) end
  local lines = { "## " .. table.concat(title, " · "), "", "**Вопрос:** " .. e.question, "" }
  if e.code then
    local fence = "```"
    while e.code:find(fence, 1, true) do fence = fence .. "`" end
    vim.list_extend(lines, { fence .. e.filetype, e.code, fence, "" })
  end
  vim.list_extend(lines, { "**Ответ:**", "", vim.trim(a.text), "" })
  lines = vim.split(table.concat(lines, "\n"), "\n")

  local buf = vim.fn.bufnr(config.history)
  if buf ~= -1 and vim.bo[buf].modified then
    -- файл сейчас правят: дописываем в буфер, на диск попадёт вместе с правками
    vim.api.nvim_buf_set_lines(buf, -1, -1, false, lines)
    return
  end
  vim.fn.mkdir(vim.fn.fnamemodify(config.history, ":h"), "p")
  local ok, err = pcall(vim.fn.writefile, lines, config.history, "a")
  if not ok then return vim.notify("Объяснение: история не сохранена: " .. err, vim.log.levels.ERROR) end
  if buf ~= -1 and vim.api.nvim_buf_is_loaded(buf) then vim.cmd.checktime(buf) end
end

function M.history()
  if vim.fn.filereadable(config.history) == 0 then return vim.notify("Объяснение: история пока пустая") end
  local buf = vim.fn.bufadd(config.history)
  vim.bo[buf].buflisted = true
  local win = show(buf)
  vim.wo[win][0].winbar = " история"
  vim.wo[win][0].statusline = " [[ ]] прошлый / следующий · q закрыть %m"
  vim.keymap.set("n", "q", close, { buffer = buf, nowait = true, desc = "Закрыть" })
  for lhs, flags in pairs({ ["[["] = "bW", ["]]"] = "W" }) do
    vim.keymap.set("n", lhs, function()
      if vim.fn.search([[^## \d\{4}-\d\d-\d\d \d\d:\d\d · ]], flags) > 0 then vim.cmd("normal! zt") end
    end, { buffer = buf, nowait = true, desc = "История: другой вопрос" })
  end
  vim.cmd("normal! G$")
  vim.fn.search([[^## \d\{4}-\d\d-\d\d \d\d:\d\d · ]], "bcW")
  vim.cmd("normal! zt")
end

-- ── ввод ──────────────────────────────────────────────────

local input_win

-- Вопрос набирается в окне под текущим, а не в vim.ui.input: командная строка
-- однострочная и от вставленного кода оставляет только первую строку.
local function input(hint, on_submit)
  if input_win and vim.api.nvim_win_is_valid(input_win) then vim.api.nvim_win_close(input_win, true) end
  local from = vim.api.nvim_get_current_win()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  vim.b[buf].explain_input = true

  local ok, win = pcall(vim.api.nvim_open_win, buf, true, { split = "below", win = from, height = 6 })
  if not ok then -- текущее окно слишком низкое
    win = vim.api.nvim_open_win(buf, true, { split = "below", win = -1, height = 6 })
  end
  input_win = win
  local wo = vim.wo[win][0]
  wo.wrap, wo.linebreak, wo.spell, wo.number, wo.relativenumber, wo.signcolumn = true, true, false, false, false, "no"
  wo.winbar = " " .. hint
  wo.statusline = " ⏎ отправить · ⇧⏎ новая строка · Esc Esc отмена"

  local function done(submit)
    local text = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
    vim.api.nvim_win_close(win, true)
    if vim.api.nvim_win_is_valid(from) then vim.api.nvim_set_current_win(from) end
    if submit then on_submit(text) end
  end
  local function map(mode, lhs, rhs, opts)
    vim.keymap.set(mode, lhs, rhs, vim.tbl_extend("force", { buffer = buf, nowait = true }, opts or {}))
  end
  map("n", "<CR>", function() done(true) end)
  map("n", "<Esc>", function() done(false) end)
  map("n", "q", function() done(false) end)
  map("i", "<CR>", "<Esc><CR>", { remap = true })
  -- Apple Terminal присылает Shift+Enter как <M-CR>
  for _, lhs in ipairs({ "<S-CR>", "<M-CR>" }) do map("i", lhs, "<C-j>") end
  vim.cmd.startinsert()
end

-- ── запрос ────────────────────────────────────────────────

local function stop(a)
  if a and a.job then
    a.job:kill("sigterm")
    a.job = nil
  end
end

local function run(agent, prompt, entry)
  local old = last
  stop(old)
  local a = { agent = agent, prompt = prompt, entry = entry, text = "", buf = vim.api.nvim_create_buf(false, true) }
  last = a
  vim.bo[a.buf].bufhidden = "hide" -- закрытый ответ можно открыть снова
  vim.bo[a.buf].filetype = "markdown"
  pcall(vim.treesitter.start, a.buf, "markdown")
  vim.bo[a.buf].modifiable = false
  local function map(lhs, fn, desc) vim.keymap.set("n", lhs, fn, { buffer = a.buf, nowait = true, desc = desc }) end
  map("q", close, "Закрыть")
  map("<Esc>", close, "Закрыть")
  map("<CR>", function() copy(a) end, "Скопировать команду")

  local system = SYSTEM:format(jit.os == "OSX" and "macOS" or jit.os, vim.fn.fnamemodify(vim.o.shell, ":t"))
  local cmd = vim.deepcopy(agent.cmd)
  if agent.system_flag then
    vim.list_extend(cmd, { agent.system_flag, system })
  else
    prompt = system .. "\n\n" .. prompt
  end

  local pending, stderr, failure = "", "", nil
  local function on_event(line)
    local ok, e = pcall(vim.json.decode, line)
    if not ok or type(e) ~= "table" then return end
    if e.type == "stream_event" and e.event.type == "content_block_delta" and e.event.delta.type == "text_delta" then
      a.text = a.text .. e.event.delta.text
    elseif e.type == "result" and e.is_error then
      failure = type(e.result) == "string" and e.result or e.subtype
    end
  end

  local function on_stdout(_, data)
    if not data then return end
    if agent.stream_json then
      pending = pending .. data
      local lines = vim.split(pending, "\n")
      pending = table.remove(lines) -- последняя строка может прийти не целиком
      for _, line in ipairs(lines) do on_event(line) end
    else
      a.text = a.text .. data:gsub("\27%[[%d;?]*%a", ""):gsub("\r", "")
    end
    vim.schedule(function()
      if a.job and a.text ~= "" then render(a, a.text) end
    end)
  end

  local function on_exit(r)
    if not a.job then return end -- остановлен новым вопросом
    a.job = nil
    if r.code ~= 0 or failure or vim.trim(a.text) == "" then
      local why = vim.trim(failure or (stderr ~= "" and stderr) or a.text)
      a.text = ("Ошибка (код %d)\n\n%s"):format(r.code, why ~= "" and why or "агент ничего не ответил")
    else
      save(a)
    end
    render(a, a.text)
    set_title(a, "")
  end

  local ok, job = pcall(vim.system, cmd, {
    stdin = prompt,
    stdout = on_stdout,
    stderr = function(_, data) stderr = stderr .. (data or "") end,
    timeout = 120000,
  }, vim.schedule_wrap(on_exit))
  if not ok then return vim.notify("Объяснение: " .. job, vim.log.levels.ERROR) end
  a.job = job
  open_win(a)
  if old and vim.api.nvim_buf_is_valid(old.buf) then vim.api.nvim_buf_delete(old.buf, { force = true }) end
end

function M.ask()
  if vim.b.explain_input then return end
  local agent = find_agent()
  if not agent then
    local names = vim.tbl_map(function(a) return a.name end, config.agents)
    return vim.notify("Объяснение: не найден ни один агент: " .. table.concat(names, ", "), vim.log.levels.ERROR)
  end

  local mode = vim.fn.mode()
  local context, hint
  local entry = {}
  if mode:match("^[vV\22]") then
    local lines = vim.fn.getregion(vim.fn.getpos("v"), vim.fn.getpos("."), { type = mode })
    vim.api.nvim_feedkeys(vim.keycode("<Esc>"), "nx", false)
    if vim.trim(table.concat(lines)) == "" then return end
    local terminal = vim.bo.buftype == "terminal"
    entry.where = terminal and "терминал" or vim.fn.expand("%:t")
    entry.code, entry.filetype = table.concat(lines, "\n"), vim.bo.filetype
    context = ("%s\n<выделенное>\n%s\n</выделенное>"):format(
      terminal and "Выделено в терминале." or ("Файл: %s, тип: %s."):format(vim.fn.expand("%:t"), vim.bo.filetype),
      entry.code)
    hint = "Вопрос про выделенное (пусто — просто объяснить)"
  elseif last and vim.api.nvim_get_current_buf() == last.buf then
    if last.job then return vim.notify("Объяснение: ответ ещё не готов") end
    context = ("Прошлый вопрос:\n%s\n\nТвой ответ:\n%s"):format(last.prompt, last.text)
    entry.where = "уточнение"
    hint = "Уточнить"
  else
    hint = last and "Вопрос (пусто — прошлый ответ)" or "Вопрос"
  end

  input(hint, function(question)
    question = vim.trim(question)
    if question == "" then
      if mode == "n" then
        if last and vim.api.nvim_buf_is_valid(last.buf) then open_win(last) end
        return
      end
      question = "Объясни кратко."
    end
    entry.question = question
    run(agent, context and (context .. "\n\nВопрос: " .. question) or question, entry)
  end)
end

function M.setup(opts)
  config = vim.tbl_extend("force", config, opts or {})
  vim.keymap.set({ "n", "x" }, config.keymap, M.ask, { desc = "Кратко объяснить выделенное / задать вопрос" })
  vim.keymap.set("n", config.history_keymap, M.history, { desc = "История вопросов и ответов" })
end

return M
