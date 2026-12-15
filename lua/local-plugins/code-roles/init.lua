-- lua/local-plugins/code-roles/init.lua
-- Раскраска кода по ролям: данные / операции / организаторы.
-- Цвета — палитра catppuccin (mocha для тёмного фона, latte для светлого).

local M = {}

-- { mocha gui, mocha cterm, latte gui, latte cterm }
local palette = {
  blue   = { "#89b4fa", 111, "#1e66f5", 27 },
  sky    = { "#89dceb", 116, "#04a5e5", 39 },
  yellow = { "#f9e2af", 222, "#df8e1d", 172 },
  red    = { "#f38ba8", 211, "#d20f39", 161 },
  peach  = { "#fab387", 216, "#fe640b", 202 },
  mauve  = { "#cba6f7", 183, "#8839ef", 93 },
  green  = { "#a6e3a1", 114, "#40a02b", 34 },
}

-- Порядок ролей = порядок в легенде
local roles = {
  { id = "variable", label = "переменные", roles = "blue",   three = "blue" },
  { id = "literal",  label = "значения",   roles = "sky",    three = "blue" },
  { id = "type",     label = "типы",       roles = "yellow", three = "blue" },
  { id = "call",     label = "функции",    roles = "red",    three = "red" },
  { id = "operator", label = "операторы",  roles = "peach",  three = "red" },
  { id = "control",  label = "управление", roles = "mauve",  three = "red" },
  { id = "declare",  label = "объявления", roles = "green",  three = "green" },
  { id = "punct",    label = "скобки",     roles = "green",  three = "green" },
}

-- Treesitter capture -> роль. Ищется самый длинный префикс:
-- "keyword.conditional.ternary" -> "keyword.conditional" -> "keyword".
-- false = не трогать (остаётся цвет темы).
local captures = {
  ["variable"] = "variable",
  ["module"] = "variable",
  ["label"] = "variable",
  ["tag.attribute"] = "variable",

  ["string"] = "literal",
  ["character"] = "literal",
  ["number"] = "literal",
  ["boolean"] = "literal",
  ["constant"] = "variable",
  ["constant.builtin"] = "literal", -- None, null, undefined

  ["type"] = "type",

  ["function"] = "call",
  ["constructor"] = "call",
  ["attribute"] = "call", -- декораторы
  ["tag"] = "call",       -- JSX-компоненты

  ["operator"] = "operator",
  ["keyword.operator"] = "operator", -- and, or, not, in, typeof

  ["keyword"] = "declare", -- const, let, def, class, import
  ["keyword.conditional"] = "control",
  ["keyword.repeat"] = "control",
  ["keyword.return"] = "control",
  ["keyword.exception"] = "control",
  ["keyword.coroutine"] = "control",
  ["keyword.directive"] = false,

  ["punctuation"] = "punct",
  ["tag.delimiter"] = "punct",
}

-- Semantic tokens от LSP (ts_ls) рисуются поверх treesitter
local lsp_types = {
  variable = "variable", parameter = "variable", property = "variable",
  enumMember = "variable", namespace = "variable",
  class = "type", enum = "type", interface = "type", type = "type", typeParameter = "type",
  ["function"] = "call", method = "call", member = "call",
}

local langs = { "python", "javascript", "typescript", "tsx" }
local filetypes = { "python", "javascript", "javascriptreact", "typescript", "typescriptreact" }

local modes = { "off", "roles", "three" }
local titles = { off = "catppuccin", roles = "роли", three = "три цвета" }

M.mode = "off"

local function role_of(capture)
  local name = capture
  while name do
    if captures[name] ~= nil then return captures[name] end
    name = name:match("^(.*)%.[^.]*$")
  end
end

local function apply()
  local light = vim.o.background == "light"
  local hl = {} -- роль -> атрибуты; в режиме "off" пусто
  for _, role in ipairs(roles) do
    local c = palette[role[M.mode]]
    hl[role.id] = c and { fg = c[light and 3 or 1], ctermfg = c[light and 4 or 2] } or nil
    if c and role.bold and M.mode == "roles" then hl[role.id].bold = true end
    vim.api.nvim_set_hl(0, "CodeRole_" .. role.id, hl[role.id] or {})
  end

  -- Без цвета роли группа ссылается на общую, то есть берёт цвет темы
  local function set(group, suffix, role)
    vim.api.nvim_set_hl(0, group .. "." .. suffix, hl[role] or { link = group })
  end

  -- Группы с суффиксом языка: остальные типы файлов не затрагиваются
  for _, lang in ipairs(langs) do
    local ok, query = pcall(vim.treesitter.query.get, lang, "highlights")
    for _, capture in ipairs(ok and query and query.captures or {}) do
      local role = role_of(capture)
      if role then
        set("@" .. capture, lang, role)
      end
    end
  end
  for _, ft in ipairs(filetypes) do
    for token, role in pairs(lsp_types) do
      set("@lsp.type." .. token, ft, role)
    end
  end
end

local function show_legend()
  local chunks = { { titles[M.mode] } }
  if M.mode == "three" then
    vim.list_extend(chunks, {
      { ": " }, { "данные", "CodeRole_variable" },
      { " " }, { "операции", "CodeRole_call" },
      { " " }, { "организаторы", "CodeRole_punct" },
    })
  elseif M.mode == "roles" then
    chunks[#chunks + 1] = { ":" }
    for _, role in ipairs(roles) do
      vim.list_extend(chunks, { { " " }, { role.label, "CodeRole_" .. role.id } })
    end
  end
  vim.api.nvim_echo(chunks, false, {})
end

function M.set(mode)
  if not vim.list_contains(modes, mode) then
    vim.notify("CodeRoles: " .. table.concat(modes, " | "), vim.log.levels.ERROR)
    return
  end
  M.mode = mode
  apply()
end

function M.cycle()
  for i, mode in ipairs(modes) do
    if mode == M.mode then
      M.set(modes[i % #modes + 1])
      break
    end
  end
  show_legend()
end

function M.setup(opts)
  opts = opts or {}

  -- Смена темы или фона сбрасывает группы
  vim.api.nvim_create_autocmd("ColorScheme", {
    group = vim.api.nvim_create_augroup("CodeRoles", { clear = true }),
    callback = apply,
  })

  vim.api.nvim_create_user_command("CodeRoles", function(args)
    if args.args == "" then return M.cycle() end
    M.set(args.args)
    show_legend()
  end, { nargs = "?", complete = function() return modes end })

  if opts.keymap then
    vim.keymap.set("n", opts.keymap, M.cycle, { desc = "Code roles: catppuccin / роли / три цвета" })
  end

  M.set(opts.mode or "roles")
end

return M
