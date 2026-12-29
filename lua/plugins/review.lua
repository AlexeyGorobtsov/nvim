require("local-plugins.review").setup({
  prefix = "<leader>g",
  -- <leader>gr открывает первого установленного, <leader>ga — выбрать другого.
  -- command: %s — диапазон коммитов
  agents = {
    { name = "claude", cmd = { "claude" }, command = "/code-review %s" },
    {
      name = "codex",
      bin = "codex",
      cmd = { "zsh", "-ic", "codex" }, -- через zsh: codex в ~/.zshrc — функция с прокси и проверкой VPN
      command = "/review Проверь изменения в диапазоне коммитов %s (git diff %s). Отвечай по-русски.",
    },
    {
      name = "gigacode",
      cmd = { "gigacode" },
      command = "Прочитай " .. vim.fn.stdpath("config") .. "/skills/custom-code-review.md и проведи по нему ревью диапазона %s",
    },
  },
})
