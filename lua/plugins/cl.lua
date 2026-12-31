require("local-plugins.cl").setup({
  provider = "proxy",
  proxy_key = vim.env.CLAUDE_PROXY_KEY,
  model = "claude-opus-5-6", -- при старте; на лету — <leader>bm…
})
