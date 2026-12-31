-- Ревью чужой ветки, не трогая свою: отдельный git worktree + .env + агент в новой вкладке.
--   M.pick()    — выбрать ветку (или #номер PR/MR) и открыть ревью
--   M.start()   — отправить агенту команду ревью с точным диапазоном коммитов
--   M.agent()   — сменить агента в текущей вкладке ревью (claude, codex, …)
--   M.remove()  — удалить worktree, который больше не нужен (для pre-pr/* и ai-task/* — вместе с веткой и отчётом)
--   M.pre_pr()  — своя ветка перед PR: ревью и исправления по кругу (pre-pr/pre-pr.py)
--   M.task()    — выполнить задание маленькими шагами, в конце тот же pre-pr (pre-pr/task.py)
-- Worktree лежат рядом с проектом: <папка проекта>/../.reviews/<проект>/<ветка>

local M = {}

local config = {
  remote = "origin",
  -- name — имя в списке; cmd — чем запускать; command — что отправить, %s — диапазон <merge-base>..HEAD;
  -- bin — какую программу искать, если cmd начинается не с неё.
  -- По умолчанию открывается первый установленный.
  agents = {
    { name = "claude", cmd = { "claude" }, command = "/code-review %s" },
  },
  bases = { "main", "master", "develop", "dev" }, -- кроме них проверяется <remote>/HEAD
  -- неотслеживаемые файлы, которые нужны в worktree (git pathspec)
  copy = { ":(glob)**/.env", ":(glob)**/.env.*", ":(glob).claude/settings.local.json" },
  skip_dirs = { "node_modules", ".venv", "venv", "dist", "build", "target", ".next" },
  -- тяжёлые папки: копируются в фоне через APFS clone (места почти не занимают)
  clone = { "node_modules" },
  prefix = "<leader>g",
}

local function notify(msg, level)
  vim.notify("Ревью: " .. msg, level or vim.log.levels.INFO)
end

local function fail(msg)
  notify(msg, vim.log.levels.ERROR)
end

-- ── git ───────────────────────────────────────────────────

-- GIT_TERMINAL_PROMPT=0: без сохранённого пароля fetch падает сразу, а не ждёт ввода
local function git_opts(cwd)
  return { cwd = cwd, text = true, env = { GIT_TERMINAL_PROMPT = "0" } }
end

local function git(cwd, args)
  local r = vim.system(vim.list_extend({ "git" }, args), git_opts(cwd)):wait()
  return r.code == 0, vim.trim(r.code == 0 and r.stdout or r.stderr)
end

local function git_async(cwd, args, cb)
  vim.system(vim.list_extend({ "git" }, args), git_opts(cwd), vim.schedule_wrap(function(r)
    cb(r.code == 0, vim.trim(r.code == 0 and r.stdout or r.stderr))
  end))
end

-- Основной checkout, даже если сейчас открыт worktree ревью
local function main_root()
  local ok, out = git(vim.fn.getcwd(), { "worktree", "list", "--porcelain" })
  return ok and out:match("^worktree ([^\n]+)") or nil
end

local function reviews_dir(root)
  return vim.fs.joinpath(vim.fs.dirname(root), ".reviews", vim.fs.basename(root))
end

-- «/» → «__», чтобы feature/a и feature-a не попали в одну папку
local function worktree_path(root, name)
  return vim.fs.joinpath(reviews_dir(root), (name:gsub("/", "__")))
end

local function is_worktree(path)
  return vim.uv.fs_stat(path .. "/.git") ~= nil
end

local function branches(root)
  local prefix = "refs/remotes/" .. config.remote .. "/"
  local ok, out = git(root, {
    "for-each-ref", "--sort=-committerdate",
    "--format=%(refname)%09%(authorname)%09%(committerdate:short)", prefix,
  })
  local items = {}
  for line in vim.gsplit(ok and out or "", "\n", { trimempty = true }) do
    local ref, author, date = line:match("^([^\t]+)\t([^\t]*)\t(.*)$")
    local name = ref and ref:sub(#prefix + 1)
    if name and name ~= "HEAD" then
      local open = is_worktree(worktree_path(root, name))
      table.insert(items, {
        name = name,
        text = ("%s %s  — %s, %s"):format(open and "●" or " ", name, author, date),
      })
    end
  end
  return items
end

-- База — та из основных веток, от которой ветка ушла ближе всего.
-- Ветки, куда всё уже влито (0 коммитов), пропускаем.
local function find_base(root, name, sha)
  local candidates = {}
  local ok, head = git(root, { "symbolic-ref", "-q", "--short", "refs/remotes/" .. config.remote .. "/HEAD" })
  if ok then table.insert(candidates, head) end
  for _, b in ipairs(config.bases) do
    table.insert(candidates, config.remote .. "/" .. b)
  end

  local best
  for _, ref in ipairs(candidates) do
    if ref ~= config.remote .. "/" .. name then
      local found, base = git(root, { "merge-base", ref, sha })
      if found then
        local _, n = git(root, { "rev-list", "--count", base .. ".." .. sha })
        local count = tonumber(n) or 0
        if count > 0 and (not best or count < best.count) then
          best = { ref = ref, sha = base, count = count }
        end
      end
    end
  end
  return best
end

-- ── выбор ветки: поле ввода с фильтром на лету ─────────────

local function open_picker(title, load, on_choice)
  local width = math.min(100, vim.o.columns - 4)
  local height = math.max(5, math.min(20, vim.o.lines - 10))
  local row = math.max(0, math.floor((vim.o.lines - height - 5) / 2))
  local col = math.floor((vim.o.columns - width) / 2)
  local ns = vim.api.nvim_create_namespace("review_picker")

  local list = vim.api.nvim_create_buf(false, true)
  local input = vim.api.nvim_create_buf(false, true)
  vim.bo[list].bufhidden, vim.bo[input].bufhidden = "wipe", "wipe"

  local list_win = vim.api.nvim_open_win(list, false, {
    relative = "editor", row = row + 3, col = col, width = width, height = height,
    style = "minimal", border = "rounded", focusable = false,
    footer = " Enter открыть · Ctrl+n/p или ↑↓ · Esc закрыть ", footer_pos = "center",
  })
  local input_win = vim.api.nvim_open_win(input, true, {
    relative = "editor", row = row, col = col, width = width, height = 1,
    style = "minimal", border = "rounded", title = " " .. title .. " ", title_pos = "center",
  })

  local items, shown, index = load(), {}, 1
  local closed = false

  local function draw()
    vim.api.nvim_buf_clear_namespace(list, ns, 0, -1)
    if #shown > 0 then
      vim.api.nvim_buf_set_extmark(list, ns, index - 1, 0, { line_hl_group = "PmenuSel" })
      vim.api.nvim_win_set_cursor(list_win, { index, 0 })
    end
  end

  local function query()
    return vim.trim(vim.api.nvim_buf_get_lines(input, 0, 1, false)[1] or "")
  end

  local function filter()
    if closed then return end
    local words = vim.split(vim.fn.tolower(query()), "%s+", { trimempty = true })
    shown = vim.tbl_filter(function(item)
      local text = vim.fn.tolower(item.text)
      for _, w in ipairs(words) do
        if not text:find(w, 1, true) then return false end
      end
      return true
    end, items)
    index = 1
    vim.api.nvim_buf_set_lines(list, 0, -1, false,
      #shown > 0 and vim.tbl_map(function(i) return i.text end, shown) or { "  ничего не найдено" })
    draw()
  end

  local function close()
    if closed then return end
    closed = true
    vim.cmd("stopinsert")
    for _, w in ipairs({ input_win, list_win }) do
      if vim.api.nvim_win_is_valid(w) then vim.api.nvim_win_close(w, true) end
    end
  end

  local function map(keys, fn)
    for _, key in ipairs(keys) do
      vim.keymap.set({ "i", "n" }, key, fn, { buffer = input, nowait = true })
    end
  end
  local function move(step)
    return function()
      if #shown == 0 then return end
      index = (index - 1 + step) % #shown + 1
      draw()
    end
  end
  map({ "<C-n>", "<Down>" }, move(1))
  map({ "<C-p>", "<Up>" }, move(-1))
  map({ "<Esc>", "<C-c>" }, close)
  map({ "<CR>" }, function()
    local choice, text = shown[index], query()
    close()
    -- после stopinsert, иначе новая вкладка откроется в режиме вставки
    vim.schedule(function() on_choice(choice, text) end)
  end)

  vim.api.nvim_create_autocmd({ "TextChangedI", "TextChanged" }, { buffer = input, callback = filter })
  vim.api.nvim_create_autocmd("WinLeave", { buffer = input, once = true, callback = vim.schedule_wrap(close) })
  filter()
  vim.cmd("startinsert")

  return {
    refresh = function()
      if closed then return end
      local current = shown[index] and shown[index].name
      items = load()
      filter()
      for i, item in ipairs(shown) do
        if item.name == current then index = i end
      end
      draw()
    end,
  }
end

-- ── worktree ──────────────────────────────────────────────

local function copy_files(root, path)
  local args = { "ls-files", "-z", "--others" }
  for _, dir in ipairs(config.skip_dirs) do
    vim.list_extend(args, { "-x", dir })
  end
  table.insert(args, "--")
  local ok, out = git(root, vim.list_extend(args, config.copy))
  local copied = {}
  for file in vim.gsplit(ok and out or "", "\0", { trimempty = true }) do
    local target = path .. "/" .. file
    -- lstat: файл из ветки (в том числе симлинк) не перезаписываем
    if not vim.uv.fs_lstat(target) then
      vim.fn.mkdir(vim.fs.dirname(target), "p")
      if vim.uv.fs_copyfile(root .. "/" .. file, target) then table.insert(copied, file) end
    end
  end
  return copied
end

local function clone_dirs(root, path)
  if vim.fn.has("mac") == 0 then return end
  for _, dir in ipairs(config.clone) do
    local from, to = root .. "/" .. dir, path .. "/" .. dir
    if vim.uv.fs_stat(from) and not vim.uv.fs_lstat(to) then
      -- сначала во временное имя внутри .reviews, чтобы не оставить половину папки
      local tmp = path .. "." .. dir .. ".tmp"
      vim.fn.delete(tmp, "rf")
      vim.system({ "cp", "-cR", from, tmp }, { text = true }, vim.schedule_wrap(function(r)
        if r.code == 0 and is_worktree(path) and vim.uv.fs_rename(tmp, to) then
          notify(dir .. " скопирован")
        else
          vim.system({ "rm", "-rf", tmp })
          if is_worktree(path) then notify("не удалось скопировать " .. dir, vim.log.levels.WARN) end
        end
      end))
    end
  end
end

-- Коммиты, которые есть только в этом worktree
local function own_commits(path)
  local _, n = git(path, { "rev-list", "--count", "HEAD", "--not", "--remotes", "--branches", "--glob=refs/review/*" })
  return tonumber(n) or 0
end

-- ── вкладка ───────────────────────────────────────────────

local function find_tab(path)
  for _, tab in ipairs(vim.api.nvim_list_tabpages()) do
    if vim.t[tab].review and vim.t[tab].review.path == path then return tab end
  end
end

local function term_alive(buf)
  if not buf or not vim.api.nvim_buf_is_valid(buf) then return false end
  local ok, r = pcall(vim.fn.jobwait, { vim.bo[buf].channel }, 0)
  return ok and r[1] == -1
end

local function installed_agents()
  return vim.tbl_filter(function(a)
    return vim.fn.executable(a.bin or a.cmd[1]) == 1
  end, config.agents)
end

-- Запустить агента в текущем окне и запомнить его терминал во вкладке
local function run_agent(review, agent)
  vim.cmd("enew")
  vim.fn.jobstart(agent.cmd, { term = true, cwd = review.path })
  review.term = vim.api.nvim_get_current_buf()
  review.agent = agent.name
  review.command = agent.command
  review.terms = review.terms or {}
  review.terms[agent.name] = review.term
  vim.t.review = review

  -- в список терминалов, чтобы Ctrl+\ скрывал и возвращал именно его
  local ok, runner = pcall(require, "local-plugins.taskrunner")
  if ok then
    table.insert(runner.terminals, {
      buf = review.term, chan = vim.bo[review.term].channel,
      name = agent.name .. " " .. review.name, cmd = table.concat(agent.cmd, " "), created = os.time(),
    })
    runner.last_terminal = #runner.terminals
  end
  vim.cmd("startinsert")
end

local function open_tab(review)
  vim.cmd("tabnew")
  vim.cmd("tcd " .. vim.fn.fnameescape(review.path))
  vim.t.review = review

  -- слева diff, чтобы читать его, пока работает агент
  local buf = vim.api.nvim_get_current_buf()
  vim.bo[buf].buftype, vim.bo[buf].bufhidden, vim.bo[buf].swapfile = "nofile", "wipe", false
  local _, diff = git(review.path, { "diff", "--stat", "--patch", review.range })
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(diff, "\n"))
  vim.bo[buf].modifiable = false
  vim.bo[buf].filetype = "diff"

  -- справа агент
  vim.cmd("botright vsplit")
  local agent = installed_agents()[1]
  if not agent then
    notify("ни один агент не найден, открываю обычный терминал", vim.log.levels.WARN)
    agent = { name = "терминал", cmd = { vim.o.shell } }
  end
  run_agent(review, agent)
end

-- ── открыть ревью ─────────────────────────────────────────

local function prepare(root, name, ref)
  local ok, sha = git(root, { "rev-parse", "--verify", ref .. "^{commit}" })
  if not ok then return fail("не нашёл " .. ref) end

  local base = find_base(root, name, sha)
  if not base then return fail("в " .. name .. " нет коммитов, которых нет в основной ветке") end

  local path = worktree_path(root, name)
  local note = {}

  if is_worktree(path) then
    local _, old = git(path, { "rev-parse", "HEAD" })
    if old ~= sha then
      -- автор допушил: обновляем, но локальные правки и коммиты не теряем
      local clean, status = git(path, { "status", "--porcelain", "--untracked-files=no" })
      if not clean or status ~= "" or own_commits(path) > 0 then
        notify("в worktree есть свои изменения, оставил старую версию ветки", vim.log.levels.WARN)
        sha = old
        base = find_base(root, name, sha) or base
      else
        local moved, err = git(path, { "checkout", "--quiet", "--detach", sha })
        if not moved then return fail(err) end
        table.insert(note, ("обновлено %s → %s"):format(old:sub(1, 8), sha:sub(1, 8)))
      end
    end
  else
    git(root, { "worktree", "prune" })
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    -- --detach: работает, даже если эта ветка уже открыта в основном checkout
    local added, err = git(root, { "worktree", "add", "--quiet", "--detach", path, sha })
    if not added then return fail(err) end
  end

  local copied = copy_files(root, path)
  if #copied > 0 then table.insert(note, "скопировано: " .. table.concat(copied, ", ")) end
  clone_dirs(root, path)

  local review = {
    root = root, name = name, path = path,
    -- merge-base, а не имя базы: иначе в diff попадут чужие коммиты из неё
    range = base.sha:sub(1, 12) .. "..HEAD",
  }
  table.insert(note, 1, ("%s ← %s, коммитов: %d"):format(base.ref, name, base.count))

  local tab = find_tab(path)
  if tab and #note == 1 and vim.t[tab].review.range == review.range and term_alive(vim.t[tab].review.term) then
    vim.api.nvim_set_current_tabpage(tab)
  else
    if tab then
      -- ветка изменилась или агент закрыт: открываем новую вкладку рядом
      vim.t[tab].review = nil
    end
    open_tab(review)
  end
  notify(table.concat(note, "\n"))
end

-- PR/MR по номеру: у GitHub и GitLab разные ref'ы, пробуем оба
local function fetch_number(root, number, cb)
  local ref = "refs/review/" .. number
  local function try(sources)
    local source = table.remove(sources, 1)
    if not source then return cb(false) end
    git_async(root, { "fetch", "--quiet", config.remote, ("+%s:%s"):format(source, ref) }, function(ok)
      if ok then cb(true, ref) else try(sources) end
    end)
  end
  try({ "refs/pull/" .. number .. "/head", "refs/merge-requests/" .. number .. "/head" })
end

function M.pick()
  local root = main_root()
  if not root then return fail("текущая папка не в git-репозитории") end

  -- список показываем сразу из локальных данных, fetch обновит его в фоне
  local fetched, waiting, picker = nil, nil, nil
  git_async(root, { "fetch", "--quiet", config.remote }, function(ok, err)
    fetched = true
    if not ok then notify("fetch не удался, показываю локальные данные\n" .. err, vim.log.levels.WARN) end
    if picker then picker.refresh() end
    if waiting then waiting() end
  end)
  local function after_fetch(fn)
    if fetched then return fn() end
    notify("жду git fetch…")
    waiting = fn
  end

  picker = open_picker("Ветка или #номер PR", function() return branches(root) end, function(choice, text)
    local number = text:match("^[#!](%d+)$")
    if number then
      after_fetch(function()
        fetch_number(root, number, function(ok, ref)
          if not ok then
            return fail("не нашёл PR #" .. number .. " (по номеру — только GitHub и GitLab, иначе выбери ветку)")
          end
          prepare(root, "pr-" .. number, ref)
        end)
      end)
    elseif choice then
      after_fetch(function()
        prepare(root, choice.name, "refs/remotes/" .. config.remote .. "/" .. choice.name)
      end)
    end
  end)
end

-- ── отправить агенту команду ──────────────────────────────

function M.start()
  local review = vim.t.review
  if not review then return fail("это не вкладка ревью, сначала " .. config.prefix .. "r") end
  if not review.command then return fail("здесь обычный терминал, выбери агента: " .. config.prefix .. "a") end
  local chan = vim.api.nvim_buf_is_valid(review.term) and vim.bo[review.term].channel or 0
  local text = review.command:gsub("%%s", review.range)
  if chan == 0 or not pcall(vim.api.nvim_chan_send, chan, text) then
    return fail(review.agent .. " закрыт, запустить снова: " .. config.prefix .. "a")
  end
  -- Enter отдельно: иначе TUI примет всё как вставку и не отправит
  vim.defer_fn(function() pcall(vim.api.nvim_chan_send, chan, "\r") end, 150)
  notify(review.agent .. " → " .. text)
end

-- ── сменить агента ────────────────────────────────────────

-- Прежний агент продолжает работать в фоне, к нему можно вернуться этим же меню
function M.agent()
  local review = vim.t.review
  if not review then return fail("это не вкладка ревью, сначала " .. config.prefix .. "r") end
  local tab = vim.api.nvim_get_current_tabpage()

  local items = vim.tbl_map(function(a)
    local alive = term_alive((review.terms or {})[a.name])
    local mark = a.name == review.agent and alive and "●" or alive and "○" or " "
    return { name = a.name, text = mark .. " " .. a.name, agent = a }
  end, installed_agents())
  if #items == 0 then return fail("ни один агент не найден") end

  open_picker("Агент (● текущий, ○ в фоне)", function() return items end, function(choice)
    if not choice or vim.api.nvim_get_current_tabpage() ~= tab then return end

    -- окно прежнего агента, а если его закрыли — новое справа
    local win = vim.fn.win_findbuf(review.term)
    win = vim.tbl_filter(function(w) return vim.api.nvim_win_get_tabpage(w) == tab end, win)[1]
    if win then vim.api.nvim_set_current_win(win) else vim.cmd("botright vsplit") end

    local buf = (review.terms or {})[choice.name]
    if not term_alive(buf) then return run_agent(review, choice.agent) end
    vim.api.nvim_win_set_buf(0, buf)
    review.term, review.agent, review.command = buf, choice.name, choice.agent.command
    vim.t.review = review
    vim.cmd("startinsert")
  end)
end

-- ── своя ветка перед PR ───────────────────────────────────

local running = {} -- папки .files, над которыми сейчас работает скрипт

-- Запустить pre-pr/<script> в новой вкладке. results: код выхода → { что сказать, какой файл открыть рядом }
local function run_script(script, cwd, agent, files, results)
  vim.cmd("tabnew")
  vim.cmd("tcd " .. vim.fn.fnameescape(cwd))
  local tab = vim.api.nvim_get_current_tabpage()
  running[files] = true
  vim.fn.jobstart({ "python3", vim.fs.joinpath(vim.fn.stdpath("config"), "pre-pr", script), "--agent", agent }, {
    term = true,
    cwd = cwd,
    on_exit = function(_, code)
      running[files] = nil
      -- код не из results — ошибка или Ctrl+C: файлы старые или неполные
      local text, name = unpack(results[code] or { script .. " остановлен, причина в терминале" })
      notify(text, code == 0 and vim.log.levels.INFO or vim.log.levels.WARN)
      vim.cmd("checktime") -- скрипт мог изменить уже открытый файл
      local path = name and files .. "/" .. name
      if path and vim.api.nvim_tabpage_is_valid(tab) and vim.uv.fs_stat(path) then
        vim.api.nvim_win_call(vim.api.nvim_tabpage_get_win(tab), function()
          vim.cmd("botright vsplit " .. vim.fn.fnameescape(path))
        end)
      end
    end,
  })
end

-- Корень проекта и ветка, в которой сейчас работаем
local function own_branch()
  local ok, cwd = git(vim.fn.getcwd(), { "rev-parse", "--show-toplevel" })
  if not ok then return fail("текущая папка не в git-репозитории") end
  local on_branch, branch = git(cwd, { "symbolic-ref", "--short", "-q", "HEAD" })
  if not on_branch then return fail("сейчас не выбрана ветка") end
  return cwd, branch
end

function M.pre_pr()
  local cwd, branch = own_branch()
  if not cwd then return end
  -- в worktree задания pre-pr работает прямо в нём
  local files = (vim.startswith(branch, "ai-task/") and cwd or worktree_path(main_root(), "pre-pr/" .. branch)) .. ".files"

  local items = vim.tbl_map(function(a) return { name = a.name, text = "  " .. a.name } end, installed_agents())
  if #items == 0 then return fail("ни один агент не найден") end
  open_picker("Перед PR: " .. branch, function() return items end, function(choice)
    if not choice then return end
    run_script("pre-pr.py", cwd, choice.name, files, {
      [0] = { "готово к PR", "report.md" },
      [1] = { "закончено, нужен ты", "report.md" },
    })
  end)
end

-- ── задание маленькими шагами ─────────────────────────────

local function open_task_file(path)
  vim.cmd("botright vsplit " .. vim.fn.fnameescape(path))
  if vim.uv.fs_stat(path) or vim.api.nvim_buf_line_count(0) > 1 then return end
  local lines = {
    "<!--",
    "Что должно получиться, где это в проекте, чего не трогать. Требования лучше списком: по ним потом идёт приёмка.",
    "Написал — снова " .. config.prefix .. "t, сохранится само.",
    "-->",
    "",
    "",
  }
  vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
  vim.api.nvim_win_set_cursor(0, { #lines, 0 })
end

-- Правки в task.md и plan.md, которые забыли сохранить
local function save_buffers(dir)
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.bo[buf].modified and vim.startswith(vim.api.nvim_buf_get_name(buf), dir .. "/") then
      vim.api.nvim_buf_call(buf, function() vim.cmd("silent write") end)
    end
  end
end

-- Что скрипт сделает при запуске: по task.json
local function task_progress(files)
  local ok, lines = pcall(vim.fn.readfile, files .. "/task.json")
  local decoded, state = pcall(vim.json.decode, ok and table.concat(lines, "\n") or "")
  local steps = decoded and state.steps or {}
  if #steps == 0 then return "составить план" end
  local left = #vim.tbl_filter(function(s) return s.status == "todo" end, steps)
  if left == 0 then return "все шаги сделаны, приёмка и ревью" end
  return ("выполнять план, сделано %d из %d"):format(#steps - left, #steps)
end

function M.task()
  local cwd, branch = own_branch()
  if not cwd then return end
  if vim.startswith(branch, "ai-task/") then return fail("это рабочая ветка задания, запусти из своей папки проекта") end
  local files = worktree_path(main_root(), "ai-task/" .. branch) .. ".files"
  if running[files] then return fail("задание уже выполняется, смотри вкладку с терминалом") end

  vim.fn.mkdir(files, "p")
  save_buffers(files)
  if not vim.uv.fs_stat(files .. "/task.md") then return open_task_file(files .. "/task.md") end

  local progress = task_progress(files)
  local items = vim.tbl_map(function(a)
    return { name = a.name, text = ("  ▶ %s — %s"):format(a.name, progress) }
  end, installed_agents())
  for _, file in ipairs({ { "task.md", "задание" }, { "plan.md", "план" }, { "result.md", "итог" } }) do
    if vim.uv.fs_stat(files .. "/" .. file[1]) then
      table.insert(items, { name = file[1], text = "  открыть " .. file[2], file = files .. "/" .. file[1] })
    end
  end
  open_picker("Задание: " .. branch, function() return items end, function(choice)
    if not choice then return end
    if choice.file then return open_task_file(choice.file) end
    run_script("task.py", cwd, choice.name, files, {
      [0] = { "задание выполнено и проверено", "result.md" },
      [1] = { "задание закончено, нужен ты", "result.md" },
      [3] = { "посмотри план, потом снова " .. config.prefix .. "t", "plan.md" },
      [4] = { "ответь на вопросы, потом снова " .. config.prefix .. "t", "task.md" },
    })
  end)
end

-- ── удалить ───────────────────────────────────────────────

local function close_review(path)
  for _, tab in ipairs(vim.api.nvim_list_tabpages()) do
    local review = vim.t[tab].review
    if review and review.path == path then
      if #vim.api.nvim_list_tabpages() == 1 then vim.cmd("tabnew") end
      vim.cmd(vim.api.nvim_tabpage_get_number(tab) .. "tabclose")
    end
  end
  -- терминалы, запущенные в этой папке (и из устаревших вкладок тоже)
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.bo[buf].buftype == "terminal"
      and vim.startswith(vim.api.nvim_buf_get_name(buf), "term://" .. vim.fn.fnamemodify(path, ":~") .. "//") then
      vim.api.nvim_buf_delete(buf, { force = true })
    end
  end
end

-- pre-pr/feature/a → feature/a
local function own_name(branch)
  return (branch:gsub("^pre%-pr/", ""):gsub("^ai%-task/", ""))
end

-- Коммиты скрипта, которых нет ни в одной другой ветке. Забранные через cherry-pick не считаются.
-- nil — проверить не удалось
local function pending_fixes(root, branch)
  local ok, log = git(root, {
    "log", "--format=%H %h %s", "refs/heads/" .. branch,
    "--not", "--exclude=pre-pr/*", "--exclude=ai-task/*", "--branches", "--remotes",
  })
  if not ok then return nil, log end
  local taken = {}
  local found, cherry = git(root, { "cherry", "refs/heads/" .. own_name(branch), "refs/heads/" .. branch })
  for sha in (found and cherry or ""):gmatch("%- (%x+)") do taken[sha] = true end

  local fixes = {}
  for line in vim.gsplit(log, "\n", { trimempty = true }) do
    local sha, text = line:match("^(%x+) (.*)$")
    if not taken[sha] then table.insert(fixes, text) end
  end
  return fixes
end

-- Открытые worktree и всё, что осталось от pre-pr и заданий: ветка или отчёт без worktree
local function removable(root)
  local dir, items, by_path = reviews_dir(root), {}, {}
  local function add(path, name)
    if not by_path[path] then
      by_path[path] = { name = name, text = "  " .. name, path = path }
      table.insert(items, by_path[path])
    end
    return by_path[path]
  end

  for name, kind in vim.fs.dir(dir) do
    local path = vim.fs.joinpath(dir, name)
    if kind == "directory" and is_worktree(path) then
      add(path, (name:gsub("__", "/")))
    elseif kind == "directory" and (name:match("^pre%-pr__.*%.files$") or name:match("^ai%-task__.*%.files$")) then
      add(path:sub(1, -#".files" - 1), (name:sub(1, -#".files" - 1):gsub("__", "/")))
    end
  end

  local _, out = git(root, { "for-each-ref", "--format=%(refname)", "refs/heads/pre-pr/", "refs/heads/ai-task/" })
  for ref in out:gmatch("refs/heads/([^\n]+)") do
    local path = worktree_path(root, ref)
    -- в worktree может быть открыта чужая ветка с таким же именем, тогда локальную не трогаем
    local open, head = is_worktree(path), nil
    if open then _, head = git(path, { "symbolic-ref", "--short", "-q", "HEAD" }) end
    if not open or head == ref then
      local item = add(path, ref)
      item.name, item.text, item.branch = ref, "  " .. ref, ref
    end
  end
  return items
end

-- worktree → ветка → отчёт: пока worktree есть, git не даст удалить ветку
local function remove_item(root, item)
  local files = item.path .. ".files"

  local function remove_rest()
    if item.branch then
      git(root, { "worktree", "prune" }) -- папку могли удалить вручную
      local ok, err = git(root, { "branch", "-D", item.branch })
      if not ok then return fail(err) end
    end
    if vim.uv.fs_stat(files) then
      for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        if vim.startswith(vim.api.nvim_buf_get_name(buf), files .. "/") then
          pcall(vim.api.nvim_buf_delete, buf, {})
        end
      end
      if vim.fn.delete(files, "rf") ~= 0 then return fail("не удалось удалить " .. files) end
    end
    notify("удалено " .. item.name)
  end

  if not is_worktree(item.path) then return remove_rest() end
  close_review(item.path)
  git_async(root, { "worktree", "remove", "--force", item.path }, function(ok, err)
    if ok then remove_rest() else fail(err) end
  end)
end

function M.remove()
  local root = main_root()
  if not root then return fail("текущая папка не в git-репозитории") end
  local items = removable(root)
  if #items == 0 then return notify("удалять нечего") end

  open_picker("Удалить ревью", function() return items end, function(item)
    if not item then return end
    if running[item.path .. ".files"] then
      return fail("скрипт ещё работает над " .. item.name .. ", дождись конца или закрой его терминал")
    end

    local warn = {}
    if is_worktree(item.path) then
      local ok, status = git(item.path, { "status", "--porcelain" })
      if not ok then return fail(status) end
      if status ~= "" then table.insert(warn, "Незакоммиченное:\n" .. status) end
      local commits = item.branch and 0 or own_commits(item.path)
      if commits > 0 then table.insert(warn, "Своих коммитов: " .. commits) end
    end
    if item.branch then
      local fixes, err = pending_fixes(root, item.branch)
      if not fixes then return fail(err) end
      if #fixes > 0 then
        table.insert(warn, ("Незабранные коммиты (%d):\n%s"):format(#fixes, table.concat(fixes, "\n")))
      end
    end
    if #warn > 0 then
      local msg = ("%s\n\n%s\n\nУдалить вместе с этим?"):format(item.name, table.concat(warn, "\n\n"))
      if vim.fn.confirm(msg, "&Нет\n&Да, удалить", 1) ~= 2 then return end
    end
    remove_item(root, item)
  end)
end

function M.setup(opts)
  config = vim.tbl_extend("force", config, opts or {})
  local p = config.prefix
  vim.keymap.set("n", p .. "r", M.pick, { desc = "Ревью: выбрать ветку и открыть" })
  vim.keymap.set("n", p .. "s", M.start, { desc = "Ревью: запустить агента" })
  vim.keymap.set("n", p .. "a", M.agent, { desc = "Ревью: сменить агента" })
  vim.keymap.set("n", p .. "p", M.pre_pr, { desc = "Своя ветка перед PR: ревью и исправления" })
  vim.keymap.set("n", p .. "t", M.task, { desc = "Задание: план, выполнение по шагам, ревью" })
  vim.keymap.set("n", p .. "x", M.remove, { desc = "Ревью: удалить worktree (pre-pr и задание — с веткой и отчётом)" })
end

return M
