-- Вопрос в Google AI Mode из nvim. Ответ открывается в окне SideSearch (side-search/ в этом репозитории).
--   M.ask() — normal: строка вопроса, в ней уже слово под курсором;
--             visual: вопрос про выделенное (пустой = отправить только выделенное)

local M = {}

local config = {
  keymap = "<leader>/",
  app = vim.fn.expand("~/.local/share/side-search/SideSearch.app"),
  -- udm=50 — AI Mode; обычный поиск: https://www.google.com/search?q=
  url = "https://www.google.com/search?udm=50&q=",
  max_chars = 2000, -- слишком длинный адрес Google не принимает
}

local function open(text)
  text = vim.trim(text)
  if text == "" then return end
  if vim.fn.strchars(text) > config.max_chars then
    text = vim.fn.strcharpart(text, 0, config.max_chars)
    vim.notify(("Поиск: текст длинный, отправлены первые %d символов"):format(config.max_chars), vim.log.levels.WARN)
  end
  -- rfc2396 кодирует и & с +, иначе запрос вроде «c++ a&b» обрезался бы
  local url = config.url .. vim.uri_encode(text, "rfc2396")
  vim.system({ "open", "-n", "-a", config.app, "--args", url }, { text = true }, vim.schedule_wrap(function(out)
    if out.code ~= 0 then vim.notify("Поиск: " .. vim.trim(out.stderr), vim.log.levels.ERROR) end
  end))
end

function M.ask()
  if vim.fn.isdirectory(config.app) == 0 then
    local script = vim.fs.joinpath(vim.fn.stdpath("config"), "side-search", "install.sh")
    return vim.notify("Поиск: окно не установлено, запустите " .. script, vim.log.levels.ERROR)
  end

  local mode = vim.fn.mode()
  if mode:match("^[vV\22]") then
    local lines = vim.fn.getregion(vim.fn.getpos("v"), vim.fn.getpos("."), { type = mode })
    vim.api.nvim_feedkeys(vim.keycode("<Esc>"), "nx", false)
    local selected = table.concat(lines, "\n")
    vim.ui.input({ prompt = "AI Mode, вопрос про выделенное: " }, function(question)
      if question then open(question .. "\n\n" .. selected) end
    end)
  else
    vim.ui.input({ prompt = "AI Mode: ", default = vim.fn.expand("<cword>") }, function(question)
      if question then open(question) end
    end)
  end
end

function M.setup(opts)
  config = vim.tbl_extend("force", config, opts or {})
  vim.keymap.set({ "n", "x" }, config.keymap, M.ask, { desc = "Спросить в Google AI Mode" })
end

return M
