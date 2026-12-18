-- Простой конвертер markdown → HTML (без сторонних библиотек)
local tbl = require("local-plugins.markdown-render.table")

local M = {}

local function esc(s)
  return (s:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub('"', "&quot;"))
end
M.escape = esc

---------------------------------------------------------------- inline

local INLINE_TAGS = {}
for t in ("a b i u s br kbd sub sup mark span small abbr img del ins em strong code details summary")
  :gmatch("%a+") do INLINE_TAGS[t] = true end

local function inline(text)
  local slots = {}
  local function keep(html)
    slots[#slots + 1] = html
    return "\1" .. #slots .. "\2"
  end

  -- `код` (в т.ч. ``код с ` внутри``)
  text = text:gsub("(`+)(.-)%1", function(_, code)
    return keep("<code>" .. esc(vim.trim(code)) .. "</code>")
  end)
  -- экранирование \*
  text = text:gsub("\\([%p])", function(c) return keep(esc(c)) end)
  -- <https://...>
  text = text:gsub("<(https?://[^>%s]+)>", function(u)
    return keep('<a href="' .. esc(u) .. '">' .. esc(u) .. "</a>")
  end)
  -- встроенные html-теги из короткого списка (<br>, <kbd>…); прочее, вроде Vec<String>, экранируется
  text = text:gsub("(<(/?)(%a+)([^<>]*)>)", function(tag, _, name)
    return INLINE_TAGS[name:lower()] and keep(tag) or nil
  end)

  text = esc(text)

  text = text:gsub("!%[([^%]]*)%]%(([^%)%s]+)[^%)]*%)", function(alt, src)
    return keep('<img src="' .. src .. '" alt="' .. alt .. '">')
  end)
  text = text:gsub("%[([^%]]+)%]%(([^%)%s]*)[^%)]*%)", function(label, href)
    return keep('<a href="' .. href .. '">' .. inline(label) .. "</a>")
  end)
  -- голые ссылки
  text = text:gsub("%f[%w](https?://[%w%-%._~:/%?#@!%$&'%*%+,;=%%]+[%w/])", function(u)
    return keep('<a href="' .. u .. '">' .. u .. "</a>")
  end)

  text = text:gsub("%*%*(.-%S)%*%*", "<strong>%1</strong>")
  text = text:gsub("%f[_%w]__(.-%S)__%f[^_%w]", "<strong>%1</strong>")
  text = text:gsub("%*([^%s%*][^%*]-)%*", "<em>%1</em>")
  text = text:gsub("%f[_%w]_([^%s_][^_]-)_%f[^_%w]", "<em>%1</em>")
  text = text:gsub("~~(.-%S)~~", "<del>%1</del>")
  text = text:gsub("==(.-%S)==", "<mark>%1</mark>")

  -- слоты могут быть вложенными (ссылка с кодом внутри)
  for _ = 1, 5 do
    local n
    text, n = text:gsub("\1(%d+)\2", function(i) return slots[tonumber(i)] end)
    if n == 0 then break end
  end
  return text
end
M.inline = inline

---------------------------------------------------------------- blocks

local function is_blank(l) return l:match("^%s*$") ~= nil end

