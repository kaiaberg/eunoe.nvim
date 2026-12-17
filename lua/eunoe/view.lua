--- The conversation buffer: rendering turns into Markdown with truncation
--- folds, and the split that shows it.
local format = require("eunoe.format")
local tpl = require("eunoe.heading")
local layout = require("eunoe.layout")
local render = require("eunoe.render")
local text = require("eunoe.text")

local M = {}

-- Per-buffer state: rendered data, keyed by buffer number.
M.state = {}

--- The closed message fold, in one-line mode: the heading with its colors,
--- then the start of the message.
---@param st table
---@param m eunoe.Message
---@param width integer Columns for the whole line.
---@return [string, string][]
function M.message_line(st, m, width)
  local sp = st.speakers[m.role]
  local h = st.heading or {}
  local r = st.rendered
  local pad = h.pad ~= false and r.field_widths or nil
  local chunks = tpl.render(r.formats[m.role], m.values, pad)
  local shown = text.width(tpl.text(chunks))
  if pad and shown < r.heading_width then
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
  local start = text.flatten(m.source)
  if start ~= "" and width - used > 4 then
    push("  " .. text.clip(start, width - used - 2), "EunoeOneline")
  end
  return out
end

--- Fold text: a message in one-line mode, or how many lines a truncation
--- fold hides.
function M.foldtext()
  local st = M.state[vim.api.nvim_get_current_buf()]
  local m = st and render.message_at(st.rendered, vim.v.foldstart)
  if m and m.line == vim.v.foldstart then
    local width = vim.api.nvim_win_get_width(0)
    return M.message_line(st, m, st.wrap and math.min(width, st.wrap) or width)
  elseif m and m.fold == vim.v.foldstart then
    return { { ("… %s more lines (za to expand)"):format(format.count(m.last - m.fold + 1)), "EunoeTruncated" } }
  end
  return vim.fn.foldtext()
end

local function find_win(buf)
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.api.nvim_win_get_buf(win) == buf then
      return win
    end
  end
end

--- The eunoe window in the current tab page, if any.
---@return integer? win, integer? buf
function M.current()
  for buf in pairs(M.state) do
    if vim.api.nvim_buf_is_valid(buf) then
      local win = find_win(buf)
      if win then
        return win, buf
      end
    else
      M.state[buf] = nil
    end
  end
end

--- The layouts: "top" (a band across the top) and "right" (a column at the
--- right).
---@type table<string, boolean>
M.LAYOUTS = { top = true, right = true }

--- The modes: one line per message, compact (messages open, long text cut
--- to `truncate.lines`), everything open. Each is a fold level, and the
--- compact mode's cut text is folded.
M.ONELINE, M.COMPACT, M.EXPANDED = 0, 1, 2
M.MODES = { oneline = M.ONELINE, compact = M.COMPACT, expanded = M.EXPANDED }
M.MODE_ORDER = { "oneline", "compact", "expanded" }

--- The mode of a fold level (`zr` can go past 2: still expanded).
---@param level integer
---@return "oneline"|"compact"|"expanded"
function M.mode_of(level)
  if level <= M.ONELINE then
    return "oneline"
  elseif level == M.COMPACT then
    return "compact"
  end
  return "expanded"
end

-- The mode kept across reloads and reopening; nil until the mode is first
-- set, so `view.mode` decides.
M.kept_mode = nil

