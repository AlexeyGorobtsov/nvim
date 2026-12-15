-- Подсветка Python / JS / TS через treesitter.
-- Парсеры и queries лежат в ~/.local/share/nvim/site (parser/, queries/).
-- Если их нет (другая машина), pcall оставит обычную regex-подсветку.
vim.treesitter.language.register("javascript", "javascriptreact")
vim.treesitter.language.register("tsx", "typescriptreact")

vim.api.nvim_create_autocmd("FileType", {
  group = vim.api.nvim_create_augroup("UserTreesitter", { clear = true }),
  pattern = { "python", "javascript", "javascriptreact", "typescript", "typescriptreact" },
  callback = function(args)
    pcall(vim.treesitter.start, args.buf)
  end,
})

require("local-plugins.code-roles").setup({
  mode = "roles", -- режим при старте: "off" (обычный catppuccin) | "roles" | "three"
  keymap = "<leader>ur",
})
