require("local-plugins.notes").setup({
  dir = vim.fn.stdpath("config") .. "/notes", -- конспекты лежат в репозитории конфига
  -- тема (имя файла) → язык блока кода
  topics = { git = "bash", python = "python", js = "javascript" },
  prefix = "<leader>k",
})
