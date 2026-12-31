-- Включаем встроенное автодополнение
vim.opt.completeopt = { "menu", "menuone", "noselect" }
-- ✅ НАСТРОЙКА ПУТЕЙ ДЛЯ АВТОДОПОЛНЕНИЯ
-- vim.opt.path = {
--   ".",                   -- текущая папка
--   "client/**",            -- рекурсивно в client
--   "src/**",
--   "**",                   -- рекурсивно везде
-- }

vim.opt.wildignore = {
  "*/node_modules/*",
  "*/.git/*",
  "*/dist/*",
  "*/build/*",
  "*.pyc",
  "*.o",
  "*.obj",
}

vim.opt.suffixesadd = { ".js", ".jsx", ".ts", ".tsx", ".json", ".py" }
-- ==========================================
-- АВТОДОПОЛНЕНИЕ ДЛЯ macOS
-- ==========================================

-- Omnifunc для LSP
vim.opt.omnifunc = "v:lua.vim.lsp.omnifunc"

-- Автодополнение по Tab (как раньше)
vim.keymap.set("i", "<Tab>", function()
  if vim.fn.pumvisible() == 1 then
    return "<C-n>"
  else
    return "<Tab>"
  end
end, { expr = true })

vim.keymap.set("i", "<S-Tab>", function()
  if vim.fn.pumvisible() == 1 then
    return "<C-p>"
  else
    return "<S-Tab>"
  end
end, { expr = true })

-- Подтверждение через Enter (как раньше)
vim.keymap.set("i", "<CR>", function()
  if vim.fn.pumvisible() == 1 then
    return "<C-y>"
  else
    return "<CR>"
  end
end, { expr = true })

-- ✅ НОВЫЕ МАППИНГИ ДЛЯ LSP (без Ctrl+Space)

-- Ctrl+l - LSP автодополнение (ОСНОВНОЙ)
vim.keymap.set("i", "<C-l>", "<C-x><C-o>", { desc = "LSP completion" })

-- Ctrl+k - Параметры функции (как в вашей конфигурации)
-- Это НЕ будет конфликтовать

-- Alt/Option+Space - альтернатива
vim.keymap.set("i", "<M-Space>", "<C-x><C-o>", { desc = "LSP completion" })

-- Ctrl+f - автодополнение путей файлов
vim.keymap.set("i", "<C-f>", "<C-x><C-f>", { desc = "File path completion" })

-- Ctrl+n - умное автодополнение
vim.keymap.set("i", "<C-n>", function()
  if vim.fn.pumvisible() == 1 then
    return "<C-n>"
  else
    local line = vim.api.nvim_get_current_line()
    local before_cursor = line:sub(1, vim.api.nvim_win_get_cursor(0)[2])

    if before_cursor:match("from%s+['\"]") or before_cursor:match("import.*['\"]") then
      return "<C-x><C-o>" -- LSP для импортов
    else
      return "<C-n>"      -- обычное
    end
  end
end, { expr = true, desc = "Smart completion" })

local capabilities = vim.lsp.protocol.make_client_capabilities()
capabilities.textDocument.completion.completionItem.snippetSupport = true

vim.lsp.config("*", {
  capabilities = capabilities,
})