local function is_hr(l)
  local s = l:gsub("%s", "")
  if #s < 3 then return false end
  local c = s:sub(1, 1)
  return (c == "-" or c == "*" or c == "_") and s == c:rep(#s)
end

local function list_marker(l)
  local ind, mark, rest = l:match("^(%s*)([%-%*%+])%s+(.*)$")
  if ind then return #ind, false, rest, #ind + #mark + (#l - #ind - #mark - #rest) end
  local num
  ind, num, rest = l:match("^(%s*)(%d+)[%.%)]%s+(.*)$")
  if ind then
    local marker_len = #l - #ind - #rest
    return #ind, true, rest, #ind + marker_len, tonumber(num)
  end
end

local function fence(l)
  local m, lang = l:match("^%s*(```+)%s*([^`]*)$")
  if m then return m, lang end
  return l:match("^%s*(~~~+)%s*(.*)$")
end

local function dedent(l, n)
  local ws = l:match("^%s*")
  return l:sub(math.min(#ws, n) + 1)
end

local function slug(s, used)
  s = s:gsub("<[^>]+>", ""):lower():gsub("[^%w%s\128-\255%-]", ""):gsub("%s+", "-")
  local base, n = s, 1
  while used[s] do n = n + 1; s = base .. "-" .. n end
  used[s] = true
  return s
end

local render_blocks

local function render_table(rows)
  local aligns = tbl.parse_sep(rows[2])
  local out = { "<table>", "<thead><tr>" }
  local function cells(line, tag)
    local r = {}
    local cs = tbl.split_row(line)
    for c = 1, #aligns do
      local a = aligns[c] ~= "none" and (' style="text-align:' .. aligns[c] .. '"') or ""
      r[#r + 1] = "<" .. tag .. a .. ">" .. inline(cs[c] or "") .. "</" .. tag .. ">"
    end
    return table.concat(r)
  end
  out[#out + 1] = cells(rows[1], "th")
  out[#out + 1] = "</tr></thead><tbody>"
  for i = 3, #rows do out[#out + 1] = "<tr>" .. cells(rows[i], "td") .. "</tr>" end
  out[#out + 1] = "</tbody></table>"
  return table.concat(out, "\n")
end

local function starts_block(lines, i)
  local l = lines[i]
  return is_blank(l) or l:match("^%s*#+%s") or fence(l) or l:match("^%s*>")
    or is_hr(l) or list_marker(l) or (l:find("|", 1, true) and tbl.parse_sep(lines[i + 1]))
    or l:match("^%s*<%a") or l:match("^%s*<!%-%-")
end

render_blocks = function(lines, ctx, line_offset)
  local out, i, n = {}, 1, #lines
  local function attr(idx)
    return line_offset and (' data-line="' .. (line_offset + idx - 1) .. '"') or ""
  end
  while i <= n do
    local l = lines[i]
    local f_mark, f_lang = fence(l)
    local h_marks, h_text = l:match("^%s*(#+)%s+(.-)%s*#*%s*$")

    if is_blank(l) then
      i = i + 1

    elseif f_mark then
      local start, code = i, {}
      local f_ind = #l:match("^%s*")
      i = i + 1
      while i <= n and not lines[i]:match("^%s*" .. f_mark:sub(1, 1):rep(#f_mark) .. "+%s*$") do
        code[#code + 1] = dedent(lines[i], f_ind)
        i = i + 1
      end
      i = i + 1
      local lang = vim.trim(f_lang or ""):match("^%S*")
      local cls = lang ~= "" and (' class="language-' .. esc(lang) .. '"') or ""
      local label = lang ~= "" and ('<span class="lang">' .. esc(lang) .. "</span>") or ""
      out[#out + 1] = "<pre" .. attr(start) .. ">" .. label .. "<code" .. cls .. ">"
        .. esc(table.concat(code, "\n")) .. "</code></pre>"

    elseif h_marks and #h_marks <= 6 then
      local lvl, body = #h_marks, inline(h_text)
      out[#out + 1] = ("<h%d id=\"%s\"%s>%s</h%d>"):format(lvl, slug(body, ctx.ids), attr(i), body, lvl)
      i = i + 1

    elseif is_hr(l) then
      out[#out + 1] = "<hr" .. attr(i) .. ">"
      i = i + 1

    elseif l:match("^%s*>") then
      local start, inner = i, {}
      while i <= n and not is_blank(lines[i]) do
        inner[#inner + 1] = (lines[i]:gsub("^%s*>%s?", ""))
        i = i + 1
      end
      local kind = inner[1] and inner[1]:match("^%[!(%u+)%]%s*$")
      if kind then
        table.remove(inner, 1)
        out[#out + 1] = '<blockquote class="callout callout-' .. kind:lower() .. '"' .. attr(start)
          .. '><p class="callout-title">' .. kind:sub(1, 1) .. kind:sub(2):lower() .. "</p>"
          .. render_blocks(inner, ctx) .. "</blockquote>"
      else
        out[#out + 1] = "<blockquote" .. attr(start) .. ">" .. render_blocks(inner, ctx) .. "</blockquote>"
      end

    elseif l:find("|", 1, true) and tbl.parse_sep(lines[i + 1]) then
      local start, rows = i, { l, lines[i + 1] }
      i = i + 2
      while i <= n and lines[i]:find("|", 1, true) and not is_blank(lines[i]) do
        rows[#rows + 1] = lines[i]
        i = i + 1
      end
      out[#out + 1] = '<div class="table-wrap"' .. attr(start) .. ">" .. render_table(rows) .. "</div>"

    elseif list_marker(l) then
      local start = i
      local base, ordered, _, _, num = list_marker(l)
      local items, loose = {}, false
      while i <= n do
        local ind, ord, rest, content_col = list_marker(lines[i])
        if not ind or ind ~= base or ord ~= ordered then break end
        local body = { rest }
        i = i + 1
        while i <= n do
          local li = lines[i]
          if is_blank(li) then
            -- пустая строка: пункт продолжается, только если дальше идёт отступ
            local nxt = lines[i + 1]
            if nxt and not is_blank(nxt) and #nxt:match("^%s*") >= content_col then
              body[#body + 1] = ""
              loose = loose or not list_marker(nxt)
              i = i + 1
            else
              break
            end
          elseif #li:match("^%s*") >= content_col or (#li:match("^%s*") > base and list_marker(li)) then
            body[#body + 1] = dedent(li, content_col)
            i = i + 1
          elseif not starts_block(lines, i) then
            body[#body + 1] = li -- ленивое продолжение абзаца
            i = i + 1
          else
            break
          end
        end
        items[#items + 1] = body
        -- пустая строка между пунктами списка
        local nb, nord = list_marker(lines[i + 1] or "")
        if i <= n and is_blank(lines[i]) and nb == base and nord == ordered then
          loose = true
          i = i + 1
        end
      end
      local tag = ordered and "ol" or "ul"
      local start_attr = (ordered and num and num ~= 1) and (' start="' .. num .. '"') or ""
      local parts = { "<" .. tag .. start_attr .. attr(start) .. ">" }
      for _, body in ipairs(items) do
        local check = ""
        local box, rest = body[1]:match("^%[([ xX])%]%s+(.*)$")
        if box then
          body[1] = rest
          check = '<input type="checkbox" disabled' .. (box ~= " " and " checked" or "") .. "> "
        end
        local html = render_blocks(body, ctx)
        if not loose then html = html:gsub("^<p>(.-)</p>", "%1", 1) end
        parts[#parts + 1] = "<li" .. (box and ' class="task"' or "") .. ">" .. check .. html .. "</li>"
      end
      parts[#parts + 1] = "</" .. tag .. ">"
      out[#out + 1] = table.concat(parts, "\n")

    elseif l:match("^%s*<%a") or l:match("^%s*<!%-%-") then
      local raw = {}
      while i <= n and not is_blank(lines[i]) do
        raw[#raw + 1] = lines[i]
        i = i + 1
      end
      out[#out + 1] = table.concat(raw, "\n")

    else
      local start, para = i, {}
      while i <= n and (#para == 0 or not starts_block(lines, i)) do
        local li = vim.trim(lines[i])
        -- два пробела или \ в конце строки — перенос
        local hard = lines[i]:match("  $") or li:match("\\$")
        if hard then li = li:gsub("\\$", "") end
        para[#para + 1] = inline(li) .. (hard and "<br>" or "")
        i = i + 1
      end
      out[#out + 1] = "<p" .. attr(start) .. ">" .. table.concat(para, "\n") .. "</p>"
    end
  end
  return table.concat(out, "\n")
end

-- Возвращает HTML тела документа. data-line у верхних блоков — номер строки (1-based)
function M.render(lines)
  -- front matter
  local first = 1
  if lines[1] == "---" then
    for k = 2, #lines do
      if lines[k] == "---" or lines[k] == "..." then first = k + 1; break end
    end
  end
  local body = vim.list_slice(lines, first)
  return render_blocks(body, { ids = {} }, first)
end

---------------------------------------------------------------- page

M.CSS = [[
:root{--bg:#ffffff;--fg:#1f2328;--muted:#656d76;--border:#d1d9e0;--code-bg:#f6f8fa;
--accent:#0969da;--row:#f6f8fa;--mark:#fff8c5}
@media (prefers-color-scheme:dark){:root{--bg:#0d1117;--fg:#e6edf3;--muted:#9198a1;
--border:#3d444d;--code-bg:#151b23;--accent:#4493f8;--row:#151b23;--mark:#bb800926}}
*{box-sizing:border-box}
body{margin:0;background:var(--bg);color:var(--fg);
font:16px/1.6 -apple-system,BlinkMacSystemFont,"Segoe UI",Helvetica,Arial,sans-serif}
main{max-width:980px;margin:0 auto;padding:32px 40px 120px}
#bar{position:sticky;top:0;z-index:2;background:var(--bg);border-bottom:1px solid var(--border);
padding:8px 40px;font-size:13px;color:var(--muted);display:flex;gap:12px;align-items:center}
#bar .dot{width:8px;height:8px;border-radius:50%;background:#2da44e;display:inline-block}
#bar.off .dot{background:#cf222e}
h1,h2,h3,h4,h5,h6{margin:24px 0 16px;font-weight:600;line-height:1.25;scroll-margin-top:48px}
h1{font-size:2em;padding-bottom:.3em;border-bottom:1px solid var(--border)}
h2{font-size:1.5em;padding-bottom:.3em;border-bottom:1px solid var(--border)}
h3{font-size:1.25em}h4{font-size:1em}h5{font-size:.875em}h6{font-size:.85em;color:var(--muted)}
p,ul,ol,blockquote,pre,.table-wrap{margin:0 0 16px}
a{color:var(--accent);text-decoration:none}a:hover{text-decoration:underline}
ul,ol{padding-left:2em}li+li{margin-top:.25em}li>ul,li>ol{margin:.25em 0 0}
li.task{list-style:none}li.task input{margin:0 .4em 0 -1.4em;vertical-align:middle}
code{font:85% ui-monospace,SFMono-Regular,Menlo,monospace;background:var(--code-bg);
padding:.2em .4em;border-radius:6px}
pre{position:relative;background:var(--code-bg);padding:16px;border-radius:6px;overflow:auto;line-height:1.45}
pre code{background:none;padding:0;font-size:85%}
pre .lang{position:absolute;top:6px;right:10px;font-size:11px;color:var(--muted);font-family:ui-monospace,monospace}
blockquote{padding:0 1em;color:var(--muted);border-left:.25em solid var(--border)}
.callout{color:var(--fg);border-left-color:var(--accent)}
.callout-title{font-weight:600;color:var(--accent);margin-bottom:4px}
.callout-warning,.callout-caution{border-left-color:#d29922}
.callout-warning .callout-title,.callout-caution .callout-title{color:#d29922}
.table-wrap{overflow-x:auto}
table{border-collapse:collapse;border-spacing:0}
th,td{padding:6px 13px;border:1px solid var(--border)}
th{font-weight:600;background:var(--row)}tbody tr:nth-child(2n){background:var(--row)}
hr{height:.25em;padding:0;margin:24px 0;background:var(--border);border:0}
img{max-width:100%}mark{background:var(--mark);color:inherit}
.cursor{outline:2px solid var(--accent);outline-offset:4px;border-radius:2px}
]]

-- Полная страница. live = true → страница опрашивает сервер и обновляется
function M.page(title, body, live)
  local script = live and [[
<script>
let ver = null, cursor = null;
const bar = document.getElementById('bar'), status = document.getElementById('status');
function follow(line){
  if (line == null || line === cursor) return;
  cursor = line;
  let best = null;
  for (const el of document.querySelectorAll('#content > [data-line]')) {
    if (+el.dataset.line <= line) best = el; else break;
  }
  document.querySelectorAll('.cursor').forEach(e => e.classList.remove('cursor'));
  if (!best) return;
  best.classList.add('cursor');
  const r = best.getBoundingClientRect();
  if (r.top < 48 || r.bottom > innerHeight) best.scrollIntoView({block: 'center', behavior: 'smooth'});
}
async function tick(){
  try {
    const r = await fetch('__state', {cache: 'no-store'});
    if (!r.ok) throw 0;
    const s = await r.json();
    bar.classList.remove('off'); status.textContent = 'live';
    if (s.version !== ver) {
      const html = await (await fetch('__content', {cache: 'no-store'})).text();
      document.getElementById('content').innerHTML = html;
      document.title = s.title; ver = s.version; cursor = null;
    }
    follow(s.follow ? s.line : null);
    setTimeout(tick, 300);
  } catch (e) {
    bar.classList.add('off'); status.textContent = 'превью закрыто';
    setTimeout(tick, 3000);
  }
}
tick();
</script>]] or ""
  local bar = live and ('<div id="bar"><span class="dot"></span><span id="status">live</span><span>'
    .. esc(title) .. "</span></div>") or ""
  return table.concat({
    "<!DOCTYPE html><html><head><meta charset=\"utf-8\">",
    "<meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">",
    "<title>" .. esc(title) .. "</title><style>" .. M.CSS .. "</style></head><body>",
    bar, '<main id="content">', body, "</main>", script, "</body></html>",
  }, "\n")
end

return M
