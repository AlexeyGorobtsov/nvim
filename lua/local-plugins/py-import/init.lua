-- Добавляет импорт для имени под курсором (Python).
-- Pyright предлагает импорты только из уже загруженных файлов, а ruff не умеет их
-- добавлять, поэтому имя ищем сами: rg находит файлы, treesitter разбирает их.
-- Порядок: файлы проекта (определения и готовые импорты), затем стандартная библиотека.
local M = {}

local ROOT_MARKERS = { "pyrightconfig.json", "pyproject.toml", "setup.py", "setup.cfg", "requirements.txt", ".git" }

local function notify(msg, level)
  vim.notify("Импорт: " .. msg, level or vim.log.levels.INFO)
end

-- /root/src/core/errors.py → core.errors
local function module_name(path, root)
  local rel = vim.fs.relpath(root .. "/src", path) or vim.fs.relpath(root, path)
  if not rel then return nil end
  local mod = rel:gsub("%.pyi?$", ""):gsub("/__init__$", ""):gsub("/", ".")
  return mod:match("^[%w_%.]+$") and mod ~= "__init__" and mod or nil
end

-- Обходит верхний уровень файла (и блоки if/try на нём):
--   on_import(строка импорта, имя, которое она вводит), on_define(имя)
local function scan(source, on_import, on_define)
  local ok, parser
  if type(source) == "string" then
    ok, parser = pcall(vim.treesitter.get_string_parser, source, "python")
  else
    ok, parser = pcall(vim.treesitter.get_parser, source, "python")
  end
  if not ok or not parser then return end

  local function text(node) return vim.treesitter.get_node_text(node, source) end

  local nested = {
    if_statement = true, elif_clause = true, else_clause = true,
    try_statement = true, except_clause = true, block = true,
  }

  local function visit(node)
    local kind = node:type()
    if nested[kind] then
      for child in node:iter_children() do visit(child) end
    elseif kind == "import_from_statement" or kind == "import_statement" then
      local from = node:field("module_name")[1]
      for _, item in ipairs(node:field("name")) do
        local alias = item:field("alias")[1]
        local prefix = from and ("from " .. text(from) .. " ") or ""
        on_import(prefix .. "import " .. text(item), text(alias or item))
      end
    else
      if kind == "decorated_definition" then node = node:field("definition")[1] end
      if kind == "expression_statement" then node = node:named_child(0) end
      local name = node and (node:field("name")[1] or node:field("left")[1])
      if name and name:type() == "identifier" then on_define(text(name)) end
    end
  end

  for node in parser:parse()[1]:root():iter_children() do visit(node) end
end

-- Перебирает файлы, где слово встречается: путь, содержимое
local function files_with(word, dir, glob)
  local res = vim.system({
    "rg", "--files-with-matches", "--word-regexp", "--fixed-strings",
    "--glob", glob, "--glob", "!.venv/**", "--glob", "!venv/**",
    "--", word, dir,
  }, { text = true }):wait()
  local next_path = vim.gsplit(res.stdout or "", "\n", { trimempty = true })
  return function()
    for path in next_path do
      local file = io.open(path, "r")
      if file then
        local source = file:read("*a")
        file:close()
        return path, source
      end
    end
  end
end

-- Варианты импорта из проекта: сначала определения, потом уже встречающиеся импорты
local function find_in_project(word, root, current)
  local score = {}
  local function add(line, points) score[line] = (score[line] or 0) + points end

  for path, source in files_with(word, root, "*.py") do
    if path ~= current then
      scan(source, function(line, name)
        -- относительный импорт верен только для своего файла
        if name == word and not line:match("^from %.") then add(line, 1) end
      end, function(name)
        local mod = name == word and module_name(path, root)
        if mod then add(("from %s import %s"):format(mod, word), 1000) end
      end)
    end
  end

  local lines = vim.tbl_keys(score)
  table.sort(lines, function(a, b)
    if score[a] ~= score[b] then return score[a] > score[b] end
    return a < b
  end)
  return lines
end

