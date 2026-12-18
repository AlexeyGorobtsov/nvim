-- Превью markdown в браузере: маленький локальный HTTP-сервер на vim.uv.
-- Страница опрашивает сервер и обновляется при каждом изменении буфера (даже без :w).
local html = require("local-plugins.markdown-render.html")

local M = {}

local server, port
local previews = {} -- buf -> { tick, body, follow }

local MIME = {
  png = "image/png", jpg = "image/jpeg", jpeg = "image/jpeg", gif = "image/gif",
  svg = "image/svg+xml", webp = "image/webp", css = "text/css", js = "text/javascript",
  pdf = "application/pdf", html = "text/html; charset=utf-8",
}

local function title_of(buf)
  local name = vim.api.nvim_buf_get_name(buf)
  return name ~= "" and vim.fn.fnamemodify(name, ":t") or ("[buffer " .. buf .. "]")
end

local function body_of(buf)
  local p = previews[buf]
  local tick = vim.b[buf].changedtick
  if p.tick ~= tick then
    p.tick = tick
    p.body = html.render(vim.api.nvim_buf_get_lines(buf, 0, -1, false))
  end
  return p.body
end

local function respond(client, status, ctype, body)
  local head = ("HTTP/1.1 %s\r\nContent-Type: %s\r\nContent-Length: %d\r\n"
    .. "Cache-Control: no-store\r\nConnection: close\r\n\r\n"):format(status, ctype, #body)
  client:write(head .. body, function()
    if not client:is_closing() then client:close() end
  end)
end

local function url_decode(s)
  return (s:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end))
end

-- Вызывается в главном цикле (через vim.schedule), поэтому можно трогать API
local function handle(client, path)
  path = url_decode(path:gsub("[?#].*$", ""))
  local buf, rest = path:match("^/(%d+)/(.*)$")
  buf = tonumber(buf)
  if not buf or not previews[buf] or not vim.api.nvim_buf_is_valid(buf) then
    return respond(client, "404 Not Found", "text/plain", "preview closed")
  end

  if rest == "" then
    return respond(client, "200 OK", MIME.html, html.page(title_of(buf), body_of(buf), true))
  elseif rest == "__content" then
    return respond(client, "200 OK", MIME.html, body_of(buf))
  elseif rest == "__state" then
    local win = vim.fn.bufwinid(buf)
    local line = win ~= -1 and vim.api.nvim_win_get_cursor(win)[1] or 1
    return respond(client, "200 OK", "application/json", vim.json.encode({
      version = vim.b[buf].changedtick, title = title_of(buf),
      line = line, follow = previews[buf].follow,
    }))
  end

  -- картинки и прочие файлы рядом с .md
  local dir = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(buf), ":p:h")
  if rest:find("%.%.") then return respond(client, "403 Forbidden", "text/plain", "forbidden") end
  local file = dir .. "/" .. rest
  local fd = io.open(file, "rb")
  if not fd then return respond(client, "404 Not Found", "text/plain", "not found") end
  local data = fd:read("*a")
  fd:close()
  local ext = (rest:match("%.(%w+)$") or ""):lower()
  respond(client, "200 OK", MIME[ext] or "application/octet-stream", data)
end

local function start_server()
  if server then return end
  server = vim.uv.new_tcp()
  server:bind("127.0.0.1", 0)
  server:listen(64, function(err)
    if err then return end
    local client = vim.uv.new_tcp()
    if not server or not pcall(server.accept, server, client) then return client:close() end
    local req = ""
    client:read_start(function(rerr, chunk)
      if rerr or not chunk then
        if not client:is_closing() then client:close() end
        return
      end
      req = req .. chunk
      if #req > 65536 then return client:close() end
      if req:find("\r\n\r\n", 1, true) then
        client:read_stop()
        local path = req:match("^GET%s+(%S+)") or "/"
        vim.schedule(function()
          local ok = pcall(handle, client, path)
          if not ok and not client:is_closing() then client:close() end
        end)
      end
    end)
  end)
  port = server:getsockname().port
end

function M.open(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  start_server()
  previews[buf] = previews[buf] or { follow = true }
  local url = ("http://127.0.0.1:%d/%d/"):format(port, buf)
  vim.ui.open(url)
  vim.notify("Markdown preview: " .. url)
end

local function stop_server_if_idle()
  if server and next(previews) == nil then
    server:close()
    server, port = nil, nil
  end
end

function M.close(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  previews[buf] = nil
  stop_server_if_idle()
end

function M.toggle_follow(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  local p = previews[buf]
  if not p then return vim.notify("Превью для этого буфера не открыто", vim.log.levels.WARN) end
  p.follow = not p.follow
  vim.notify("Preview: следование за курсором " .. (p.follow and "вкл" or "выкл"))
end

-- Сохранить самостоятельный .html рядом с файлом
function M.export(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  local name = vim.api.nvim_buf_get_name(buf)
  if name == "" then return vim.notify("У буфера нет имени", vim.log.levels.WARN) end
  local out = vim.fn.fnamemodify(name, ":r") .. ".html"
  local page = html.page(title_of(buf), html.render(vim.api.nvim_buf_get_lines(buf, 0, -1, false)), false)
  vim.fn.writefile(vim.split(page, "\n", { plain = true }), out)
  vim.notify("Сохранено: " .. out)
  return out
end

-- буфер закрыт (:bd или :bw) → забываем его превью, без превью гасим сервер
vim.api.nvim_create_autocmd({ "BufDelete", "BufWipeout" }, {
  group = vim.api.nvim_create_augroup("MarkdownPreview", { clear = true }),
  callback = function(a)
    if previews[a.buf] then M.close(a.buf) end
  end,
})

return M
