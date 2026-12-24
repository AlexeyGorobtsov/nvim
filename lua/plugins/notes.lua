require("local-plugins.notes").setup({
  dir = "~/notes",
  -- тема (имя файла) → язык блока кода
  topics = { git = "bash", python = "python", js = "javascript" },
  prefix = "<leader>k",
})