--- Set the fold level of the eunoe window for a mode. In compact mode the
--- newest reply's truncation fold is opened (`truncate.open_latest`).
---@param win integer
---@param name "oneline"|"compact"|"expanded"
function M.set_level(win, name)
  local st = M.state[vim.api.nvim_win_get_buf(win)]
  vim.wo[win].foldlevel = M.MODES[name]
  local latest = st and st.rendered.messages[#st.rendered.messages]
  if name == "compact" and st and st.open_latest and latest and latest.fold then
    vim.api.nvim_win_call(win, function()
      vim.cmd(("silent! %dfoldopen"):format(latest.fold))
    end)
  end
end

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
local function fill(win)
  local top = end_top(win)
  vim.api.nvim_win_call(win, function()
    if top < vim.fn.winsaveview().topline then
      -- The cursor stays visible: it was below the old top line.
      vim.fn.winrestview({ topline = top })
    end
  end)
end

--- The mode of the eunoe window.
---@param win integer
---@return "oneline"|"compact"|"expanded"
function M.mode(win)
  local st = M.state[vim.api.nvim_win_get_buf(win)]
  return st and st.mode or M.kept_mode or require("eunoe.config").options.view.mode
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

--- Status data of an eunoe buffer, computed now.
---@param buf integer
---@return eunoe.Status?
function M.status(buf)
  local st = M.state[buf]
  if not st then
    return nil
  end
  local win = find_win(buf)
  local session = st.session or {}
  local m = win and render.message_at(st.rendered, vim.api.nvim_win_get_cursor(win)[1])
  return {
    buf = buf,
    agent = session.label or session.reader or "Agent",
    reader = session.reader or "",
    session = session.id or "",
    turns = #st.turns,
    total = st.total,
    mode = st.mode,
    turn = m and m.turn,
    role = m and m.role,
    speaker = m and st.names[m.role],
    loaded = st.loaded,
    zoomed = st.zoomed ~= false,
  }
end

--- Refresh `b:eunoe_status` and fire `User EunoeStatus` when it changed.
---@param buf integer
function M.update_status(buf)
  local status = M.status(buf)
  if not status or vim.deep_equal(vim.b[buf].eunoe_status, status) then
    return
  end
  vim.b[buf].eunoe_status = status
  vim.api.nvim_exec_autocmds("User", { pattern = "EunoeStatus", modeline = false, data = status })
end

local function apply_folds(win, st)
  vim.api.nvim_win_call(win, function()
    vim.cmd("silent! normal! zE")
    -- The cut text's fold first: an Ex range inside a closed fold would
    -- grow to the whole fold. The message's fold then wraps around it.
    for _, m in ipairs(st.rendered.messages) do
      if m.fold then
        vim.cmd(("%d,%dfold"):format(m.fold, m.last))
      end
      vim.cmd(("%d,%dfold"):format(m.line, m.stop))
    end
  end)
  M.set_level(win, st.mode)
end

--- Default icons: nf-md-robot for agents without their own.
M.ROBOT = "\u{f06a9}"

---@class eunoe.Speaker
---@field icon string|false? Icon before the name; false or nil for none.
---@field hl string Highlight group of the heading line.

---@class eunoe.Decorations
---@field style "box"|"bar"? A box around each message (default) or a bar next to it.
---@field width integer? Columns of the box, from the left column's end.

--- Color the headings' speaker parts (`{icon}`, `{name}` and `**bold**`
--- spans, see `eunoe.heading`) and keep Markdown out of the rest of the
--- heading: `[opus-5-5]` is a link to Treesitter. Draw the icons. In box style, also the top border's fill
--- after the heading and the bottom border over the blank line after each
--- message; the left side is in 'statuscolumn' (|M.statuscolumn()|).
---@param buf integer
---@param rendered eunoe.Rendered
---@param speakers { prompt: eunoe.Speaker, reply: eunoe.Speaker }
---@param deco eunoe.Decorations?
function M.decorate(buf, rendered, speakers, deco)
  deco = deco or {}
  local ns = require("eunoe.highlight").ns
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  local box = deco.style ~= "bar"
  local width = deco.width or 60
  for _, m in ipairs(rendered.messages) do
    local sp = speakers[m.role]
    local row = m.line - 1
    if box then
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
    end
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

--- The characters of the left column, per row kind and style.
M.LEFT = {
  box = { top = "╭─", body = "│ ", bottom = "╰─" },
}

--- 'statuscolumn' of the eunoe window: the left side of each message's
--- box (`╭─`, `│ `, `╰─`), or the bar in bar style, in the speaker's
--- color. Unlike signs, it shows on wrapped rows too. A message folded to
--- one line gets the bar in both styles.
---@return string
function M.statuscolumn()
  local text, hl = M.left_column(vim.g.statusline_winid, vim.v.lnum, vim.v.virtnum)
  return hl and ("%#" .. hl .. "#" .. text .. "%*") or text
end

--- The left column of one screen row: its text and highlight group.
---@param win integer
---@param lnum integer
---@param virtnum integer 0 for a line's first row, more for wrapped rows, less for virtual lines.
---@return string text, string? hl
function M.left_column(win, lnum, virtnum)
  local st = M.state[vim.api.nvim_win_get_buf(win)]
  if not st or st.left == 0 then
    return ""
  end
  local m = virtnum >= 0 and render.message_at(st.rendered, lnum)
  if not m then
    return "  "
  end
  local kind
  if lnum == m.line and virtnum == 0 then
    local folded = vim.api.nvim_win_call(win, function()
      return vim.fn.foldclosed(lnum) == lnum
    end)
    kind = folded and "oneline" or "top"
  elseif lnum == m.stop then
    kind = "bottom"
  else
    kind = "body"
  end
  local bar = (st.bar or "▎") .. " "
  local text
  if st.style == "bar" or kind == "oneline" then
    text = kind == "bottom" and "  " or bar
  else
    text = M.LEFT.box[kind]
  end
  return text, st.speakers[m.role].hl
end

