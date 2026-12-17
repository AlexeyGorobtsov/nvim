-- Shift+Enter в терминале nvim (Apple Terminal) = новая строка.
-- Apple Terminal присылает Shift+Enter как ESC+CR (<M-CR>). В gigacode ESC+CR
-- разбирается как Meta+Enter и отправляет сообщение, а «\» + Enter он сам
-- превращает в перенос строки.
if vim.env.TERM_PROGRAM ~= "Apple_Terminal" then return end

vim.keymap.set("t", "<M-CR>", "\\<CR>", { desc = "Shift+Enter = new line" })
