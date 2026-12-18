-- Markdown: выравнивание таблиц и превью в браузере.
-- Модули грузятся только при первом использовании.
local M = {}

local function tables() return require("local-plugins.markdown-render.table") end
local function preview() return require("local-plugins.markdown-render.preview") end

local function format_tables(line1, line2)
  local count, changed = tables().format_buffer(0, line1, line2)
  vim.notify(count == 0 and "Таблиц не найдено"
    or ("Таблиц: %d, изменено строк: %d"):format(count, changed))
end

function M.setup(opts)
  opts = opts or {}
  local cmd, map = vim.api.nvim_create_user_command, vim.keymap.set

  cmd("MarkdownTableFormat", function(c)
    if c.range > 0 then format_tables(c.line1, c.line2) else format_tables() end
  end, { range = true, desc = "Выровнять markdown-таблицы" })
  map("n", "<leader>mt", function() format_tables() end, { desc = "Markdown: выровнять таблицы" })
  map("v", "<leader>mt", ":MarkdownTableFormat<CR>", { desc = "Markdown: выровнять таблицы в выделении", silent = true })

  if opts.format_tables_on_save then
    vim.api.nvim_create_autocmd("BufWritePre", {
      group = vim.api.nvim_create_augroup("MarkdownTableFormat", { clear = true }),
      pattern = { "*.md", "*.markdown" },
      callback = function(a) tables().format_buffer(a.buf) end,
    })
  end

  cmd("MarkdownPreview", function() preview().open() end, {})
  cmd("MarkdownPreviewStop", function() preview().close() end, {})
  cmd("MarkdownPreviewFollow", function() preview().toggle_follow() end, {})
  cmd("MarkdownExportHtml", function() preview().export() end, {})
  map("n", "<leader>mp", function() preview().open() end, { desc = "Markdown: превью в браузере" })
  map("n", "<leader>mf", function() preview().toggle_follow() end, { desc = "Markdown: превью следует за курсором" })
  map("n", "<leader>me", function() preview().export() end, { desc = "Markdown: сохранить .html" })
end

return M