-- TypeScript/JavaScript: нативный сервер из TypeScript 7 (npm i -g typescript)
vim.lsp.config.tsgo = {
  cmd = { "tsc", "--lsp", "--stdio" },
  filetypes = { "javascript", "javascriptreact", "typescript", "typescriptreact" },
  root_markers = { "package.json", "tsconfig.json", "jsconfig.json", ".git" },
  settings = {
    typescript = {
      inlayHints = {
        parameterNames = { enabled = "all" },
      },
      suggest = {
        autoImports = true,
        includeCompletionsForImportStatements = true,
      },
      preferences = {
        importModuleSpecifier = "relative",
        importModuleSpecifierEnding = "minimal", -- без .js
      },
    },
    javascript = {
      inlayHints = {
        parameterNames = { enabled = "all" },
        parameterTypes = { enabled = true },
      },
      suggest = {
        autoImports = true,
        includeCompletionsForImportStatements = true,
      },
      preferences = {
        importModuleSpecifier = "relative", -- ← ВАЖНО!
        importModuleSpecifierEnding = "minimal",
        quoteStyle = "single",              -- использовать одинарные кавычки
      },
    },
  },
}
-- Линтер выбирается по проекту: есть biome.json выше по дереву — Biome, иначе ESLint
local function biome_root(bufnr)
  local configs = vim.fs.find({ "biome.json", "biome.jsonc", ".biome.json", ".biome.jsonc" }, {
    path = vim.fs.dirname(vim.api.nvim_buf_get_name(bufnr)),
    upward = true,
    type = "file",
    stop = vim.uv.os_homedir(),
    limit = math.huge,
  })
  -- в монорепо конфиги бывают вложенными, корень — самый верхний
  return configs[#configs] and vim.fs.dirname(configs[#configs])
end

-- Версия из проекта важнее глобальной (npm i -g @biomejs/biome)
local function biome_bin(root)
  for _, bin in ipairs({ root .. "/node_modules/.bin/biome", "biome" }) do
    if vim.fn.executable(bin) == 1 then return bin end
  end
end

-- Biome: линтер + форматтер
vim.lsp.config.biome = {
  cmd = function(dispatchers, config)
    return vim.lsp.rpc.start({ biome_bin(config.root_dir), "lsp-proxy" }, dispatchers, { cwd = config.root_dir })
  end,
  filetypes = {
    "javascript",
    "javascriptreact",
    "typescript",
    "typescriptreact",
    "json",
    "jsonc",
    "css",
  },
  root_dir = function(bufnr, on_dir)
    local root = biome_root(bufnr)
    if root and biome_bin(root) then on_dir(root) end
  end,
}

-- ESLint LSP
vim.lsp.config.eslint = {
  cmd = { "vscode-eslint-language-server", "--stdio" },
  filetypes = {
    "javascript",
    "javascriptreact",
    "typescript",
    "typescriptreact",
    "vue",
    "svelte"
  },
  root_dir = function(bufnr, on_dir)
    if biome_root(bufnr) then return end
    local root = vim.fs.root(bufnr, {
      {
        "eslint.config.js",
        "eslint.config.mjs",
        "eslint.config.cjs",
        "eslint.config.ts",
        ".eslintrc.js",
        ".eslintrc.json",
      },
      "package.json",
      ".git",
    })
    if root then on_dir(root) end
  end,
  -- Сервер падает, если не передать полный набор настроек (раньше их подставлял nvim-lspconfig)
  settings = {
    validate = "on",
    useESLintClass = false,
    experimental = { useFlatConfig = false },
    codeActionOnSave = { enable = false, mode = "all" },
    format = true,
    quiet = false,
    onIgnoredFiles = "off",
    rulesCustomizations = {},
    run = "onType",
    problems = { shortenToSingleLine = false },
    nodePath = "",
    workingDirectory = { mode = "auto" },
    codeAction = {
      disableRuleComment = { enable = true, location = "separateLine" },
      showDocumentation = { enable = true },
    },
  },
  before_init = function(_, config)
    local root = config.root_dir
    if root then
      config.settings.workspaceFolder = { uri = vim.uri_from_fname(root), name = vim.fn.fnamemodify(root, ":t") }
      -- flat config (eslint.config.*) включаем автоматически
      for _, f in ipairs({ "eslint.config.js", "eslint.config.mjs", "eslint.config.cjs", "eslint.config.ts" }) do
        if vim.uv.fs_stat(root .. "/" .. f) then
          config.settings.experimental.useFlatConfig = true
          break
        end
      end
    end
  end,
  handlers = {
    ["eslint/openDoc"] = function(_, result)
      if result then vim.ui.open(result.url) end
      return {}
    end,
    ["eslint/confirmESLintExecution"] = function() return 4 end, -- approved
    ["eslint/probeFailed"] = function()
      vim.notify("[eslint] probe failed", vim.log.levels.WARN)
      return {}
    end,
    ["eslint/noLibrary"] = function()
      vim.notify("[eslint] Unable to find ESLint library", vim.log.levels.WARN)
      return {}
    end,
  },
}

-- HTML
vim.lsp.config.html = {
  cmd = { "vscode-html-language-server", "--stdio" },
  filetypes = { "html" },
  root_markers = { "package.json", ".git" },
  init_options = {
    provideFormatter = true,
    embeddedLanguages = { css = true, javascript = true },
    configurationSection = { "html", "css", "javascript" },
  },
}

-- CSS
vim.lsp.config.cssls = {
  cmd = { "vscode-css-language-server", "--stdio" },
  filetypes = { "css", "scss", "less" },
  root_markers = { "package.json", ".git" },
  init_options = { provideFormatter = true },
  -- без этих настроек сервер падает с "Cannot read properties of null (reading 'validProperties')"
  settings = {
    css = { validate = true },
    scss = { validate = true },
    less = { validate = true },
  },
}

-- JSON
vim.lsp.config.jsonls = {
  cmd = { "vscode-json-language-server", "--stdio" },
  filetypes = { "json", "jsonc" },
  root_markers = { "package.json", ".git" },
  init_options = { provideFormatter = true },
}

-- Lua
vim.lsp.config.lua_ls = {
  cmd = { "lua-language-server" },
  filetypes = { "lua" },
  root_markers = { ".luarc.json", ".luacheckrc", ".stylua.toml", ".git" },
  settings = {
    Lua = {
      runtime = { version = "LuaJIT" },
      diagnostics = { globals = { "vim" } },
      workspace = {
        library = { vim.env.VIMRUNTIME },
        checkThirdParty = false,
      },
      telemetry = { enable = false },
    },
  },
}
-- Python: типы, автодополнение, навигация
vim.lsp.config.pyright = {
  cmd = { "pyright-langserver", "--stdio" },
  filetypes = { "python" },
  root_markers = {
    "pyrightconfig.json",
    "pyproject.toml",
    "setup.py",
    "setup.cfg",
    "requirements.txt",
    "Pipfile",
    ".git",
  },
  settings = {
    python = {
      analysis = {
        autoSearchPaths = true,
        useLibraryCodeForTypes = true,
        diagnosticMode = "openFilesOnly",
        typeCheckingMode = "basic", -- "off" | "basic" | "strict"
      },
    },
  },
}

-- Python: линтер + форматтер
vim.lsp.config.ruff = {
  cmd = { "ruff", "server" },
  filetypes = { "python" },
  root_markers = { "pyproject.toml", "ruff.toml", ".ruff.toml", ".git" },
}

-- Включить только те серверы, бинарник которых реально установлен
-- (иначе nvim спамит ошибкой "cmd not executable" при открытии файла)
for _, name in ipairs({
  "tsgo",
  "eslint",
  "html",
  "cssls",
  "jsonls",
  "lua_ls",
  "pyright",
  "ruff",
}) do
  local cmd = vim.lsp.config[name].cmd
  if type(cmd) == "table" and vim.fn.executable(cmd[1]) == 1 then
    vim.lsp.enable(name)
  end
end

-- Biome сам проверяет бинарник в root_dir (он может лежать в проекте)
vim.lsp.enable("biome")

-- Горячие клавиши при подключении LSP
vim.api.nvim_create_autocmd("LspAttach", {
  group = vim.api.nvim_create_augroup("UserLspConfig", { clear = true }),
  callback = function(args)
    local bufnr = args.buf
    local client = vim.lsp.get_client_by_id(args.data.client_id)
    if client and client.name == "ruff" then
      client.server_capabilities.hoverProvider = false
    end

    local function map(mode, lhs, rhs, desc)
      vim.keymap.set(mode, lhs, rhs, { buffer = bufnr, desc = desc })
    end

    if client and client.name == "tsgo" then
      local function ts_action(kind)
        return function()
          vim.lsp.buf.code_action({
            apply = true,
            context = { only = { kind }, diagnostics = {} },
            -- только от tsgo, иначе на source.fixAll может ответить и eslint
            filter = function(_, client_id) return client_id == client.id end,
          })
        end
      end

      -- Отдельного "добавить импорты" в TS 7 нет: это делает source.fixAll (вместе с другими автофиксами)
      map("n", "<leader>oi", ts_action("source.fixAll"), "TS: Add Missing Imports (Fix All)")
      map("n", "<leader>ou", ts_action("source.removeUnusedImports"), "TS: Remove Unused Imports")
      map("n", "<leader>oa", ts_action("source.organizeImports"), "TS: Organize Imports")
    end

    -- В проектах с Biome <leader>ef вместо :EslintFix применяет безопасные исправления Biome
    if client and client.name == "biome" then
      map("n", "<leader>ef", function()
        vim.lsp.buf.code_action({
          apply = true,
          context = { only = { "source.fixAll.biome" }, diagnostics = {} },
          filter = function(_, client_id) return client_id == client.id end,
        })
      end, "Biome: Fix All")
    end

    map("n", "<leader>op", function()
      vim.lsp.buf.code_action({
        apply = true,
        context = { only = { "source.organizeImports.ruff" }, diagnostics = {} },
      })
    end, "Python: Organize Imports (ruff)")

    -- Python: всё одной кнопкой (fix + imports + format), шаги строго по очереди
    if client and client.name == "ruff" then
      local function ruff_action(kind)
        local params = {
          textDocument = vim.lsp.util.make_text_document_params(bufnr),
          range = {
            start = { line = 0, character = 0 },
            ["end"] = { line = vim.api.nvim_buf_line_count(bufnr), character = 0 },
          },
          context = { only = { kind }, diagnostics = {} },
        }
        local res = client:request_sync("textDocument/codeAction", params, 2000, bufnr)
        for _, action in ipairs(res and res.result or {}) do
          -- ruff может отдать экшен без edit — тогда его нужно "resolve"
          if not action.edit then
            local resolved = client:request_sync("codeAction/resolve", action, 2000, bufnr)
            action = resolved and resolved.result or action
          end
          if action.edit then
            vim.lsp.util.apply_workspace_edit(action.edit, client.offset_encoding)
          end
        end
      end

      map("n", "<leader>F", function()
        ruff_action("source.fixAll.ruff")
        ruff_action("source.organizeImports.ruff")
        vim.lsp.buf.format({ bufnr = bufnr, name = "ruff", async = false })
      end, "Python: Fix + Imports + Format")
    end


    -- Навигация
    map("n", "gd", vim.lsp.buf.definition, "Go to Definition")
    map("n", "gD", vim.lsp.buf.declaration, "Go to Declaration")
    map("n", "gr", vim.lsp.buf.references, "References")
    map("n", "gi", vim.lsp.buf.implementation, "Implementation")
    map("n", "K", vim.lsp.buf.hover, "Hover")
    -- В normal-режиме <C-k> занят навигацией по окнам, поэтому подсказка — в insert
    map("i", "<C-k>", vim.lsp.buf.signature_help, "Signature Help")
    map("n", "gK", vim.lsp.buf.signature_help, "Signature Help")

    -- Действия
    map("n", "<leader>rn", vim.lsp.buf.rename, "Rename")
    map({ "n", "v" }, "<leader>ca", vim.lsp.buf.code_action, "Code Action")
    -- <leader>f — префикс поиска (<leader>ff, <leader>fg...), поэтому формат на <leader>i (и <leader>cf)
    for _, lhs in ipairs({ "<leader>i", "<leader>cf" }) do
      map("n", lhs, function()
        -- если в проекте есть Biome, форматирует только он (без tsgo/jsonls/cssls)
        local biome = vim.lsp.get_clients({ bufnr = bufnr, name = "biome", method = "textDocument/formatting" })[1]
        vim.lsp.buf.format({ async = true, name = biome and "biome" or nil })
      end, "Format")
    end

    -- Справка по LSP
    map("n", "<leader>?", function()
      vim.notify([[
═══════════════════════════════════════
         LSP Горячие клавиши
═══════════════════════════════════════
⚡ АВТОДОПОЛНЕНИЕ (в режиме вставки):

  Ctrl+l      - LSP автодополнение ⭐⭐⭐
  Ctrl+f      - файлы и папки
  Ctrl+n      - умное (LSP или обычное)
  Option+Space - LSP (альтернатива)

  Tab         - следующий вариант
  Shift+Tab   - предыдущий
  Enter       - выбрать
📍 НАВИГАЦИЯ:
  gd       - перейти к определению
  gD       - перейти к декларации
  gr       - показать все использования
  gi       - перейти к реализации
  K        - показать документацию
  gK       - подсказка параметров (Ctrl+k в insert)

⚡ ДЕЙСТВИЯ:
  <leader>rn  - переименовать
  <leader>ca  - быстрые исправления
  <leader>i   - форматировать код (или <leader>cf)
  <leader>F   - Python: fix + импорты + формат (ruff)
  <leader>oi  - добавить импорт (Python: имя под курсором)

🔍 ДИАГНОСТИКА:
  [d       - предыдущая ошибка
  ]d       - следующая ошибка
  <leader>e - показать ошибку
  <leader>q - список всех ошибок

💡 ДОПОЛНИТЕЛЬНО:
  <leader>th - показать/скрыть типы (inlay hints)
  <leader>?  - эта справка

═══════════════════════════════════════
]], vim.log.levels.INFO)
    end, "LSP Help")

    -- Inlay hints
    if client and client:supports_method("textDocument/inlayHint") then
      map("n", "<leader>th", function()
        vim.lsp.inlay_hint.enable(not vim.lsp.inlay_hint.is_enabled({ bufnr = bufnr }))
      end, "Toggle Inlay Hints")
    end
  end,
})
-- Настройка диагностики с иконками
vim.diagnostic.config({
  virtual_text = true,
  signs = {
    text = {
      [vim.diagnostic.severity.ERROR] = " ",
      [vim.diagnostic.severity.WARN] = " ",
      [vim.diagnostic.severity.HINT] = "󰠠 ",
      [vim.diagnostic.severity.INFO] = " ",
    },
  },
  update_in_insert = false,
  underline = true,
  severity_sort = true,
  float = {
    border = "rounded",
    source = true,
  },
})

-- В diff-режиме (git difftool запускает `nvim -d`) диагностику не показываем:
-- временные файлы лежат вне проекта, и LSP выдаёт ложные ошибки.
-- Вернуть вручную: :lua vim.diagnostic.enable()
if vim.list_contains(vim.v.argv, "-d") then
  vim.diagnostic.enable(false)
end

-- Навигация по диагностике
vim.keymap.set("n", "[d", function() vim.diagnostic.jump({ count = -1, float = true }) end, { desc = "Previous Diagnostic" })
vim.keymap.set("n", "]d", function() vim.diagnostic.jump({ count = 1, float = true }) end, { desc = "Next Diagnostic" })
vim.keymap.set("n", "<leader>e", vim.diagnostic.open_float, { desc = "Show Diagnostic" })
vim.keymap.set("n", "<leader>q", vim.diagnostic.setloclist, { desc = "Diagnostic List" })
