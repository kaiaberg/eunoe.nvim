--- What eunoe knows about its open splits, what it keeps for the next one,
--- and the status data for status lines.
local config = require("eunoe.config")
local render = require("eunoe.render")

local M = {}

---@class eunoe.Speaker
---@field name string
---@field hl string Highlight group of the speaker's name, icon and box.
---@field icon string|false? Icon before the name; false or nil for none.

---@class eunoe.State
---@field buf integer
---@field turns eunoe.Turn[]
---@field total integer Turns in the session.
---@field session { reader: string, id: string, label: string? }
---@field speakers { prompt: eunoe.Speaker, reply: eunoe.Speaker }
---@field loaded integer When the session was read (seconds since the epoch).
---@field reload fun()
---@field config eunoe.Config The options when the session was read.
---@field left integer Columns of the left column: the box's side or the bar.
---@field mode "oneline"|"compact"|"expanded"
---@field layout "top"|"right"
---@field zoomed integer|false The zoomed size, or false.
---@field normal_size integer? The size to go back to from the zoom.
---@field prev_win integer The window eunoe was opened from (for quoting).
---@field rendered eunoe.Rendered
---@field wrap integer|false Width the text is wrapped to.
---@field widest integer Width of the widest line of text.
---@field box_width integer

--- The state of each eunoe buffer, by buffer number.
---@type table<integer, eunoe.State>
M.bufs = {}

--- Kept across reloads and closing, until Neovim exits: the mode and the
--- layout last used, and `zoom` to open the next split zoomed.
---@type { mode: string?, layout: string?, zoom: boolean? }
M.kept = {}

--- The state of the eunoe buffer in a window; nil for other windows.
---@param win integer? Default: the current window.
---@return eunoe.State?
function M.of(win)
  return M.bufs[vim.api.nvim_win_get_buf(win or 0)]
end

--- The eunoe window in the current tab page, if any.
---@return integer? win, eunoe.State? state
function M.current()
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    local st = M.of(win)
    if st then
      return win, st
    end
  end
end

--- The split's mode, or the one it will open in.
---@return "oneline"|"compact"|"expanded"
function M.mode()
  local _, st = M.current()
  return st and st.mode or M.kept.mode or config.options.view.mode
end

--- The split's layout, or the one it will open in.
---@return "top"|"right"
function M.layout()
  local _, st = M.current()
  return st and st.layout or M.kept.layout or config.options.view.layout
end

---@class eunoe.Status
---@field buf integer The eunoe buffer.
---@field agent string The agent's display name ("Claude Code").
---@field reader string The reader's name ("claude").
---@field session string The session id.
---@field turns integer Turns shown.
---@field total integer Turns in the session.
---@field mode "oneline"|"compact"|"expanded"
---@field turn integer? Turn at the cursor.
---@field role "prompt"|"reply"? Message at the cursor.
---@field speaker string? Its speaker's name ("You", "Claude").
---@field loaded integer When the session was read (seconds since the epoch).
---@field zoomed boolean Whether the split is zoomed.

--- Status data of the split in the current tab page, computed now.
---@return eunoe.Status?
function M.status()
  local win, st = M.current()
  if not st then
    return nil
  end
  local m = render.message_at(st.rendered, vim.api.nvim_win_get_cursor(win)[1])
  return {
    buf = st.buf,
    agent = st.session.label or st.session.reader,
    reader = st.session.reader,
    session = st.session.id,
    turns = #st.turns,
    total = st.total,
    mode = st.mode,
    turn = m and m.turn,
    role = m and m.role,
    speaker = m and st.speakers[m.role].name,
    loaded = st.loaded,
    zoomed = st.zoomed ~= false,
  }
end

--- Refresh `b:eunoe_status` and fire `User EunoeStatus` when it changed.
function M.update_status()
  local status = M.status()
  if not status or vim.deep_equal(vim.b[status.buf].eunoe_status, status) then
    return
  end
  vim.b[status.buf].eunoe_status = status
  vim.api.nvim_exec_autocmds("User", { pattern = "EunoeStatus", modeline = false, data = status })
end

return M