-- Стандартная библиотека: ищем определение в заглушках typeshed, которые идут с pyright
local function find_in_stdlib(word)
  local server = vim.uv.fs_realpath(vim.fn.exepath("pyright-langserver"))
  local stdlib = server and vim.fs.dirname(server) .. "/dist/typeshed-fallback/stdlib"
  if not stdlib or not vim.uv.fs_stat(stdlib) then return {} end

  -- само имя — модуль: json, asyncio
  if vim.uv.fs_stat(("%s/%s.pyi"):format(stdlib, word)) or vim.uv.fs_stat(("%s/%s/__init__.pyi"):format(stdlib, word)) then
    return { "import " .. word }
  end

  local lines = {}
  for path, source in files_with(word, stdlib, "*.pyi") do
    local mod = module_name(path, stdlib)
    local found = false
    scan(source, function() end, function(name) found = found or name == word end)
    -- _typeshed, _collections_abc и подобные — внутренние модули
    if found and mod and not mod:match("^_") and not mod:match("%._") then
      if mod == "builtins" then return {}, true end
      table.insert(lines, ("from %s import %s"):format(mod, word))
    end
  end
  -- typing.Protocol раньше, чем asyncio.protocols.Protocol
  table.sort(lines, function(a, b)
    local _, dots_a = a:gsub("%.", "")
    local _, dots_b = b:gsub("%.", "")
    if dots_a ~= dots_b then return dots_a < dots_b end
    return a < b
  end)
  return lines
end

-- Строка (0-based) сразу после верхнего блока импортов, а без него — после docstring
local function insert_row(bufnr)
  local first = vim.api.nvim_buf_get_lines(bufnr, 0, 1, false)[1] or ""
  local row = first:match("^#!") and 1 or 0
  for node in vim.treesitter.get_parser(bufnr, "python"):parse()[1]:root():iter_children() do
    local kind = node:type()
    local child = node:named_child(0)
    local docstring = kind == "expression_statement" and child and child:type() == "string"
    if kind:match("^import_") or kind == "future_import_statement" or docstring then
      row = node:end_() + 1
    elseif kind ~= "comment" then
      break
    end
  end
  return row
end

-- Расставить и склеить импорты через ruff (если он подключён)
local function organize(bufnr)
  local client = vim.lsp.get_clients({ bufnr = bufnr, name = "ruff" })[1]
  if not client then return end
  local res = client:request_sync("textDocument/codeAction", {
    textDocument = vim.lsp.util.make_text_document_params(bufnr),
    range = { start = { line = 0, character = 0 }, ["end"] = { line = 0, character = 0 } },
    context = { only = { "source.organizeImports.ruff" }, diagnostics = {} },
  }, 2000, bufnr)
  for _, action in ipairs(res and res.result or {}) do
    if not action.edit then
      local resolved = client:request_sync("codeAction/resolve", action, 2000, bufnr)
      action = resolved and resolved.result or action
    end
    if action.edit then vim.lsp.util.apply_workspace_edit(action.edit, client.offset_encoding) end
  end
end

function M.add()
  local bufnr = vim.api.nvim_get_current_buf()
  local word = vim.fn.expand("<cword>")
  if not word:match("^[%a_][%w_]*$") then return notify("под курсором не имя") end

  local known
  scan(bufnr, function(line, name) if name == word then known = line end end,
    function(name) if name == word then known = "определено в этом файле" end end)
  if known then return notify("уже есть — " .. known) end

  local current = vim.fs.normalize(vim.api.nvim_buf_get_name(bufnr))
  local root = vim.fs.root(bufnr, ROOT_MARKERS) or vim.fs.dirname(current)
  local lines = find_in_project(word, root, current)
  if #lines == 0 then
    local builtin
    lines, builtin = find_in_stdlib(word)
    if builtin then return notify(word .. " встроено в Python, импорт не нужен") end
  end
  if #lines == 0 then return notify("не нашёл, откуда импортировать " .. word, vim.log.levels.WARN) end

  local function apply(line)
    if not line then return end
    local row = insert_row(bufnr)
    vim.api.nvim_buf_set_lines(bufnr, row, row, false, { line })
    organize(bufnr)
    notify(line)
  end

  if #lines == 1 then return apply(lines[1]) end
  vim.ui.select(lines, { prompt = "Откуда импортировать " .. word .. "?" }, apply)
end

function M.setup(opts)
  vim.api.nvim_create_autocmd("FileType", {
    group = vim.api.nvim_create_augroup("PyImport", { clear = true }),
    pattern = "python",
    callback = function(args)
      vim.keymap.set("n", opts.keymap, M.add, { buffer = args.buf, desc = "Python: Add Import" })
    end,
  })
end

return M
