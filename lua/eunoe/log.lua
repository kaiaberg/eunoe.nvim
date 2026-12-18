--- The agent's raw log (its transcript), opened read-only: `:Eunoe log`.
local M = {}

local state = require("eunoe.state")

local function notify(msg, level)
  vim.notify("eunoe: " .. msg, level or vim.log.levels.INFO)
end

--- The window eunoe was opened from, when it's in this tab page.
---@param st table
---@return integer?
local function prev_win(st)
  local prev = st.prev_win
  if
    prev
    and vim.api.nvim_win_is_valid(prev)
    and vim.api.nvim_win_get_tabpage(prev) == vim.api.nvim_get_current_tabpage()
  then
    return prev
  end
end

--- Open a log read-only ('readonly' and 'nomodifiable': the agent keeps
--- writing to it), at its end, in a new window like `:help`, so `:q` closes
--- only the log (and `view.auto_close` leaves the editor alone). Modifiers
--- (`:tab`, `:vertical` …) place the window. From the eunoe split, the
--- window it was opened from is split, not the narrow split itself.
---@param path string?
---@param mods table? Command modifiers, as `nvim_cmd()` takes them.
function M.open(path, mods)
  if not path then
    return notify("the session has no log yet")
  end
  if vim.fn.filereadable(path) == 0 then
    return notify(("can't read the log %s"):format(path), vim.log.levels.WARN)
  end
  local win, st = state.current()
  if win == vim.api.nvim_get_current_win() then
    local prev = prev_win(st)
    if prev and prev ~= win then
      vim.api.nvim_set_current_win(prev)
    end
  end
  local ok, err = pcall(vim.cmd, {
    cmd = "sview",
    args = { path },
    mods = mods or {},
    magic = { file = false },
  })
  if not ok then
    return notify(tostring(err):gsub("^.-:(E%d+:)", "%1"), vim.log.levels.ERROR)
  end
  local buf = vim.api.nvim_get_current_buf()
  vim.bo[buf].modifiable = false
  vim.bo[buf].autoread = true
  vim.api.nvim_win_set_cursor(0, { vim.api.nvim_buf_line_count(buf), 0 })
end

return M
