require("local-plugins.explain").setup({
  keymap = "<leader>x",
  -- отвечает первый установленный; если стоят оба, порядок решает
  agents = {
    {
      name = "sonnet 5.6",
      -- --safe-mode и --tools "": без CLAUDE.md, хуков, MCP и инструментов — быстрее, и к файлам доступа нет
      cmd = {
        "claude", "-p", "--model", "claude-sonnet-5-6", "--effort", "low",
        "--safe-mode", "--strict-mcp-config", "--tools", "", "--no-session-persistence",
        "--output-format", "stream-json", "--verbose", "--include-partial-messages",
      },
      system_flag = "--system-prompt",
      stream_json = true,
    },
    -- модель не указана: берётся та, что настроена у пользователя
    { name = "gigacode", cmd = { "gigacode", "--approval-mode", "default" } },
  },
})
