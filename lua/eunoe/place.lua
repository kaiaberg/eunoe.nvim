--- The place in the split: opening at the end, and keeping the cursor, the
--- scroll position and the open folds when the text is drawn again.
local render = require("eunoe.render")

local M = {}

--- The highest top line that still shows the end of the buffer at the
--- bottom of the window (1 when everything fits).
---@param win integer
---@return integer
local function end_top(win)
  return vim.api.nvim_win_call(win, function()
    -- Text rows: nvim_win_get_height() also counts the 'winbar'.
    local height = vim.fn.winheight(win)
    local lnum, rows, top = vim.fn.line("$"), 0, 1
    while lnum >= 1 do
      local start = vim.fn.foldclosed(lnum)
      lnum = start ~= -1 and start or lnum
      rows = rows + vim.api.nvim_win_text_height(win, { start_row = lnum - 1, end_row = lnum - 1 }).all
      if rows > height then
        break
      end
      top, lnum = lnum, lnum - 1
    end
    return top
  end)
end

--- When there are empty rows under the end of the buffer, scroll so the end
--- is at the bottom of the window. Without this, one-line mode at the end
--- of the buffer shows one line and empty space.
---@param win integer
function M.fill(win)
  local top = end_top(win)
  vim.api.nvim_win_call(win, function()
    if top < vim.fn.winsaveview().topline then
      -- The cursor stays visible: it was below the old top line.
      vim.fn.winrestview({ topline = top })
    end
  end)
end

--- Open the split at its end: the end of the newest message is at the bottom
--- of the window, also when the message is taller than the window. The
--- cursor goes to its heading when that is on screen, else to the top line.
---@param win integer
---@param st eunoe.State
function M.at_end(win, st)
  local latest = st.rendered.messages[#st.rendered.messages]
  if not latest then
    return
  end
  local top = end_top(win)
  vim.api.nvim_win_call(win, function()
    vim.api.nvim_win_set_cursor(win, { math.max(latest.line, top), 0 })
    vim.fn.winrestview({ topline = top })
  end)
end

--- Where a line is, in terms that survive rendering at another width: a
--- message line by its source line and where its text starts there, other
--- lines by their message (heading line, blank line after the heading,
--- bottom) or their number.
local function anchor(rendered, lnum, col)
  local info = rendered.info[lnum]
  if info then
    -- The source byte at `col` (0-based), or where the line's text starts.
    return { message = info.message, src = info.src, col = math.max(col or 0, info.skip) + info.delta + 1 }
  end
  local m, index = render.message_at(rendered, lnum)
  if m then
    return { message = index, offset = lnum - m.line, bottom = lnum == m.stop }
  end
  return { line = lnum }
end

--- The line (and 0-based column) of an anchor in a new rendering.
---@return integer lnum, integer col
local function resolve(rendered, a)
  if a.line then
    return math.min(a.line, #rendered.lines), 0
  end
  local m = rendered.messages[a.message]
  if not a.src then
    return a.bottom and m.stop or math.min(m.line + a.offset, m.stop), 0
  end
  local best, col
  for l = m.first, m.last do
    local info = rendered.info[l]
    if info.src == a.src and (not best or info.skip + info.delta + 1 <= a.col) then
      best, col = l, math.max(info.skip, a.col - info.delta - 1)
    end
  end
  return best or m.first, col or 0
end

--- The view of the eunoe window, to restore after rendering at another
--- width: cursor and top line, and which truncation folds are open.
---@param win integer
---@param st eunoe.State
---@return table saved For `M.restore()`.
function M.save(win, st)
  return vim.api.nvim_win_call(win, function()
    local view = vim.fn.winsaveview()
    local open = {}
    for i, m in ipairs(st.rendered.messages) do
      -- -1: open. Inside a closed message fold it can't be told; it stays
      -- as the mode makes it.
      open[i] = {}
      for _, f in ipairs(m.folds) do
        open[i][f.links] = vim.fn.foldclosed(f.first) == -1
      end
    end
    return {
      cursor = anchor(st.rendered, view.lnum, view.col),
      top = anchor(st.rendered, view.topline),
      open = open,
    }
  end)
end

---@param win integer
---@param st eunoe.State Rendered again.
---@param saved table
function M.restore(win, st, saved)
  vim.api.nvim_win_call(win, function()
    for i, m in ipairs(st.rendered.messages) do
      for _, f in ipairs(m.folds) do
        if saved.open[i][f.links] then
          vim.cmd(("silent! %dfoldopen"):format(f.first))
        end
      end
    end
    local lnum, col = resolve(st.rendered, saved.cursor)
    vim.api.nvim_win_set_cursor(win, { lnum, col })
    vim.fn.winrestview({ topline = math.min((resolve(st.rendered, saved.top)), lnum) })
  end)
  -- A taller or wider rendering leaves the same top line with rows to fill.
  M.fill(win)
end

return M
