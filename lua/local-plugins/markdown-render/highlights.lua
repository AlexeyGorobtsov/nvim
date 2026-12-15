local M = {}

local function hl(name)
  local ok, h = pcall(vim.api.nvim_get_hl, 0, { name = name, link = false })
  return ok and h or {}
end

local function fg(name, fallback)
  local v = hl(name).fg
  return v and string.format("#%06x", v) or fallback
end

local function bg(name, fallback)
  local v = hl(name).bg
  return v and string.format("#%06x", v) or fallback
end

local function cterm(name, attr)
  return tonumber(vim.fn.synIDattr(vim.fn.hlID(name), attr, "cterm"))
end

function M.apply()
  local blue    = fg("Function", "#7aa2f7")
  local green   = fg("String", "#9ece6a")
  local yellow  = fg("Type", "#e0af68")
  local purple  = fg("Statement", "#bb9af7")
  local cyan    = fg("Special", "#7dcfff")
  local comment = fg("Comment", "#565f89")
  local soft    = bg("CursorLine", "#2a2f41")

  local c_blue    = cterm("Function", "fg")
  local c_green   = cterm("String", "fg")
  local c_yellow  = cterm("Type", "fg")
  local c_purple  = cterm("Statement", "fg")
  local c_cyan    = cterm("Special", "fg")
  local c_comment = cterm("Comment", "fg")
  local c_soft    = cterm("CursorLine", "bg")

  local groups = {
    MdH1         = { fg = blue, ctermfg = c_blue, bold = true, bg = soft, ctermbg = c_soft },
    MdH2         = { fg = green, ctermfg = c_green, bold = true, bg = soft, ctermbg = c_soft },
    MdH3         = { fg = yellow, ctermfg = c_yellow, bold = true },
    MdH4         = { fg = purple, ctermfg = c_purple, bold = true },
    MdH5         = { fg = cyan, ctermfg = c_cyan, bold = true },
    MdH6         = { fg = comment, ctermfg = c_comment, bold = true },
    MdBold       = { bold = true },
    MdItalic     = { italic = true },
    MdStrike     = { strikethrough = true, fg = comment, ctermfg = c_comment },
    MdCodeInline = { fg = yellow, ctermfg = c_yellow, bg = soft, ctermbg = c_soft },
    MdCodeBlock  = { bg = soft, ctermbg = c_soft },
    MdCodeFence  = { fg = comment, ctermfg = c_comment, italic = true },
    MdLink       = { fg = cyan, ctermfg = c_cyan, underline = true },
    MdQuote      = { fg = purple, ctermfg = c_purple },
    MdQuoteText  = { fg = comment, ctermfg = c_comment, italic = true },
    MdBullet     = { fg = blue, ctermfg = c_blue },
    MdNumber     = { fg = blue, ctermfg = c_blue, bold = true },
    MdHr         = { fg = comment, ctermfg = c_comment },
    MdTable      = { fg = comment, ctermfg = c_comment },
    MdCheck      = { fg = yellow, ctermfg = c_yellow },
    MdCheckDone  = { fg = green, ctermfg = c_green },
    MdDone       = { fg = comment, ctermfg = c_comment, strikethrough = true },
  }

  local set_hl = vim.api.nvim_set_hl
  for name, val in pairs(groups) do
    set_hl(0, name, val)
  end
end

return M

