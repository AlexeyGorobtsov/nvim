-- Подсветка Python / JS / TS через treesitter.
-- Парсеры и queries лежат в этом репозитории: parser/ и queries/.
-- parser/*.so собраны под macOS arm64; на другой платформе их нужно пересобрать,
-- иначе pcall оставит обычную regex-подсветку.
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
