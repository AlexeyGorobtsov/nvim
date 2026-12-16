-- Shift+Enter в терминале nvim (Code) = новая строка.
-- Apple Terminal шлёт Shift+Enter как обычный Enter, поэтому состояние Shift спрашиваем у macOS
-- и отправляем ESC+CR.
if vim.env.TERM_PROGRAM ~= "Apple_Terminal" or vim.fn.has("mac") == 0 then return end

local ok, ffi = pcall(require, "ffi")
if not ok then return end
pcall(ffi.cdef, "uint64_t CGEventSourceFlagsState(int32_t stateID);")
local loaded, cg = pcall(ffi.load, "/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics")
if not loaded then return end

local SHIFT = 0x20000 -- kCGEventFlagMaskShift

vim.keymap.set("t", "<CR>", function()
  local flags = tonumber(cg.CGEventSourceFlagsState(0)) -- 0 = текущая сессия пользователя
  return bit.band(flags, SHIFT) ~= 0 and "<M-CR>" or "<CR>"
end, { expr = true, desc = "Enter / Shift+Enter = new line" })