local function set_win_options(win, st)
  local wo = vim.wo[win]
  if st.hints then
    wo.winbar = "%!v:lua.require'eunoe.view'.winbar()"
  end
  wo.foldmethod = "manual"
  wo.foldenable = true
  wo.foldtext = "v:lua.require'eunoe.view'.foldtext()"
  wo.foldcolumn = "0"
  wo.number = false
  wo.relativenumber = false
  wo.signcolumn = "no"
  wo.statuscolumn = "%!v:lua.require'eunoe.view'.statuscolumn()"
  wo.spell = false
  -- A global 'scrolloff' (e.g. 999 to keep the cursor centered) would move
  -- the view off the end of the conversation; the split is read, not edited.
  wo.scrolloff = 0
  wo.wrap = true
  wo.linebreak = true
  wo.list = false
  wo.fillchars = "fold: ,eob: "
  wo.winhighlight = "Folded:EunoeFolded,WinBar:EunoeWinBar,WinBarNC:EunoeWinBar"
end

--- Jump to the next (`dir` = 1) or previous (-1) turn, or with a count that
--- many turns.
---@param buf integer
---@param dir 1|-1
function M.jump(buf, dir)
  local st = M.state[buf]
  local row = vim.api.nvim_win_get_cursor(0)[1]
  -- The first lines of the turns on that side, the nearest one first.
  local targets, last_turn = {}, nil
  for _, m in ipairs(st and st.rendered.messages or {}) do
    if m.turn ~= last_turn and (m.line - row) * dir > 0 then
      table.insert(targets, dir > 0 and #targets + 1 or 1, m.line)
    end
    last_turn = m.turn
  end
  local target = targets[math.min(vim.v.count1, #targets)]
  if target then
    vim.cmd("normal! m'")
    vim.api.nvim_win_set_cursor(0, { target, 0 })
  end
end

--- The text of a selection, from the original turn text: lines split by
--- `view.wrap` are joined back, continuation indents left out. Lines outside
--- messages (headings, blank separators) are skipped; selected parts of
--- different messages become separate paragraphs.
---@param rendered eunoe.Rendered
---@param get_line fun(lnum: integer): string
---@param l1 integer First line (1-based).
---@param c1 integer First byte column (1-based); 1 for a linewise selection.
---@param l2 integer Last line.
---@param c2 integer Last byte column, inclusive; math.huge for linewise.
---@return string
function M.selected_text(rendered, get_line, l1, c1, l2, c2)
  local ranges = {}
  for l = l1, l2 do
    local info = rendered.info[l]
    if info then
      local line = get_line(l)
      local s = math.max(l == l1 and c1 or 1, info.skip + 1)
      local e = math.min(l == l2 and c2 or #line, #line)
      local last = ranges[#ranges]
      if last and last.message == info.message and last.src == info.src then
        if e >= s then
          last.e = e + info.delta
        end
      else
        ranges[#ranges + 1] = { message = info.message, src = info.src, s = s + info.delta, e = e + info.delta }
      end
    end
  end
  local paragraphs, cur, message = {}, nil, nil
  for _, r in ipairs(ranges) do
    if r.message ~= message then
      cur, message = {}, r.message
      paragraphs[#paragraphs + 1] = cur
    end
    local src = rendered.messages[r.message].source[r.src]
    cur[#cur + 1] = r.e >= r.s and src:sub(r.s, r.e) or ""
  end
  local texts = vim.tbl_map(function(p)
    return vim.trim(table.concat(p, "\n"))
  end, paragraphs)
  texts = vim.tbl_filter(function(t)
    return t ~= ""
  end, texts)
  return table.concat(texts, "\n\n")
end

--- The window to quote into: the one eunoe was opened from, else the
--- previous window, else any other window in the tab page.
---@return integer?
local function quote_target(st, eunoe_win)
  local candidates = { st.prev_win, vim.fn.win_getid(vim.fn.winnr("#")) }
  vim.list_extend(candidates, vim.api.nvim_tabpage_list_wins(0))
  for _, win in ipairs(candidates) do
    if win and win ~= 0 and win ~= eunoe_win and vim.api.nvim_win_is_valid(win) then
      local buf = vim.api.nvim_win_get_buf(win)
      if not M.state[buf] and vim.api.nvim_win_get_config(win).relative == "" then
        return win
      end
    end
  end
end

--- Insert `text` as a `>` blockquote at the cursor line of `win`, and
--- move there with the cursor on a blank line right after the quote, ready
--- for a comment. On a line with text, the quote goes below it; a blank
--- cursor line is replaced. Blank lines separate the quote from text
--- above and below.
---@param win integer
---@param text string
function M.insert_quote(win, text)
  local buf = vim.api.nvim_win_get_buf(win)
  if not vim.bo[buf].modifiable then
    return vim.notify("eunoe: the target buffer isn't modifiable", vim.log.levels.WARN)
  end
  local function line(r) -- 1-based; nil outside the buffer
    if r < 1 then
      return nil
    end
    return vim.api.nvim_buf_get_lines(buf, r - 1, r, false)[1]
  end
  local row = vim.api.nvim_win_get_cursor(win)[1]
  -- Replace rows (from, to] (0-based start, exclusive end in API terms).
  local from, to
  if (line(row) or ""):find("%S") then
    from, to = row, row
  else
    from, to = row - 1, row
  end
  local above, below = line(from), line(to + 1)

  local insert = {}
  if above and above:find("%S") then
    insert[#insert + 1] = ""
  end
  for _, l in ipairs(vim.split(text, "\n", { plain = true })) do
    insert[#insert + 1] = l == "" and ">" or "> " .. l
  end
  insert[#insert + 1] = "" -- the cursor goes here
  local cursor = from + #insert
  if below and below:find("%S") then
    insert[#insert + 1] = ""
  end

  vim.api.nvim_buf_set_lines(buf, from, to, false, insert)
  vim.api.nvim_set_current_win(win)
  vim.api.nvim_win_set_cursor(win, { cursor, 0 })
end

--- Quote the Visual selection of the eunoe buffer into the prompt window.
function M.quote_visual()
  local buf = vim.api.nvim_get_current_buf()
  local st = M.state[buf]
  local mode = vim.fn.mode()
  local v, c = vim.fn.getpos("v"), vim.fn.getpos(".")
  vim.api.nvim_feedkeys(vim.keycode("<Esc>"), "nx", false)
  if not st then
    return vim.notify("eunoe: quoting works in the eunoe split", vim.log.levels.WARN)
  end
  local p1, p2 = v, c
  if p1[2] > p2[2] or (p1[2] == p2[2] and p1[3] > p2[3]) then
    p1, p2 = p2, p1
  end
  local l1, c1, l2, c2 = p1[2], p1[3], p2[2], p2[3]
  local function get_line(l)
    return vim.api.nvim_buf_get_lines(buf, l - 1, l, false)[1] or ""
  end
  if mode == "v" then
    -- Include the whole last character (multibyte).
    local last = get_line(l2)
    if c2 <= #last then
      c2 = c2 + vim.str_utf_end(last, c2)
    end
  else
    c1, c2 = 1, math.huge
  end
  local text = M.selected_text(st.rendered, get_line, l1, c1, l2, c2)
  if text == "" then
    return vim.notify("eunoe: nothing to quote in the selection", vim.log.levels.WARN)
  end
  local target = quote_target(st, vim.api.nvim_get_current_win())
  if not target then
    return vim.notify("eunoe: no window to quote into", vim.log.levels.WARN)
  end
  M.insert_quote(target, text)
end

---@param keys table<string, string|false>
local function set_keymaps(buf, handlers, keys)
  local function map(mode, name, rhs, desc)
    local lhs = keys[name]
    if lhs then
      vim.keymap.set(mode, lhs, rhs, { buffer = buf, nowait = true, silent = true, desc = desc })
    end
  end
  map("n", "close", handlers.close, "eunoe: close")
  map("n", "next_turn", function()
    M.jump(buf, 1)
  end, "eunoe: next turn")
  map("n", "prev_turn", function()
    M.jump(buf, -1)
  end, "eunoe: previous turn")
  map("n", "reload", handlers.reload, "eunoe: reload")
  -- Mode keys set their mode; the current mode's key does nothing.
  map("n", "oneline", function()
    M.set_mode(vim.api.nvim_get_current_win(), "oneline")
  end, "eunoe: one line per message")
  map("n", "compact", function()
    M.set_mode(vim.api.nvim_get_current_win(), "compact")
  end, "eunoe: a few lines per message")
  map("n", "expanded", function()
    M.set_mode(vim.api.nvim_get_current_win(), "expanded")
  end, "eunoe: everything open")
  map("n", "cycle", function()
    M.cycle_mode()
  end, "eunoe: next mode")
  map("n", "zoom", function()
    M.toggle_zoom()
  end, "eunoe: zoom the split, and back")
  map("n", "layout", function()
    M.toggle_layout()
  end, "eunoe: switch the layout, top or right")
  map("n", "help", M.help, "eunoe: keys in :help")
  -- zR and zM are the expanded and one-line modes. zr and zm step the fold
  -- level: run them as usual, then follow the level with the mode.
  for z, name in pairs({ zR = "expanded", zM = "oneline" }) do
    vim.keymap.set("n", z, function()
      M.apply_mode(vim.api.nvim_get_current_win(), name)
      M.update_status(buf)
    end, { buffer = buf, silent = true, desc = "eunoe: " .. z .. " (and refresh the status)" })
  end
  for _, z in ipairs({ "zr", "zm" }) do
    vim.keymap.set("n", z, function()
      vim.cmd("normal! " .. (vim.v.count > 0 and vim.v.count or "") .. z)
      local win = vim.api.nvim_get_current_win()
      local name = M.mode_of(vim.wo[win].foldlevel)
      if name ~= M.mode(win) then
        M.apply_mode(win, name)
      end
      M.update_status(buf)
    end, { buffer = buf, silent = true, desc = "eunoe: " .. z .. " (and refresh the status)" })
  end
  map("x", "quote", M.quote_visual, "eunoe: quote into the prompt")
end

--- Open the split at its end: the end of the newest message is at the bottom
--- of the window, also when the message is taller than the window. The
--- cursor goes to its heading when that is on screen, else to the top line.
---@param win integer
---@param st table
local function place_cursor(win, st)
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
local function save_view(win, st)
  return vim.api.nvim_win_call(win, function()
    local view = vim.fn.winsaveview()
    local open = {}
    for i, m in ipairs(st.rendered.messages) do
      -- -1: open. Inside a closed message fold it can't be told; it stays
      -- as the mode makes it.
      open[i] = m.fold and vim.fn.foldclosed(m.fold) == -1
    end
    return {
      cursor = anchor(st.rendered, view.lnum, view.col),
      top = anchor(st.rendered, view.topline),
      open = open,
    }
  end)
end

local function restore_view(win, st, saved)
  vim.api.nvim_win_call(win, function()
    for i, m in ipairs(st.rendered.messages) do
      if m.fold and saved.open[i] then
        vim.cmd(("silent! %dfoldopen"):format(m.fold))
      end
    end
    local lnum, col = resolve(st.rendered, saved.cursor)
    vim.api.nvim_win_set_cursor(win, { lnum, col })
    vim.fn.winrestview({ topline = math.min((resolve(st.rendered, saved.top)), lnum) })
  end)
  -- A taller or wider rendering leaves the same top line with rows to fill.
  fill(win)
end

--- The wrap and box widths for the window, its layout and its mode.
---@return integer|false wrap, integer box_width
local function widths(win, st)
  local width, wrap = layout.text_width(win, st.left), st.layouts[st.layout].wrap
  return layout.wrap_width(width, wrap, st.mode == "compact"), layout.box_width(width, wrap, st.widest or 0)
end

--- Render the conversation for the window's width and the mode, and draw it:
--- text, boxes and folds.
---@param win integer
local function draw(win)
  local buf = vim.api.nvim_win_get_buf(win)
  local st = M.state[buf]
  st.wrap = widths(win, st)
  local rendered = render.render(st.turns, {
    -- Only compact mode cuts text into folds.
    truncate = st.mode == "compact" and st.truncate or false,
    total = st.total,
    wrap = st.wrap,
    agent = st.agent,
    heading = st.heading,
    icons = { prompt = st.speakers.prompt.icon, reply = st.speakers.reply.icon },
  })
  st.rendered = rendered
  st.widest = 0
  for lnum in pairs(rendered.info) do
    local l = rendered.lines[lnum]
    if #l > st.widest or l:find("\t", 1, true) then
      st.widest = math.max(st.widest, text.width(l))
    end
  end
  st.box_width = select(2, widths(win, st))

  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, rendered.lines)
  vim.bo[buf].modifiable = false
  vim.bo[buf].modified = false
  M.decorate(buf, rendered, st.speakers, { style = st.style, width = st.box_width })
  apply_folds(win, st)
end

--- Draw the same conversation again, after its width or mode changed,
--- keeping the view.
---@param win integer
local function redraw(win)
  local st = M.state[vim.api.nvim_win_get_buf(win)]
  local saved = save_view(win, st)
  draw(win)
  restore_view(win, st, saved)
end

--- Draw again when the wrap or the box width changes with the window's
--- width, and leave no empty rows under the end.
---@param win integer
local function refit(win)
  local st = M.state[vim.api.nvim_win_get_buf(win)]
  local wrap, box_width = widths(win, st)
  if wrap ~= st.wrap or box_width ~= st.box_width then
    redraw(win)
  end
  fill(win)
end

--- Make `name` the mode of the eunoe window, without moving the cursor.
--- Compact mode renders differently (cut lines, wrapped at the window's
--- width), so entering or leaving it draws the split again.
---@param win integer
---@param name "oneline"|"compact"|"expanded"
function M.apply_mode(win, name)
  local st = M.state[vim.api.nvim_win_get_buf(win)]
  M.kept_mode = name
  if not st then
    return
  end
  local was = st.mode
  st.mode = name
  if (name == "compact") ~= (was == "compact") then
    redraw(win)
  else
    M.set_level(win, name)
  end
end

--- Switch the eunoe window to a mode; nothing happens when it's on already.
--- The cursor stays on its message: one-line mode fills the window, the
--- other modes put the message at the top.
---@param win integer
---@param name "oneline"|"compact"|"expanded"
function M.set_mode(win, name)
  if M.mode(win) == name then
    return
  end
  M.apply_mode(win, name)
  if name == "oneline" then
    fill(win)
  else
    vim.api.nvim_win_call(win, function()
      vim.cmd("normal! zt")
    end)
  end
  M.update_status(vim.api.nvim_win_get_buf(win))
end

--- The next mode: one-line → compact → expanded → one-line.
---@param win integer?
function M.cycle_mode(win)
  win = win or vim.api.nvim_get_current_win()
  local cur = M.mode(win)
  for i, name in ipairs(M.MODE_ORDER) do
    if name == cur then
      return M.set_mode(win, M.MODE_ORDER[i % #M.MODE_ORDER + 1])
    end
  end
end

--- After windows were resized (`WinResized`): draw eunoe windows again
--- whose wrap or box width changes. A zoomed window resized by hand
--- is no longer zoomed.
---@param wins integer[]
function M.on_resized(wins)
  for _, win in ipairs(wins) do
    if vim.api.nvim_win_is_valid(win) then
      local buf = vim.api.nvim_win_get_buf(win)
      local st = M.state[buf]
      if st then
        if st.zoomed and layout.size(win, st.layout) ~= st.zoomed then
          st.zoomed = false
          M.update_status(buf)
        end
        refit(win)
      end
    end
  end
end

local resize_set = false

function M.setup_resize()
  if resize_set then
    return
  end
  resize_set = true
  vim.api.nvim_create_autocmd("WinResized", {
    group = vim.api.nvim_create_augroup("eunoe.resize", { clear = true }),
    callback = function()
      M.on_resized(vim.v.event.windows or {})
    end,
  })
end

--- Set by `eunoe.zoom()` to open the split zoomed.
M.zoom_next = nil

--- Zoom the eunoe window to its layout's `zoom` (for long code lines), or
--- back to the size it had before.
---@param win integer?
function M.toggle_zoom(win)
  win = win or M.current()
  local st = win and M.state[vim.api.nvim_win_get_buf(win)]
  if not st then
    return
  end
  if st.zoomed then
    st.zoomed = false
    layout.set_size(win, st.layout, st.normal_size)
  else
    st.normal_size = layout.size(win, st.layout)
    layout.set_size(win, st.layout, layout.zoomed_size(st.layout, st.layouts[st.layout]))
    -- The zoomed size (it may be less than asked for, on a small screen).
    st.zoomed = layout.size(win, st.layout)
  end
  -- WinResized comes later; render now, so the window is right at once.
  refit(win)
  M.update_status(vim.api.nvim_win_get_buf(win))
end

--- `:help eunoe-keys`.
function M.help()
  local ok = pcall(vim.cmd.help, "eunoe-keys")
  if not ok then
    vim.notify("eunoe: no help for eunoe-keys (run :helptags ALL)", vim.log.levels.WARN)
  end
end

--- The hints, in order; the ones that don't fit are left out from the
--- end. `help` goes at the right end and always stays.
M.HINTS = {
  {
    keys = { "oneline" },
    mode = "oneline",
    text = "one-line",
    on = function(st, win)
      return M.mode(win) == "oneline"
    end,
  },
  {
    keys = { "compact" },
    mode = "compact",
    text = "compact",
    on = function(st, win)
      return M.mode(win) == "compact"
    end,
  },
  {
    keys = { "expanded" },
    mode = "expanded",
    text = "expanded",
    on = function(st, win)
      return M.mode(win) == "expanded"
    end,
  },
  {
    keys = { "zoom" },
    text = "zoom",
    on = function(st)
      return st.zoomed ~= false
    end,
  },
  { keys = { "next_turn", "prev_turn" }, text = "turns" },
  { keys = { "quote" }, text = "quote" },
  { keys = { "cycle" }, text = "next mode" },
  { keys = { "close" }, text = "close" },
  { keys = { "reload" }, text = "reload" },
}

local function esc(text)
  return (text:gsub("%%", "%%%%"))
end

--- The hint items of a window: `{ key, text, on, default }`, keys from the
--- config. `layout` shows the layout in brackets, e.g. "layout[top]"; `help`
--- goes at the right end.
---@return { key: string, text: string, on: boolean, default: boolean }[] items, table? layout, { key: string, text: string }? help
function M.hint_items(st, win)
  local items = {}
  for _, hint in ipairs(M.HINTS) do
    local ks = {}
    for _, name in ipairs(hint.keys) do
      if st.keys[name] then
        ks[#ks + 1] = st.keys[name]
      end
    end
    if #ks > 0 then
      items[#items + 1] = {
        key = table.concat(ks, " "),
        text = hint.text,
        on = hint.on and hint.on(st, win) or false,
        -- The mode `view.mode` opens in: its label is underlined.
        default = hint.mode ~= nil and hint.mode == require("eunoe.config").options.view.mode,
      }
    end
  end
  local layout = st.keys.layout and { key = st.keys.layout, text = "layout[" .. st.layout .. "]", on = false } or nil
  return items, layout, st.keys.help and { key = st.keys.help, text = "help", on = false } or nil
end

--- 'winbar' of the eunoe window: key hints, the current mode and zoom
--- highlighted. At the right end: the layout, then `help`.
---@return string
function M.winbar()
  local win = vim.g.statusline_winid
  local st = M.state[vim.api.nvim_win_get_buf(win)]
  if not st then
    return ""
  end
  local items, layout, help = M.hint_items(st, win)
  local room = vim.api.nvim_win_get_width(win) - 1
  local function w(item)
    return text.width(item.key) + 1 + text.width(item.text)
  end
  if help then
    room = room - w(help) - 2
  end
  local function piece(item)
    local key_hl, text_hl = "EunoeHintKey", "EunoeHint"
    if item.default then
      text_hl = "EunoeHintDefault"
    end
    if item.on then
      key_hl, text_hl = "EunoeHintOn", "EunoeHintOn"
    end
    return ("%%#%s#%s %%#%s#%s"):format(key_hl, esc(item.key), text_hl, esc(item.text))
  end
  local parts = {}
  for _, item in ipairs(items) do
    local need = w(item) + (#parts > 0 and 2 or 0)
    if need > room then
      break
    end
    room = room - need
    parts[#parts + 1] = piece(item)
  end
  local bar = " " .. table.concat(parts, "%#EunoeHint#  ")
  -- The layout is the first to go: it only shows when the hints fit too.
  local right = {}
  if layout and room >= w(layout) + (help and 2 or 0) then
    right[#right + 1] = piece(layout)
  end
  if help then
    right[#right + 1] = piece(help) .. " "
  end
  if #right > 0 then
    bar = bar .. "%=" .. table.concat(right, "%#EunoeHint#  ")
  end
  return bar .. "%*"
end

--- Open a window for the conversation in its layout, unfocused, in place of
--- its window `old`; the focus moves along. Draw after this: closing `old`
--- can still change the new window's size.
---@param buf integer
---@param old integer?
---@param zoomed boolean?
---@return integer win
local function open_window(buf, old, zoomed)
  local st = M.state[buf]
  local opts = st.layouts[st.layout]
  st.normal_size = layout.normal_size(st.layout, opts, st.left)
  local win = layout.open(buf, st.layout, zoomed and layout.zoomed_size(st.layout, opts) or st.normal_size)
  st.zoomed = zoomed and layout.size(win, st.layout) or false
  set_win_options(win, st)
  if old then
    local was_current = vim.api.nvim_get_current_win() == old
    vim.api.nvim_win_close(old, true)
    if was_current then
      vim.api.nvim_set_current_win(win)
    end
  end
  return win
end

--- Switch the split to the layout `name`: it opens again in that layout,
--- keeping its place, mode and folds.
---@param win integer
---@param name "top"|"right"
function M.set_layout(win, name)
  local buf = vim.api.nvim_win_get_buf(win)
  local st = M.state[buf]
  if not st or st.layout == name then
    return
  end
  local saved = save_view(win, st)
  st.layout, M.layout = name, name
  local new = open_window(buf, win)
  draw(new)
  restore_view(new, st, saved)
  M.update_status(buf)
end

--- `gl`: the split to the other layout, `top` or `right`.
---@param win integer?
function M.toggle_layout(win)
  win = win or M.current()
  local st = win and M.state[vim.api.nvim_win_get_buf(win)]
  if not st then
    return
  end
  M.set_layout(win, st.layout == "top" and "right" or "top")
end

--- The buffer of a conversation: Markdown, read-only, wiped with its window.
---@param handlers table
---@param keys table<string, string|false>
---@return integer buf
local function create_buffer(handlers, keys)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = "markdown"
  vim.api.nvim_create_autocmd("BufWipeout", {
    buffer = buf,
    callback = function()
      M.state[buf] = nil
    end,
  })
  vim.api.nvim_create_autocmd("CursorMoved", {
    buffer = buf,
    callback = function()
      M.update_status(buf)
    end,
  })
  set_keymaps(buf, handlers, keys)
  return buf
end

--- Show a conversation as it was just read: open the split, or put it in
--- the one that's open. Everything that only changes how it looks (mode,
--- size, layout) draws it again without coming here.
---@param turns eunoe.Turn[]
---@param opts { auto_close: boolean?, style: "box"|"bar"?, session: { reader: string, id: string, label: string? }?, mode: string?, name: string, total: integer?, truncate: table|false, layouts: table?, layout: string?, hints: boolean?, focus: boolean, handlers: table, keys: table?, agent: string?, speakers: { prompt: eunoe.Speaker, reply: eunoe.Speaker }?, bar: string|false?, heading: eunoe.HeadingOpts? }
---@return integer win, integer buf
function M.show(turns, opts)
  local config = require("eunoe.config")
  local win, buf = M.current()
  local old = buf and M.state[buf]
  local style = opts.style == "bar" and "bar" or "box"
  local bar = type(opts.bar) == "string" and opts.bar ~= "" and opts.bar or nil
  -- The mode and the layout are kept across reloads and closing; the
  -- options are for the first time.
  M.kept_mode = M.kept_mode or opts.mode or config.options.view.mode
  M.layout = opts.layout or M.layout or config.options.view.layout
  buf = buf or create_buffer(opts.handlers, opts.keys or config.defaults.keys)
  pcall(vim.api.nvim_buf_set_name, buf, opts.name)
  require("eunoe.highlight").setup()

  local st = {
    -- The conversation.
    turns = turns,
    total = math.max(opts.total or 0, #turns),
    session = opts.session,
    loaded = os.time(),
    agent = opts.agent,
    names = { prompt = "You", reply = opts.agent or "Agent" },
    speakers = opts.speakers or { prompt = { hl = "EunoeUser" }, reply = { hl = "EunoeAgent" } },
    -- The options.
    heading = opts.heading,
    truncate = opts.truncate,
    open_latest = opts.truncate and opts.truncate.open_latest,
    style = style,
    bar = bar,
    -- Columns of the left column: the box's side, or the bar (unless it's
    -- off).
    left = (style == "box" or bar) and 2 or 0,
    layouts = opts.layouts or config.options.view,
    keys = opts.keys or config.defaults.keys,
    hints = opts.hints ~= false,
    -- The window: how it looks now, and the one eunoe was opened from (for
    -- quoting).
    mode = M.kept_mode,
    layout = M.layout,
    zoomed = old and old.zoomed or false,
    normal_size = old and old.normal_size,
    prev_win = old and old.prev_win or vim.api.nvim_get_current_win(),
  }
  M.state[buf] = st

  -- `eunoe.zoom()` with the split closed: open it zoomed.
  local zoomed = M.zoom_next
  M.zoom_next = nil
  if not win or old.layout ~= st.layout then
    win = open_window(buf, win, not win and zoomed)
  end
  draw(win)
  place_cursor(win, st)
  M.setup_resize()
  if opts.focus then
    vim.api.nvim_set_current_win(win)
  end
  M.auto_close = opts.auto_close ~= false
  M.setup_auto_close()
  M.update_status(buf)
  return win, buf
end

--- Quit Neovim (or the tab page) when only eunoe windows would be left:
--- `:wq` in the `Ctrl+G` editor must end the editor, which the agent
--- waits for. Only quitting counts (`:q`, `:wq`, `:x`, `ZZ`, `:q!`, via
--- `QuitPre`), not `:close` or `:only`, and only in a non-eunoe window.
M.auto_close = true

-- Replaced in tests: what runs when the last window to keep is eunoe's.
function M._quit()
  -- No bang: unsaved hidden buffers still stop it, as for any `:q`.
  pcall(vim.cmd, "quit")
end

--- After a window was quit: if the current tab page has only eunoe
--- windows left (floating ones aside), close them, or quit Neovim when it
--- is the last tab page.
function M.close_if_alone()
  local wins = vim.tbl_filter(function(w)
    return vim.api.nvim_win_get_config(w).relative == ""
  end, vim.api.nvim_tabpage_list_wins(0))
  if #wins == 0 then
    return
  end
  for _, w in ipairs(wins) do
    if not M.state[vim.api.nvim_win_get_buf(w)] then
      return
    end
  end
  if #vim.api.nvim_list_tabpages() > 1 then
    vim.cmd("tabclose")
  else
    vim.api.nvim_set_current_win(wins[1])
    M._quit()
  end
end

local auto_close_set = false

function M.setup_auto_close()
  if auto_close_set then
    return
  end
  auto_close_set = true
  local group = vim.api.nvim_create_augroup("eunoe.auto_close", { clear = true })
  local quitting = false
  vim.api.nvim_create_autocmd("QuitPre", {
    group = group,
    callback = function()
      quitting = M.auto_close and not M.state[vim.api.nvim_get_current_buf()]
      -- A quit that fails (unsaved changes) closes no window: forget it.
      vim.schedule(function()
        quitting = false
      end)
    end,
  })
  vim.api.nvim_create_autocmd("WinClosed", {
    group = group,
    callback = function()
      if quitting then
        quitting = false
        vim.schedule(M.close_if_alone)
      end
    end,
  })
end

--- Close the eunoe split in the current tab page and return to the window
--- it was opened from.
function M.close()
  local win, buf = M.current()
  if not win then
    return
  end
  local prev = M.state[buf] and M.state[buf].prev_win
  if #vim.api.nvim_tabpage_list_wins(0) == 1 then
    vim.cmd("enew")
  else
    vim.api.nvim_win_close(win, true)
  end
  if prev and vim.api.nvim_win_is_valid(prev) then
    vim.api.nvim_set_current_win(prev)
  end
end

return M
