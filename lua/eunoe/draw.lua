--- What is drawn on the conversation: boxes, icons and colors, the left
--- column, and the text of closed folds.
local format = require("eunoe.format")
local tpl = require("eunoe.heading")
local render = require("eunoe.render")
local state = require("eunoe.state")
local text = require("eunoe.text")

local M = {}

--- Color the headings' speaker parts (`{icon}`, `{name}` and `**bold**`
--- spans, see `eunoe.heading`) and keep Markdown out of the rest of the
--- heading: `[opus-5-5]` is a link to Treesitter. Draw the icons, the top
--- border's fill after the heading and the bottom border over the blank line
--- after each message; the left side is in 'statuscolumn'
--- (`M.statuscolumn()`).
---@param st eunoe.State
function M.decorate(st)
  local buf, rendered, width = st.buf, st.rendered, st.box_width
  local ns = require("eunoe.highlight").ns
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for _, m in ipairs(rendered.messages) do
    local sp = st.speakers[m.role]
    local row = m.line - 1
    -- ╭─ 38 · You ──────── (╭─ is in the statuscolumn)
    vim.api.nvim_buf_set_extmark(buf, ns, row, 0, {
      virt_text = { { " ", sp.hl } },
      virt_text_pos = "inline",
      priority = 199,
    })
    -- `eol` text starts one column after the line: that's the space.
    local used = 1 + text.width(rendered.lines[m.line])
    for _, icon in ipairs(m.icons) do
      used = used + text.width(icon.text)
    end
    local fill = math.max(1, width - used - 1)
    vim.api.nvim_buf_set_extmark(buf, ns, row, 0, {
      virt_text = { { string.rep("─", fill), sp.hl } },
      virt_text_pos = "eol",
      priority = 200,
    })
    -- ╰──────  over the blank line after each message, the last one
    -- included, so the border is always a buffer row: `G` and the window
    -- bottom show it.
    vim.api.nvim_buf_set_extmark(buf, ns, m.stop - 1, 0, {
      virt_text = { { string.rep("─", width), sp.hl } },
      virt_text_pos = "overlay",
      priority = 200,
    })
    -- Above Treesitter's colors and conceals (priority 100).
    local line = rendered.lines[m.line]
    vim.api.nvim_buf_set_extmark(buf, ns, row, 0, { end_col = #line, hl_group = "EunoeHeading", priority = 150 })
    -- Nothing can undo a conceal, but a mark above it can conceal the
    -- character with itself.
    for col, char in line:gmatch("()([%[%]%*_`~<>\\])") do
      vim.api.nvim_buf_set_extmark(buf, ns, row, col - 1, {
        end_col = col,
        conceal = char,
        hl_group = "EunoeHeading",
        priority = 160,
      })
    end
    for _, icon in ipairs(m.icons) do
      vim.api.nvim_buf_set_extmark(buf, ns, row, icon.col, {
        virt_text = { { icon.text, sp.hl } },
        virt_text_pos = "inline",
        priority = 200,
      })
    end
    for _, s in ipairs(m.spans) do
      vim.api.nvim_buf_set_extmark(buf, ns, row, s[1], { end_col = s[2], hl_group = sp.hl, priority = 200 })
    end
  end
end

--- 'statuscolumn' of the eunoe window: the left side of each message's
--- box (`╭─`, `│ `, `╰─`), or a bar for a message folded to one line, in the
--- speaker's color. Unlike signs, it shows on wrapped rows too.
---@return string
function M.statuscolumn()
  local column, hl = M.left_column(vim.g.statusline_winid, vim.v.lnum, vim.v.virtnum)
  return hl and ("%#" .. hl .. "#" .. column .. "%*") or column
end

--- The left column of one screen row: its text and highlight group.
---@param win integer
---@param lnum integer
---@param virtnum integer 0 for a line's first row, more for wrapped rows, less for virtual lines.
---@return string text, string? hl
function M.left_column(win, lnum, virtnum)
  local st = state.of(win)
  if not st then
    return ""
  end
  local m = virtnum >= 0 and render.message_at(st.rendered, lnum)
  if not m then
    return "  "
  end
  local hl = st.speakers[m.role].hl
  if lnum == m.line and virtnum == 0 then
    local folded = vim.api.nvim_win_call(win, function()
      return vim.fn.foldclosed(lnum) == lnum
    end)
    return folded and "▎ " or "╭─", hl
  end
  return lnum == m.stop and "╰─" or "│ ", hl
end

--- The start of a message, on one line. Links to artifacts are left out when
--- the heading has their icon, unless there's nothing else.
---@param m eunoe.Message
---@param template string The heading's template.
---@return string
local function preview(m, template)
  if m.values.artifacts and template:find("{artifacts}", 1, true) then
    local lines = {}
    for i, line in ipairs(m.source) do
      if not m.links[i] then
        lines[#lines + 1] = line
      end
    end
    local start = text.flatten(lines)
    if start ~= "" then
      return start
    end
  end
  return text.flatten(m.source)
end

--- The closed message fold, in one-line mode: the heading with its colors,
--- then the start of the message.
---@param st eunoe.State
---@param m eunoe.Message
---@param width integer Columns for the whole line.
---@return [string, string][]
function M.message_line(st, m, width)
  local sp = st.speakers[m.role]
  local r = st.rendered
  local chunks = tpl.render(r.formats[m.role], m.values, r.field_widths)
  local shown = text.width(tpl.text(chunks))
  if shown < r.heading_width then
    chunks[#chunks + 1] = { text = string.rep(" ", r.heading_width - shown) }
  end
  local out, used = {}, 0
  local function push(str, hl)
    out[#out + 1] = { str, hl }
    used = used + text.width(str)
  end
  for _, c in ipairs(chunks) do
    push(c.text, c.speaker and sp.hl or "EunoeOneline")
  end
  local start = preview(m, r.formats[m.role])
  if start ~= "" and width - used > 4 then
    push("  " .. text.clip(start, width - used - 2), "EunoeOneline")
  end
  return out
end

--- Fold text: a message in one-line mode, or how many lines a truncation
--- fold hides.
function M.foldtext()
  local st = state.of()
  local m = st and render.message_at(st.rendered, vim.v.foldstart)
  if m and m.line == vim.v.foldstart then
    local width = vim.api.nvim_win_get_width(0)
    return M.message_line(st, m, st.wrap and math.min(width, st.wrap) or width)
  end
  for _, f in ipairs(m and m.folds or {}) do
    if f.first == vim.v.foldstart then
      return { { ("… %s more lines (za to expand)"):format(format.count(f.last - f.first + 1)), "EunoeTruncated" } }
    end
  end
  return vim.fn.foldtext()
end

return M
