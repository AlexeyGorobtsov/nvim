-- Выравнивание markdown-таблиц в буфере
local M = {}

local width = vim.fn.strdisplaywidth

-- Делит строку таблицы на ячейки; `|` внутри `кода` и `\|` не считаются разделителем
function M.split_row(line)
  local s = line:gsub("^%s*", ""):gsub("%s*$", "")
  if s:sub(1, 1) == "|" then s = s:sub(2) end
  local cells, buf, i, n = {}, {}, 1, #s
  local code_run = nil -- длина открывающей серии ` внутри кода
  local trailing_pipe = false
  while i <= n do
    local c = s:sub(i, i)
    -- внутри `кода` «\» — обычный символ (`Ctrl+\`), экранирует он там только |
    if c == "\\" and i < n and (not code_run or s:sub(i + 1, i + 1) == "|") then
      buf[#buf + 1] = s:sub(i, i + 1)
      i = i + 2
    elseif c == "`" then
      local run = s:match("^`+", i)
      if not code_run then code_run = #run
      elseif code_run == #run then code_run = nil end
      buf[#buf + 1] = run
      i = i + #run
    elseif c == "|" and not code_run then
      cells[#cells + 1] = vim.trim(table.concat(buf))
      buf = {}
      i = i + 1
      trailing_pipe = i > n
    else
      buf[#buf + 1] = c
      i = i + 1
    end
  end
  if not trailing_pipe then cells[#cells + 1] = vim.trim(table.concat(buf)) end
  return cells
end

local function parse_sep(line)
  if not line or not line:find("-", 1, true) or not line:find("|", 1, true) then return nil end
  local aligns = {}
  for _, c in ipairs(M.split_row(line)) do
    if not c:match("^:?%-+:?$") then return nil end
    local l, r = c:sub(1, 1) == ":", c:sub(-1) == ":"
    aligns[#aligns + 1] = (l and r) and "center" or r and "right" or l and "left" or "none"
  end
  return aligns
end
M.parse_sep = parse_sep

local function is_row(line)
  return line and line:find("|", 1, true) ~= nil and not line:match("^%s*$")
end

local function pad(text, w, align)
  local gap = w - width(text)
  if gap <= 0 then return text end
  if align == "right" then return string.rep(" ", gap) .. text end
  if align == "center" then
    local l = math.floor(gap / 2)
    return string.rep(" ", l) .. text .. string.rep(" ", gap - l)
  end
  return text .. string.rep(" ", gap)
end

local function sep_cell(w, align)
  if align == "center" then return ":" .. string.rep("-", w - 2) .. ":" end
  if align == "right" then return string.rep("-", w - 1) .. ":" end
  if align == "left" then return ":" .. string.rep("-", w - 1) end
  return string.rep("-", w)
end

-- Форматирует одну таблицу (список строк), возвращает новые строки
function M.format(lines)
  local indent = lines[1]:match("^%s*")
  local aligns = parse_sep(lines[2])
  local rows, ncol = {}, #aligns
  for i, l in ipairs(lines) do
    if i ~= 2 then
      local cells = M.split_row(l)
      rows[#rows + 1] = cells
      ncol = math.max(ncol, #cells)
    end
  end
  local widths = {}
  for c = 1, ncol do
    widths[c] = 3
    for _, r in ipairs(rows) do widths[c] = math.max(widths[c], width(r[c] or "")) end
  end
  local function line_of(cells)
    return indent .. "| " .. table.concat(cells, " | ") .. " |"
  end
  local out = {}
  for ri, r in ipairs(rows) do
    local cells = {}
    for c = 1, ncol do cells[c] = pad(r[c] or "", widths[c], aligns[c]) end
    out[#out + 1] = line_of(cells)
    if ri == 1 then
      local sep = {}
      for c = 1, ncol do sep[c] = sep_cell(widths[c], aligns[c]) end
      out[#out + 1] = line_of(sep)
    end
  end
  return out
end

-- Находит таблицы в строках: { {start, finish}, ... } (1-based, включительно)
function M.find_tables(lines, first, last)
  local found, i, in_fence = {}, first or 1, false
  last = last or #lines
  while i <= last do
    local l = lines[i]
    if l:match("^%s*```") or l:match("^%s*~~~") then in_fence = not in_fence end
    if not in_fence and is_row(l) and parse_sep(lines[i + 1]) then
      local j = i + 2
      while j <= #lines and is_row(lines[j]) do j = j + 1 end
      found[#found + 1] = { i, j - 1 }
      i = j
    else
      i = i + 1
    end
  end
  return found
end

-- Форматирует все таблицы буфера (или пересекающие диапазон строк)
function M.format_buffer(buf, line1, line2)
  buf = buf or vim.api.nvim_get_current_buf()
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local tables = M.find_tables(lines)
  local count, changed = 0, 0
  -- с конца, чтобы номера строк не съезжали
  for k = #tables, 1, -1 do
    local s, e = tables[k][1], tables[k][2]
    if not line1 or (e >= line1 and s <= line2) then
      local old = vim.list_slice(lines, s, e)
      local new = M.format(old)
      count = count + 1
      if not vim.deep_equal(old, new) then
        for n = 1, #new do
          if old[n] ~= new[n] then changed = changed + 1 end
        end
        vim.api.nvim_buf_set_lines(buf, s - 1, e, false, new)
      end
    end
  end
  return count, changed
end

return M
