-- Basic editor settings
vim.opt.expandtab = true      -- Convert tabs to spaces
vim.opt.tabstop = 2           -- Number of spaces a tab counts for
vim.opt.softtabstop = 2       -- Number of spaces for a tab while editing
vim.opt.shiftwidth = 2        -- Number of spaces for each indentation level
vim.opt.modifiable = true     -- Allow buffer to be modified
vim.opt.number = true         -- Show line numbers
vim.opt.relativenumber = true -- Show relative line numbers for easier navigation
vim.opt.scrolloff = 8         -- Keep 8 lines visible above/below cursor when scrolling
vim.opt.smartindent = true    -- Smart auto-indenting
vim.opt.syntax = "on"         -- Enable syntax highlighting
-- vim.o.termguicolors = true    -- Enable true color support (Apple Terminal: только 256 цветов)

-- Force UTF-8
vim.opt.encoding = "utf-8"
vim.opt.fileencoding = "utf-8"

-- Set space as the leader key
vim.g.mapleader = " "

-- Clipboard settings
vim.opt.clipboard = "unnamedplus" -- Use system clipboard

-- Color scheme
vim.cmd('colorscheme catppuccin')
-- Apple Terminal не поддерживает truecolor: принудительные termguicolors/COLORTERM
-- дают неверные цвета, поэтому используем 256-цветную (cterm) палитру темы.
-- vim.env.TERM = "xterm-256color"
-- vim.opt.termguicolors = true
-- vim.env.COLORTERM = "truecolor"

-- Палитра ANSI для :terminal (catppuccin mocha). Без неё берутся цвета профиля
-- терминала (в Apple Terminal «Basic» — тёмно-синий и тёмно-красный), и код в ответах Claude почти не видно на тёмном фоне.
-- Читается при открытии терминала: уже открытые нужно пересоздать.
local ansi = {
  "#45475a", "#f38ba8", "#a6e3a1", "#f9e2af", "#89b4fa", "#f5c2e7", "#94e2d5", "#bac2de",
  "#585b70", "#f38ba8", "#a6e3a1", "#f9e2af", "#89b4fa", "#f5c2e7", "#94e2d5", "#a6adc8",
}
for i, color in ipairs(ansi) do
  vim.g["terminal_color_" .. (i - 1)] = color
end

-- Spell checking
vim.opt.spelllang = { "en_us", "ru_ru" } -- Set spell check languages to English and Russian
-- Включаем после первой отрисовки: загрузка русского словаря ~35 мс,
-- иначе она задерживает появление окна при старте.
vim.schedule(function()
  vim.go.spell = true
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if vim.bo[vim.api.nvim_win_get_buf(win)].buftype == "" then vim.wo[win].spell = true end
  end
end)

-- Disable spell checking in terminal buffers (it highlights hashes, logs, etc.)
vim.api.nvim_create_autocmd("TermOpen", {
  callback = function()
    vim.opt_local.spell = false
  end,
})


-- Устанавливаем встроенную русскую раскладку (для Windows/Linux используйте russian-jcukenwin)
-- Для macOS можно использовать russian-jcukenmac
vim.opt.keymap = "russian-jcukenwin"

-- По умолчанию при старте включаем английский ввод
vim.opt.iminsert = 0
vim.opt.imsearch = 0
-- Настраиваем стандартную статусную строку без плагинов
-- %f - имя файла, %m - изменен ли, %= - разделитель, %k - имя раскладки, %l/%c - строка/колонка
vim.opt.statusline = "%f %m %= %k %l:%c"
vim.keymap.set("i", "jj", "<C-^>", { desc = "Toggle Russian layout" })

-- Новые сплиты открываются справа и снизу (а не слева/сверху)
vim.opt.splitright = true
vim.opt.splitbelow = true

-- Запущен ли внутри текущего терминала вложенный (n)vim — например, git difftool / mergetool.
local function term_runs_vim()
  local pid = vim.b.terminal_job_pid
  if not pid then return false end
  local function walk(p, depth)
    if depth > 6 then return false end
    for _, child in ipairs(vim.api.nvim_get_proc_children(p) or {}) do
      local info = vim.api.nvim_get_proc(child)
      local name = info and info.name or ""
      if name:match("^n?vim") or name:match("^vimdiff") or name:match("^nvimdiff") then return true end
      if walk(child, depth + 1) then return true end
    end
    return false
  end
  return walk(pid, 0)
end

-- Терминальный маппинг: если внутри терминала вложенный vim — отдаём клавишу ему,
-- иначе выполняем команду во внешнем nvim.
local function tmap(lhs, cmd, desc)
  vim.keymap.set("n", lhs, "<cmd>" .. cmd .. "<CR>", { desc = desc })
  vim.keymap.set("t", lhs, function()
    if term_runs_vim() then return lhs end
    return "<cmd>" .. cmd .. "<CR>"
  end, { expr = true, desc = desc })
end

-- Keymaps for window navigation (работают и из терминала)
tmap("<C-h>", "wincmd h", "Move to window left")
tmap("<C-j>", "wincmd j", "Move to window below")
tmap("<C-k>", "wincmd k", "Move to window above")
tmap("<C-l>", "wincmd l", "Move to window right")

