--- Plain text helpers.
local M = {}

--- Display width of `text` in columns. Not `strdisplaywidth()`: that
--- measures in the current window, where 'linebreak' or 'showbreak' widen
--- text that is longer than the window.
---@param text string
---@return integer
function M.width(text)
  local w, tabstop = 0, vim.bo.tabstop
  for part, tab in text:gmatch("([^\t]*)(\t?)") do
    w = w + vim.api.nvim_strwidth(part)
    if tab ~= "" then
      w = w + tabstop - w % tabstop
    end
  end
  return w
end

return M
