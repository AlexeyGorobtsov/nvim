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

-- Keymaps for window navigation (работают и из терминала)
vim.keymap.set({ "n", "t" }, "<C-h>", "<cmd>wincmd h<CR>", { desc = "Move to window left" })
vim.keymap.set({ "n", "t" }, "<C-j>", "<cmd>wincmd j<CR>", { desc = "Move to window below" })
vim.keymap.set({ "n", "t" }, "<C-k>", "<cmd>wincmd k<CR>", { desc = "Move to window above" })
vim.keymap.set({ "n", "t" }, "<C-l>", "<cmd>wincmd l<CR>", { desc = "Move to window right" })

-- Сплиты и размеры окон
vim.keymap.set("n", "<leader>v", "<cmd>vsplit<CR>", { desc = "Vertical split" })
vim.keymap.set("n", "<leader>s", "<cmd>split<CR>", { desc = "Horizontal split" })
vim.keymap.set("n", "<leader>=", "<C-w>=", { desc = "Equalize windows" })
-- Размеры окон: Shift+стрелки (работают и из терминала).
-- В Apple Terminal Shift+↑/↓ надо добавить в профиль: Settings → Profiles → Keyboard, \033[1;2A и \033[1;2B
vim.keymap.set({ "n", "t" }, "<S-Up>", "<cmd>resize +2<CR>", { desc = "Increase window height" })
vim.keymap.set({ "n", "t" }, "<S-Down>", "<cmd>resize -2<CR>", { desc = "Decrease window height" })
vim.keymap.set({ "n", "t" }, "<S-Left>", "<cmd>vertical resize -4<CR>", { desc = "Decrease window width" })
vim.keymap.set({ "n", "t" }, "<S-Right>", "<cmd>vertical resize +4<CR>", { desc = "Increase window width" })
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

-- Paste from yank register (register 0) instead of default register
-- This preserves what you've copied when you delete something and then paste
vim.keymap.set("n", "p", '"0p', { noremap = true, desc = "Paste from yank register (normal mode)" })
vim.keymap.set("n", "P", '"0P', { noremap = true, desc = "Paste before cursor from yank register (normal mode)" })
vim.keymap.set("v", "p", '"0p', { noremap = true, desc = "Paste from yank register (visual mode)" })
vim.keymap.set("v", "P", '"0P', { noremap = true, desc = "Paste before cursor from yank register (visual mode)" })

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