-- Сплиты и размеры окон
vim.keymap.set("n", "<leader>v", "<cmd>vsplit<CR>", { desc = "Vertical split" })
vim.keymap.set("n", "<leader>s", "<cmd>split<CR>", { desc = "Horizontal split" })
vim.keymap.set("n", "<leader>=", "<C-w>=", { desc = "Equalize windows" })
-- Размеры окон: Shift+стрелки (работают и из терминала).
-- В Apple Terminal Shift+↑/↓ надо добавить в профиль: Settings → Profiles → Keyboard, \033[1;2A и \033[1;2B
tmap("<S-Up>", "resize +2", "Increase window height")
tmap("<S-Down>", "resize -2", "Decrease window height")
tmap("<S-Left>", "vertical resize -4", "Decrease window width")
tmap("<S-Right>", "vertical resize +4", "Increase window width")
-- Запасной вариант: <leader>w, затем h/j/k/l или стрелки (можно зажать), любая другая клавиша — выход.
local function resize_mode()
  local step = {
    h = "vertical resize -4", ["<Left>"]  = "vertical resize -4",
    l = "vertical resize +4", ["<Right>"] = "vertical resize +4",
    j = "resize -2",          ["<Down>"]  = "resize -2",
    k = "resize +2",          ["<Up>"]    = "resize +2",
  }
  while true do
    vim.cmd.redraw()
    local ok, ch = pcall(vim.fn.getcharstr)
    local cmd = ok and step[vim.fn.keytrans(ch)]
    if not cmd then break end
    vim.cmd(cmd)
  end
end
vim.keymap.set("n", "<leader>w", resize_mode, { desc = "Resize mode (hjkl / arrows)" })

require("shift-enter")

-- Custom keymaps
vim.keymap.set("n", "<leader>h", ":nohlsearch<CR>", { desc = "Clear search highlighting" })
vim.keymap.set("n", "<leader>tn", ":tabnext<CR>", { desc = "Go to next tab" })
vim.keymap.set("n", "<leader>tp", ":tabprevious<CR>", { desc = "Go to previous tab" })
vim.keymap.set("n", "<leader>pv", ":Vex<CR>", { noremap = true, desc = "Open vertical explorer" })
vim.keymap.set("n", "<leader>pe", ":Ex<CR>", { noremap = true, desc = "Open explorer" })

-- p / P вставляют последнее скопированное, а не последнее удалённое (регистр "0).
-- Скопированное вне nvim (браузер, другой nvim) или через setreg("+") сначала переносится в "0.
-- Явно указанный регистр ("ap, ""p) работает как обычно.
local own_clipboard -- что сам nvim последним записал в буфер обмена (y, d, c, x)
vim.api.nvim_create_autocmd("TextYankPost", {
  group = vim.api.nvim_create_augroup("UserPaste", { clear = true }),
  callback = function()
    local reg = vim.v.event.regname
    if reg == "" or reg == "+" then own_clipboard = vim.v.event.regcontents end
  end,
})

local function sync_clipboard()
  local ok, lines = pcall(vim.fn.getreg, "+", 1, true)
  if not ok or #lines == 0 or vim.deep_equal(lines, own_clipboard) then return end
  vim.fn.setreg("0", lines, vim.fn.getregtype("+"))
  own_clipboard = lines
end
-- при возврате в терминал: чтобы dd перед p не затёр скопированное в браузере
vim.api.nvim_create_autocmd("FocusGained", { group = "UserPaste", callback = sync_clipboard })

for _, key in ipairs({ "p", "P" }) do
  vim.keymap.set({ "n", "x" }, key, function()
    local reg = vim.v.register
    if reg ~= "+" then return '"' .. reg .. key end
    sync_clipboard()
    return '"0' .. key
  end, { expr = true, desc = "Paste last yank, not last delete" })
end

-- disable scroll
vim.o.mouse = ""

-- Подсветка синтаксиса и filetype plugin indent в Neovim включены по умолчанию.
-- Явный `syntax on` здесь определял filetype файла ДО включения LSP, и lua_ls не стартовал.

-- Убираем жирный фон у границы и делаем его прозрачным
vim.api.nvim_set_hl(0, "FloatBorder", { link = "Normal" })
vim.opt.cursorline = true

vim.opt.foldmethod = "indent" -- Метод фолдинга: сворачивание по отступам
vim.opt.foldnestmax = 10      -- Максимальная глубина вложенности фолдов
vim.opt.foldenable = true     -- Включить фолдинг (возможность сворачивать код)
vim.opt.foldlevel = 15        -- Уровень фолдинга: блоки с отступом больше 15 будут свёрнуты
vim.opt.foldlevelstart = 15   -- Начальный уровень при открытии файла (блоки с отступом >2 будут свёрнуты)
-- Команды:
-- zc - закрыть фолд под курсором
-- zo - открыть фолд под курсором
-- za - переключить (toggle) фолд
-- zM - закрыть все фолды в файле
-- zR - открыть все фолды в файле
