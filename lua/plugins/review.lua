require("local-plugins.review").setup({
  prefix = "<leader>g",
  agent = { "claude" },          -- на работе можно { "gigacode" }
  command = "/code-review %s",   -- %s — диапазон коммитов; свой скил: "/custom-code-review %s"
})
