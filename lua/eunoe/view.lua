--- The conversation buffer: rendering turns into Markdown with truncation
--- folds, and the split that shows it.
local M = {}

---@class eunoe.Fold
---@field first integer First folded line (1-based).
---@field last integer Last folded line.
---@field lines integer Lines hidden in the fold.
---@field latest boolean? Part of the newest reply.
---@field section integer Index into `sections`.

---@class eunoe.Heading
---@field line integer 1-based line of the heading.
---@field turn integer Turn number.
---@field role "prompt"|"reply"
---@field icon_col integer? 0-based byte column of the speaker's icon (virtual text).
---@field icon_text string? The icon's virtual text, with its space.
---@field last integer Last line of the message fold (the blank line after the message included).
---@field section integer Index into `sections`.
---@field time string? ISO timestamp shown on the heading (the prompt's, or the reply's without a prompt).

---@class eunoe.Rendered
---@field lines string[]
---@field folds eunoe.Fold[]
---@field headings eunoe.Heading[]
---@field sections { turn: integer, role: "prompt"|"reply", first: integer, last: integer, text: string, lines: string[] }[]
---@field line_info table<integer, { section: integer, src: integer, skip: integer, delta: integer }> Rendered line → where its text comes from.

local function is_fence(line)
  return line:match("^%s*```") or line:match("^%s*~~~")
end

--- Where to cut `lines` so that `limit` lines stay visible: the number of
--- lines to keep, or nil when nothing should be folded. A fenced code block
--- that the cut would split moves the cut before its fence, when there's
--- text before the fence; a message that starts with the fence shows the
--- first `limit` lines of it instead.
---@param lines string[]
---@param limit integer
---@return integer?
function M.cut(lines, limit)
  if #lines <= limit then
    return nil
  end
  local keep = limit
  local in_fence, fence_start = false, nil
  for i = 1, limit do
    if is_fence(lines[i]) then
      in_fence = not in_fence
      fence_start = in_fence and i or nil
    end
  end
  if in_fence then
    for j = 1, fence_start - 1 do
      if lines[j]:find("%S") then
        keep = fence_start - 1
        break
      end
    end
  end
  -- Nothing (or only blank lines) left to fold.
  for j = keep + 1, #lines do
    if lines[j]:find("%S") then
      return keep
    end
  end
  return nil
end

local width_of = vim.fn.strdisplaywidth

---@class eunoe.Piece
---@field text string The rendered line.
---@field skip integer Leading bytes that aren't source text (a continuation's indent).
---@field delta integer Source byte = rendered byte + delta, for bytes after `skip`.

--- Break one line at spaces so no part is wider than `width`, keeping
--- Markdown structure: continuation lines of a list item are indented
--- under its text, quoted lines repeat their `>` prefix. A word wider than
--- `width` (a URL, say) stays whole. The spacing between words is kept, so
--- every piece maps back to a byte range of the original line.
---@param line string
---@param width integer
---@return eunoe.Piece[]
local function wrap_line(line, width)
  if width_of(line) <= width then
    return { { text = line, skip = 0, delta = 0 } }
  end
  local quote = line:match("^%s*>[>%s]*") or ""
  local rest = line:sub(#quote + 1)
  local marker = rest:match("^%s*[-*+]%s+") or rest:match("^%s*%d+[.)]%s+") or rest:match("^%s*")
  local head = #quote + #marker -- bytes of the first piece's prefix
  local cont = quote .. string.rep(" ", width_of(marker))

  local words = {}
  for ws, we in line:sub(head + 1):gmatch("()%S+()") do
    words[#words + 1] = { head + ws, head + we - 1 }
  end
  if #words == 0 then
    return { { text = line, skip = 0, delta = 0 } }
  end

  local pieces = {}
  local first_word = 1
  local function piece_width(from, to)
    local prefix_width = #pieces == 0 and width_of(line:sub(1, head)) or width_of(cont)
    return prefix_width + width_of(line:sub(words[from][1], words[to][2]))
  end
  local function emit(from, to)
    local ws, we = words[from][1], words[to][2]
    if #pieces == 0 then
      pieces[1] = { text = line:sub(1, we), skip = 0, delta = 0 }
    else
      pieces[#pieces + 1] = { text = cont .. line:sub(ws, we), skip = #cont, delta = ws - #cont - 1 }
    end
  end
  for i = 2, #words do
    if piece_width(first_word, i) > width then
      emit(first_word, i - 1)
      first_word = i
    end
  end
  emit(first_word, #words)
  return pieces
end

--- Break the lines of a section longer than `width` into several lines,
--- leaving fenced code blocks and table rows alone.
---@param lines string[]
---@param width integer|false|nil No wrapping when false or nil.
---@return string[] lines
---@return { src: integer, skip: integer, delta: integer }[] info Per output line: its source line and offsets.
function M.wrap(lines, width)
  local out, info, in_fence = {}, {}, false
  local function keep(i, line)
    out[#out + 1] = line
    info[#info + 1] = { src = i, skip = 0, delta = 0 }
  end
  for i, line in ipairs(lines) do
    if is_fence(line) then
      in_fence = not in_fence
      keep(i, line)
    elseif not width or in_fence or line:match("^%s*|") then
      keep(i, line)
    else
      for _, p in ipairs(wrap_line(line, width)) do
        out[#out + 1] = p.text
        info[#info + 1] = { src = i, skip = p.skip, delta = p.delta }
      end
    end
  end
  return out, info
end

---@class eunoe.HeadingOpts
---@field number boolean|string? The turn number, or a format with `{n}` and `{total}` (default "#{n}/{total}").
---@field separator boolean? `·` after the number (default true).
---@field names boolean? The speaker's name (default true).
---@field time boolean? The time, right-aligned (default true).
---@field pad boolean? Pad numbers and names in one-line mode, so messages line up (default true).

--- The turn number as shown: `h.number` is a format string with `{n}`
--- and `{total}`; true or nothing is "{n}".
---@param n integer
---@param total integer
---@param fmt boolean|string?
---@return string
function M.number_text(n, total, fmt)
  if type(fmt) ~= "string" then
    fmt = "{n}"
  end
  local text = fmt:gsub("{n}", function()
    return tostring(n)
  end)
  return (text:gsub("{total}", function()
    return tostring(total)
  end))
end

--- The pieces of a heading, in order: number, separator, icon, name.
--- Missing ones are left out; the separator only stands between the
--- number and something after it.
---@param n integer
---@param name string?
---@param icon string|false?
---@param h eunoe.HeadingOpts
---@param pad { number: integer?, name: integer? }? Widths to pad to.
---@param total integer? Turns in the session (default: `n`).
---@return { text: string, icon: boolean? }[]
function M.heading_pieces(n, name, icon, h, pad, total)
  pad = pad or {}
  local pieces = {}
  if h.number ~= false then
    local num = M.number_text(n, total or n, h.number)
    pieces[1] = { text = string.rep(" ", (pad.number or 0) - width_of(num)) .. num }
  end
  local has_icon = type(icon) == "string" and icon ~= ""
  local has_name = h.names ~= false and type(name) == "string" and name ~= ""
  if h.separator ~= false and #pieces > 0 and (has_icon or has_name) then
    pieces[#pieces + 1] = { text = "·" }
  end
  if has_icon then
    pieces[#pieces + 1] = { text = icon, icon = true }
  end
  if has_name then
    pieces[#pieces + 1] = { text = name .. string.rep(" ", (pad.name or 0) - width_of(name)) }
  end
  return pieces
end

--- A heading's buffer line, without the icon, which is drawn as virtual
--- text: where it goes and its text (with the space that separates it).
---@param total integer? Turns in the session (default: `n`).
---@return string line, integer? icon_col, string? icon_text
function M.heading_line(n, name, icon, h, total)
  local before, after, icon_piece = {}, {}, nil
  for _, p in ipairs(M.heading_pieces(n, name, icon, h, nil, total)) do
    if p.icon then
      icon_piece = p.text
    elseif icon_piece then
      after[#after + 1] = p.text
    else
      before[#before + 1] = p.text
    end
  end
  local head, tail = table.concat(before, " "), table.concat(after, " ")
  local line = head .. ((head ~= "" and tail ~= "") and " " or "") .. tail
  if not icon_piece then
    return line
  end
  if tail ~= "" then
    return line, #line - #tail, icon_piece .. " "
  end
  return line, #line, (line ~= "" and " " or "") .. icon_piece
end

--- Whether a message's first line would merge with the heading line
--- above it into other Markdown: `---`/`===` would make the heading a
--- setext heading, indented code and ordered lists not starting at 1
--- would continue its paragraph. Those messages get a blank line after
--- the heading.
---@param first string?
---@return boolean
local function merges(first)
  if not first then
    return false
  end
  return first:match("^ ? ? ?%-+%s*$") ~= nil
    or first:match("^ ? ? ?=+%s*$") ~= nil
    or first:match("^    ") ~= nil
    or first:match("^\t") ~= nil
    or (first:match("^ ? ? ?(%d+)[.)]%s") or "1") ~= "1"
end

--- Render turns into lines, with folds for long sections.
---@param turns eunoe.Turn[]
---@param opts { truncate: table|false|nil, total: integer?, wrap: integer|false|nil, agent: string?, heading: eunoe.HeadingOpts?, icons: { prompt: string|false?, reply: string|false? }? }
---@return eunoe.Rendered
function M.render(turns, opts)
  local hopts = opts.heading or {}
  local icons = opts.icons or {}
  local names = { prompt = "You", reply = opts.agent or "Agent" }
  local total = math.max(opts.total or 0, #turns)
  for _, turn in ipairs(turns) do
    total = math.max(total, turn.n)
  end
  local out = { lines = {}, folds = {}, headings = {}, sections = {}, line_info = {}, names = names, total = total }
  local lines = out.lines
  local trunc = opts.truncate
  local function add(l)
    lines[#lines + 1] = l
  end
  local function section(turn, role, text, latest, time)
    local line, icon_col, icon_text = M.heading_line(turn.n, names[role], icons[role], hopts, total)
    add(line)
    local heading =
      { line = #lines, turn = turn.n, role = role, icon_col = icon_col, icon_text = icon_text, time = time }
    out.headings[#out.headings + 1] = heading
    local source = vim.split(text, "\n", { plain = true })
    local body, info = M.wrap(source, opts.wrap)
    if merges(body[1]) then
      add("")
    end
    local first = #lines + 1
    out.sections[#out.sections + 1] =
      { turn = turn.n, role = role, first = first, last = first + #body - 1, text = text, lines = source }
    for i, l in ipairs(body) do
      add(l)
      out.line_info[#lines] = vim.tbl_extend("force", info[i], { section = #out.sections })
    end
    if trunc and trunc.lines then
      local keep = M.cut(body, trunc.lines)
      if keep then
        out.folds[#out.folds + 1] = {
          first = first + keep,
          last = first + #body - 1,
          lines = #body - keep,
          latest = latest or nil,
          section = #out.sections,
        }
      end
    end
    add("")
    heading.section = #out.sections
    heading.last = #lines
  end

  if #turns == 0 then
    add("_No conversation yet._")
    return out
  end
  if opts.total and opts.total > #turns then
    add(("_The last %d of %d turns. `:Eunoe all` shows all of them._"):format(#turns, opts.total))
    add("")
  end
  for i, turn in ipairs(turns) do
    local latest = i == #turns
    if turn.prompt then
      section(turn, "prompt", turn.prompt, false, turn.time)
    end
    local reply = turn.reply or "_(no reply)_"
    if turn.interrupted then
      reply = reply .. "\n\n_(interrupted)_"
    end
    section(turn, "reply", reply, latest, not turn.prompt and turn.time or nil)
  end
  return out
end

-- Per-buffer state: rendered data, keyed by buffer number.
M.state = {}

local function group(n)
  local s = tostring(n)
  return (s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", ""))
end

--- A message's text as one line: whitespace collapsed, code fences and
--- leading Markdown markers (`#`, `>`) left out.
---@param lines string[]
---@return string
function M.flatten(lines)
  local parts = {}
  for _, line in ipairs(lines) do
    if not is_fence(line) then
      local t = vim.trim(line):gsub("^#+%s+", ""):gsub("^>[>%s]*", "")
      if t ~= "" then
        parts[#parts + 1] = t
      end
    end
  end
  return (table.concat(parts, " "):gsub("%s+", " "))
end

--- Cut `text` to `width` display columns, with "…" when it's cut.
local function clip(text, width)
  if width_of(text) <= width then
    return text
  end
  if width < 1 then
    return ""
  end
  local n = vim.fn.strchars(text)
  -- Cut by characters until it fits; wide characters can take two columns.
  local keep = math.min(n, width - 1)
  while keep > 0 and width_of(vim.fn.strcharpart(text, 0, keep)) > width - 1 do
    keep = keep - 1
  end
  return vim.trim(vim.fn.strcharpart(text, 0, keep)) .. "…"
end

--- The closed message fold, in one-line mode: the heading with its icon
--- and color, then the start of the message.
---@param st table
---@param hd eunoe.Heading
---@param width integer Columns for the whole line.
---@return [string, string][]
function M.message_line(st, hd, width)
  local sp = st.speakers[hd.role]
  local h = st.heading or {}
  local r = st.rendered
  local pad
  if h.pad ~= false then
    pad = {
      number = width_of(M.number_text(r.total, r.total, h.number)),
      name = math.max(width_of(r.names.prompt), width_of(r.names.reply)),
    }
  end
  local pieces = vim.tbl_map(function(p)
    return p.text
  end, M.heading_pieces(hd.turn, r.names[hd.role], sp.icon, h, pad, r.total))
  local chunks, used = {}, 0
  local function push(text, hl)
    chunks[#chunks + 1] = { text, hl }
    used = used + width_of(text)
  end
  push(table.concat(pieces, " "), sp.hl)
  -- Leave room for the time, drawn right-aligned over the row.
  local clock = h.time ~= false and M.clock(hd.time)
  if clock then
    width = width - width_of(clock) - 1
  end
  local text = M.flatten(st.rendered.sections[hd.section].lines)
  if text ~= "" and width - used > 4 then
    push("  " .. clip(text, width - used - 2), "EunoeOneline")
  end
  -- Bar style draws the time right-aligned over the row; box style puts
  -- it on the border, which a closed fold hides, so it goes here.
  if clock and st.style ~= "bar" then
    push(string.rep(" ", math.max(1, width + 1 - used)), "EunoeOneline")
    push(clock, "EunoeTime")
  end
  return chunks
end

--- Fold text: a message in one-line mode, or how many lines a truncation
--- fold hides.
function M.foldtext()
  local st = M.state[vim.api.nvim_get_current_buf()]
  local start = vim.v.foldstart
  local hd = st and st.heading_at[start]
  if hd then
    local width = vim.api.nvim_win_get_width(0)
    if st.wrap then
      width = math.min(width, st.wrap)
    end
    return M.message_line(st, hd, width)
  end
  local fold = st and st.fold_at[start]
  if not fold then
    return vim.fn.foldtext()
  end
  return { { ("… %s more lines (za to expand)"):format(group(fold.lines)), "EunoeTruncated" } }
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

--- Columns of the left column: the box's side or the bar.
local LEFT_COLS = 2

--- Width of the split from `view.width`: a fraction of the editor's
--- columns (< 1), a number of columns, or nil to fit the text (`wrap`
--- plus the left column and a margin, 0.4 without `wrap`). At least 20
--- columns, and 20 are left for the other windows.
---@param spec number?
---@param wrap integer|false|nil
---@param left boolean? Whether there is a left column.
---@return integer
function M.split_width(spec, wrap, left)
  local cols = vim.o.columns
  local w
  if spec == nil then
    w = wrap and (wrap + (left and LEFT_COLS or 0) + 1) or math.floor(cols * 0.4)
  else
    w = spec < 1 and math.floor(cols * spec) or spec
  end
  return math.max(20, math.min(w, cols - 20))
end

--- Width of the zoomed split from `view.zoom`: a fraction of the editor's
--- columns (< 1) or a number of columns, leaving the other windows a
--- strip of at least 10 columns.
---@param spec number
---@return integer
function M.zoom_width(spec)
  local cols = vim.o.columns
  local w = spec < 1 and math.floor(cols * spec) or spec
  return math.max(20, math.min(w, cols - 10))
end

--- Height of the split from `view.top.height` (and of the zoomed one from
--- `view.top.zoom`): a fraction of the editor's rows (< 1) or a number of
--- rows. At least 5 rows, and 5 are left for the other windows.
---@param spec number
---@return integer
function M.split_height(spec)
  local rows = vim.o.lines
  local h = spec < 1 and math.floor(rows * spec) or spec
  return math.max(5, math.min(h, rows - 5))
end

--- The size of a new split along its layout's axis: columns for "right",
--- rows for "top".
---@param layout "top"|"right"
---@param lopts table `view.top` or `view.right`
---@param left boolean? Whether the box has a left column.
---@return integer
function M.initial_size(layout, lopts, left)
  if layout == "right" then
    return M.split_width(lopts.width, lopts.wrap, left)
  end
  return M.split_height(lopts.height or 0.4)
end

--- The size of the zoomed split along its layout's axis.
---@param layout "top"|"right"
---@param lopts table
---@return integer
function M.zoomed_size(layout, lopts)
  if layout == "right" then
    return M.zoom_width(lopts.zoom or 0.9)
  end
  return M.split_height(lopts.zoom or 0.9)
end

--- The window's size along its layout's axis: its width, or its height
--- in rows ('winbar' included).
local function axis_size(win, layout)
  if layout == "right" then
    return vim.api.nvim_win_get_width(win)
  end
  return vim.api.nvim_win_get_height(win)
end

local function set_axis_size(win, layout, n)
  if layout == "right" then
    vim.api.nvim_win_set_width(win, n)
  else
    vim.api.nvim_win_set_height(win, n)
  end
end

--- Options for opening the split in a layout: a column at the right, or a
--- band across the top.
local function open_opts(layout, size)
  if layout == "right" then
    return { split = "right", win = -1, width = size }
  end
  return { split = "above", win = -1, height = size }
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
  if st and name == "compact" and st.open_latest then
    vim.api.nvim_win_call(win, function()
      for _, f in ipairs(st.rendered.folds) do
        if f.latest then
          vim.cmd(("silent! %dfoldopen"):format(f.first))
        end
      end
    end)
  end
end

--- Scroll `win` so that its lines fill the window, with as many as fit
--- above the end of the buffer, keeping the cursor visible. Without this,
--- one-line mode at the end of the buffer shows one line and empty space.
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

--- Fill the window from the end: when the view is above the end of the
--- buffer, scroll so the end is at the bottom.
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

--- The heading of the message at a line: the last one at or above it.
---@param rendered eunoe.Rendered
---@param lnum integer
---@return eunoe.Heading?
function M.heading_at(rendered, lnum)
  local hs = rendered.headings
  local lo, hi, found = 1, #hs, nil
  while lo <= hi do
    local mid = math.floor((lo + hi) / 2)
    if hs[mid].line <= lnum then
      found, lo = hs[mid], mid + 1
    else
      hi = mid - 1
    end
  end
  return found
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
  local hd = win and M.heading_at(st.rendered, vim.api.nvim_win_get_cursor(win)[1])
  return {
    buf = buf,
    agent = session.label or session.reader or "Agent",
    reader = session.reader or "",
    session = session.id or "",
    turns = st.turns,
    total = st.total,
    mode = st.mode,
    turn = hd and hd.turn,
    role = hd and hd.role,
    speaker = hd and st.rendered.names[hd.role],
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

---- Make `name` the mode of the eunoe window, without moving the cursor.
--- Compact mode renders differently (cut lines, wrapped at the window's
--- width), so entering or leaving it renders the split again.
---@param win integer
---@param name "oneline"|"compact"|"expanded"
function M.apply_mode(win, name)
  local st = M.state[vim.api.nvim_win_get_buf(win)]
  M.kept_mode = name
  if not st then
    return
  end
  if (name == "compact") ~= (st.mode == "compact") then
    M.rerender(win)
  else
    st.mode = name
    M.set_level(win, name)
  end
end

--- Switch the eunoe window to a mode. The cursor stays on its message:
--- one-line mode fills the window, the other modes put the message at
--- the top.
---@param win integer
---@param name "oneline"|"compact"|"expanded"
function M.set_mode(win, name)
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

local function apply_folds(win, st)
  vim.api.nvim_win_call(win, function()
    vim.cmd("silent! normal! zE")
    -- Truncation folds first: an Ex range inside a closed fold would
    -- grow to the whole fold. The message folds then wrap around them.
    for _, f in ipairs(st.rendered.folds) do
      vim.cmd(("%d,%dfold"):format(f.first, f.last))
    end
    for _, hd in ipairs(st.rendered.headings) do
      vim.cmd(("%d,%dfold"):format(hd.line, hd.last))
    end
  end)
  M.set_level(win, st.mode)
end

--- Default icons: nf-md-robot for agents without their own.
M.ROBOT = "\u{f06a9}"

---@class eunoe.Speaker
---@field icon string|false? Icon before the name; false or nil for none.
---@field hl string Highlight group of the heading line.

--- Seconds since the epoch for an ISO 8601 UTC timestamp
--- (`2026-11-11T09:30:00.123Z`), or nil.
---@param iso string?
---@return integer?
function M.epoch(iso)
  local y, mo, d, hh, mm, ss = tostring(iso):match("^(%d+)-(%d+)-(%d+)T(%d+):(%d+):(%d+)")
  if not y then
    return nil
  end
  -- os.time() reads the table as local time; shift by the UTC offset at
  -- that moment.
  local t = os.time({ year = y, month = mo, day = d, hour = hh, min = mm, sec = ss, isdst = false })
  local utc = os.date("!*t", t)
  utc.isdst = false
  return t + (t - os.time(utc))
end

--- A timestamp as local time: `09:30` today, `Nov 10 09:30` before.
---@param iso string?
---@param now integer? Seconds since the epoch (for tests).
---@return string?
function M.clock(iso, now)
  local t = M.epoch(iso)
  if not t then
    return nil
  end
  if os.date("%Y-%m-%d", t) == os.date("%Y-%m-%d", now or os.time()) then
    return os.date("%H:%M", t)
  end
  return os.date("%b %d %H:%M", t)
end

---@class eunoe.Decorations
---@field style "box"|"bar"? A box around each message (default) or a bar next to it.
---@field time boolean? The time on the heading lines.
---@field width integer? Columns of the box, from the left column's end.

--- Whether line `lnum` is the blank line that separates a message from the
--- next one (the box's bottom border).
local function is_separator(rendered, hd, lnum)
  local section = rendered.sections[hd.section]
  return lnum == hd.last and section and lnum > section.last and rendered.lines[lnum] == ""
end

--- Color the headings and put the speakers' icons before their names and
--- the time at the end of the heading line. In box style, also the top
--- border's fill after the heading and the bottom border over the blank
--- line after each message; the left side is in 'statuscolumn'
--- (|M.statuscolumn()|).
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
  for i, h in ipairs(rendered.headings) do
    local sp = speakers[h.role]
    local row = h.line - 1
    local line = rendered.lines[h.line]
    local clock = deco.time ~= false and M.clock(h.time)
    if box then
      -- ╭─ <icon> 38 · You ───────── 14:04   (╭─ is in the statuscolumn)
      vim.api.nvim_buf_set_extmark(buf, ns, row, 0, {
        virt_text = { { " ", sp.hl } },
        virt_text_pos = "inline",
        priority = 199,
      })
      local used = 1 + width_of(line) + (h.icon_col and width_of(h.icon_text) or 0)
      local tail = clock and (width_of(clock) + 1) or 0
      local fill = math.max(1, width - used - tail - 1)
      -- `eol` text starts one column after the line: that's the space.
      local chunks = { { string.rep("─", fill), sp.hl } }
      if clock then
        chunks[#chunks + 1] = { " " .. clock, "EunoeTime" }
      end
      vim.api.nvim_buf_set_extmark(buf, ns, row, 0, { virt_text = chunks, virt_text_pos = "eol", priority = 200 })
      -- ╰──────  over the blank line after the message, or below the last one.
      local bottom = string.rep("─", width)
      -- The blank line after each message, the last one included, so the
      -- border is always a buffer row: `G` and the window bottom show it.
      if is_separator(rendered, h, h.last) then
        vim.api.nvim_buf_set_extmark(buf, ns, h.last - 1, 0, {
          virt_text = { { bottom, sp.hl } },
          virt_text_pos = "overlay",
          priority = 200,
        })
      end
    elseif clock then
      vim.api.nvim_buf_set_extmark(buf, ns, row, 0, {
        virt_text = { { clock, "EunoeTime" } },
        virt_text_pos = "right_align",
        priority = 200,
      })
    end
    -- Above Treesitter's colors (priority 100).
    local len = #rendered.lines[h.line]
    if len > 0 then
      vim.api.nvim_buf_set_extmark(buf, ns, row, 0, { end_col = len, hl_group = sp.hl, priority = 200 })
    end
    if h.icon_col then
      vim.api.nvim_buf_set_extmark(buf, ns, row, h.icon_col, {
        virt_text = { { h.icon_text, sp.hl } },
        virt_text_pos = "inline",
        priority = 200,
      })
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
  if not st or not st.left then
    return ""
  end
  local hd = virtnum >= 0 and M.heading_at(st.rendered, lnum)
  if not hd or lnum > hd.last then
    return "  "
  end
  local kind
  if lnum == hd.line and virtnum == 0 then
    local folded = vim.api.nvim_win_call(win, function()
      return vim.fn.foldclosed(lnum) == lnum
    end)
    kind = folded and "oneline" or "top"
  elseif is_separator(st.rendered, hd, lnum) then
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
  return text, st.speakers[hd.role].hl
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
  wo.winfixwidth = st.layout == "right"
  wo.winfixheight = st.layout == "top"
  wo.fillchars = "fold: ,eob: "
  wo.winhighlight = "Folded:EunoeFolded,WinBar:EunoeWinBar,WinBarNC:EunoeWinBar"
end

--- Jump to the next (`dir` = 1) or previous (-1) turn.
---@param buf integer
---@param dir 1|-1
function M.jump(buf, dir)
  local st = M.state[buf]
  if not st then
    return
  end
  local row = vim.api.nvim_win_get_cursor(0)[1]
  local targets, last_turn = {}, nil
  for _, h in ipairs(st.rendered.headings) do
    if h.turn ~= last_turn then
      targets[#targets + 1] = h.line
      last_turn = h.turn
    end
  end
  local count = vim.v.count1
  local pick = row
  for _ = 1, count do
    local nxt
    if dir > 0 then
      for _, l in ipairs(targets) do
        if l > pick then
          nxt = l
          break
        end
      end
    else
      for i = #targets, 1, -1 do
        if targets[i] < pick then
          nxt = targets[i]
          break
        end
      end
    end
    if not nxt then
      break
    end
    pick = nxt
  end
  if pick ~= row then
    vim.cmd("normal! m'")
    vim.api.nvim_win_set_cursor(0, { pick, 0 })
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
    local info = rendered.line_info[l]
    if info then
      local line = get_line(l)
      local s = math.max(l == l1 and c1 or 1, info.skip + 1)
      local e = math.min(l == l2 and c2 or #line, #line)
      local last = ranges[#ranges]
      if last and last.section == info.section and last.src == info.src then
        if e >= s then
          last.e = e + info.delta
        end
      else
        ranges[#ranges + 1] = { section = info.section, src = info.src, s = s + info.delta, e = e + info.delta }
      end
    end
  end
  local paragraphs, cur, section = {}, nil, nil
  for _, r in ipairs(ranges) do
    if r.section ~= section then
      cur, section = {}, r.section
      paragraphs[#paragraphs + 1] = cur
    end
    local src = rendered.sections[r.section].lines[r.src]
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

--- Put the cursor on the newest reply's heading, at the top of the
--- window. A reply shorter than the window would leave empty space below
--- it, so earlier messages fill the window above it instead, with the end
--- of the buffer at the bottom; a longer one keeps its heading at the top.
--- Open the split at its end: the end of the newest message is at the bottom
--- of the window, also when the message is taller than the window. The
--- cursor goes to its heading when that is on screen, else to the top line.
---@param win integer
---@param st table
local function place_cursor(win, st)
  local headings = st.rendered.headings
  local h = headings[#headings]
  if not h then
    return
  end
  local top = end_top(win)
  vim.api.nvim_win_call(win, function()
    vim.api.nvim_win_set_cursor(win, { math.max(h.line, top), 0 })
    vim.fn.winrestview({ topline = top })
  end)
end

--- Where a line is, in terms that survive rendering at another width: a
--- message line by its source line and where its text starts there, other
--- lines by their message (heading line, blank line after the heading,
--- bottom) or their number.
local function anchor(rendered, lnum, col)
  local info = rendered.line_info[lnum]
  if info then
    -- The source byte at `col` (0-based), or where the line's text starts.
    return { section = info.section, src = info.src, col = math.max(col or 0, info.skip) + info.delta + 1 }
  end
  for i, hd in ipairs(rendered.headings) do
    if lnum >= hd.line and lnum <= hd.last then
      return { heading = i, offset = lnum - hd.line, bottom = lnum == hd.last }
    end
  end
  return { line = lnum }
end

--- The line (and 0-based column) of an anchor in a new rendering.
---@return integer lnum, integer col
local function resolve(rendered, a)
  local n = #rendered.lines
  if a.section then
    local sec = rendered.sections[a.section]
    local best, col
    for l = sec.first, sec.last do
      local info = rendered.line_info[l]
      if info and info.src == a.src and (not best or info.skip + info.delta + 1 <= a.col) then
        best, col = l, math.max(info.skip, a.col - info.delta - 1)
      end
    end
    return best or sec.first, col or 0
  elseif a.heading then
    local hd = rendered.headings[a.heading]
    if not hd then
      return n
    end
    return a.bottom and hd.last or math.min(hd.line + a.offset, hd.last), 0
  end
  return math.min(a.line, n), 0
end

--- The view of the eunoe window, to restore after rendering at another
--- width: cursor and top line, and which truncation folds are open.
local function save_view(win, st)
  return vim.api.nvim_win_call(win, function()
    local view = vim.fn.winsaveview()
    local open = {}
    for _, f in ipairs(st.rendered.folds) do
      -- -1: open. Inside a closed message fold it can't be told; it stays
      -- as the mode makes it.
      if vim.fn.foldclosed(f.first) == -1 then
        open[f.section] = true
      end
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
    for _, f in ipairs(st.rendered.folds) do
      if saved.open[f.section] then
        vim.cmd(("silent! %dfoldopen"):format(f.first))
      end
    end
    local lnum, col = resolve(st.rendered, saved.cursor)
    vim.api.nvim_win_set_cursor(win, { lnum, col })
    vim.fn.winrestview({ topline = math.min((resolve(st.rendered, saved.top)), lnum) })
  end)
  -- A taller or wider rendering leaves the same top line with rows to fill.
  fill(win)
end

--- Render the eunoe window again for its current width (after a resize
--- or zoom), keeping the view.
---@param win integer
function M.rerender(win)
  local buf = vim.api.nvim_win_get_buf(win)
  local st = M.state[buf]
  if not st or not st.source then
    return
  end
  local opts = vim.tbl_extend("force", st.opts, { layout = st.layout, focus = false, keep_view = save_view(win, st) })
  M.show(st.source, opts)
end

--- The wrap and box widths for a window width.
---@return integer|false|nil wrap, integer box_width, integer avail
local function widths(win_width, left, wrap_opt, widest)
  local avail = math.max(1, win_width - (left and LEFT_COLS or 0) - 1)
  if not wrap_opt then
    return wrap_opt, avail, avail
  end
  local wrap = math.max(20, math.min(wrap_opt, avail))
  return wrap, math.min(avail, math.max(wrap, widest or 0)) + 1, avail
end

--- The width the text is wrapped to: the layout's `wrap` (narrower when
--- the window is). Compact mode also wraps a layout without one, at the
--- window's text width, so that its lines can be counted as screen rows.
---@return integer|false|nil
local function render_wrap(win_width, left, wrap_opt, mode)
  if mode == "compact" and not wrap_opt then
    return math.max(1, win_width - (left and LEFT_COLS or 0) - 1)
  end
  return (widths(win_width, left, wrap_opt))
end

--- Whether the eunoe window needs rendering again at its width: the wrap
--- or box width would change.
local function stale(win, st)
  local wrap = render_wrap(vim.api.nvim_win_get_width(win), st.left, st.layouts[st.layout].wrap, st.mode)
  local _, box_width = widths(vim.api.nvim_win_get_width(win), st.left, st.layouts[st.layout].wrap, st.widest)
  return wrap ~= st.wrap or box_width ~= st.box_width
end

--- After windows were resized (`WinResized`): render eunoe windows
--- again whose wrap or box width changes. A zoomed window resized by hand
--- is no longer zoomed.
---@param wins integer[]
function M.on_resized(wins)
  for _, win in ipairs(wins) do
    if vim.api.nvim_win_is_valid(win) then
      local buf = vim.api.nvim_win_get_buf(win)
      local st = M.state[buf]
      if st then
        if st.zoomed and axis_size(win, st.layout) ~= st.zoomed then
          st.zoomed = false
          M.update_status(buf)
        end
        if stale(win, st) then
          M.rerender(win)
        end
        -- Grown by a zoom or by hand: no empty rows under the end.
        fill(win)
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
  local lopts = st.layouts[st.layout]
  if st.zoomed then
    st.zoomed = false
    set_axis_size(win, st.layout, st.normal_size or M.initial_size(st.layout, lopts, st.left))
  else
    st.normal_size = axis_size(win, st.layout)
    set_axis_size(win, st.layout, M.zoomed_size(st.layout, lopts))
    -- The zoomed size (it may be less than asked for, on a small screen).
    st.zoomed = axis_size(win, st.layout)
  end
  -- WinResized comes later; render now, so the window is right at once.
  if stale(win, st) then
    M.rerender(win)
  end
  fill(win)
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
    return width_of(item.key) + 1 + width_of(item.text)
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

--- Switch the split to the other layout, or to `name`: it opens again in
--- that layout, keeping its place, mode and folds.
---@param win integer
---@param name "top"|"right"
function M.set_layout(win, name)
  local st = M.state[vim.api.nvim_win_get_buf(win)]
  if not st or st.layout == name then
    return
  end
  M.show(
    st.source,
    vim.tbl_extend("force", st.opts, {
      layout = name,
      focus = false,
      keep_view = save_view(win, st),
    })
  )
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

--- Show rendered turns in the eunoe split, creating it if needed.
---@param turns eunoe.Turn[]
---@param opts { auto_close: boolean?, style: "box"|"bar"?, session: { reader: string, id: string, label: string? }?, mode: string?, name: string, total: integer?, truncate: table|false, wrap: integer|false|nil, width: number, focus: boolean, handlers: table, keys: table?, agent: string?, speakers: { prompt: eunoe.Speaker, reply: eunoe.Speaker }?, bar: string|false?, heading: eunoe.HeadingOpts? }
---@return integer win, integer buf
function M.show(turns, opts)
  local win, buf = M.current()
  local old = buf and M.state[buf]
  local style = opts.style == "bar" and "bar" or "box"
  -- The left column: the box's side, or the bar (unless it's off).
  local has_bar = style == "box" or (type(opts.bar) == "string" and opts.bar ~= "")
  -- The layout is kept across a reload and across closing: `gl` sets it.
  local layout = opts.layout or M.layout or require("eunoe.config").options.view.layout
  local layouts = opts.layouts or require("eunoe.config").options.view
  local lopts = layouts[layout]
  -- The mode is kept across reloads, layouts and closing; `view.mode` is
  -- the first one.
  local mode = M.kept_mode or opts.mode or require("eunoe.config").options.view.mode
  M.kept_mode = mode
  -- Another layout: open the split again, and close this window below.
  local old_win
  if win and old and old.layout ~= layout then
    old_win, win = win, nil
  end
  local size = win and axis_size(win, layout) or M.initial_size(layout, lopts, has_bar)
  -- `eunoe.zoom()` with the split closed: open it zoomed.
  local open_zoomed = not win and M.zoom_next
  M.zoom_next = nil
  if open_zoomed then
    size = M.zoomed_size(layout, lopts)
  end
  -- The width the text is wrapped to: a column's width, or the editor's
  -- width for a band across the top.
  local win_width = layout == "right" and size or (win and vim.api.nvim_win_get_width(win) or vim.o.columns)
  -- Wrap at the layout's `wrap`, or narrower when the window is: lines
  -- Neovim wraps again are hard to read.
  local wrap = render_wrap(win_width, has_bar, lopts.wrap, mode)
  local speakers = opts.speakers or {
    prompt = { hl = "EunoeUser" },
    reply = { hl = "EunoeAgent" },
  }
  local rendered = M.render(turns, {
    -- Only compact mode cuts text into folds.
    truncate = mode == "compact" and opts.truncate or false,
    total = opts.total,
    wrap = wrap,
    agent = opts.agent,
    heading = opts.heading,
    icons = { prompt = speakers.prompt.icon, reply = speakers.reply.icon },
  })
  -- All boxes are as wide as the widest line (code and tables aren't
  -- wrapped), at least `wrap` and at most the window, plus one column.
  local widest = 0
  for lnum in pairs(rendered.line_info) do
    local l = rendered.lines[lnum]
    if #l > widest or l:find("\t", 1, true) then
      widest = math.max(widest, width_of(l))
    end
  end
  local _, box_width = widths(win_width, has_bar, lopts.wrap, widest)
  if not buf then
    buf = vim.api.nvim_create_buf(false, true)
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
  end
  pcall(vim.api.nvim_buf_set_name, buf, opts.name)
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, rendered.lines)
  vim.bo[buf].modifiable = false
  vim.bo[buf].modified = false
  require("eunoe.highlight").setup()

  local fold_at, heading_at = {}, {}
  for _, f in ipairs(rendered.folds) do
    fold_at[f.first] = f
  end
  for _, hd in ipairs(rendered.headings) do
    heading_at[hd.line] = hd
  end
  local st = {
    -- A reload keeps the window eunoe was opened from (for quoting).
    prev_win = old and old.prev_win,
    rendered = rendered,
    fold_at = fold_at,
    heading_at = heading_at,
    speakers = speakers,
    heading = opts.heading,
    mode = mode,
    style = style,
    left = has_bar,
    bar = type(opts.bar) == "string" and opts.bar ~= "" and opts.bar or nil,
    session = opts.session,
    turns = #turns,
    total = math.max(opts.total or 0, #turns),
    loaded = os.time(),
    wrap = wrap,
    box_width = box_width,
    widest = widest,
    open_latest = opts.truncate and opts.truncate.open_latest,
    -- What a rerender needs (after a resize).
    source = turns,
    opts = opts,
    layout = layout,
    layouts = layouts,
    -- A new layout starts unzoomed, at its own size.
    zoomed = (open_zoomed and size) or (not old_win and old and old.zoomed) or false,
    normal_size = (open_zoomed and M.initial_size(layout, lopts, has_bar))
      or (not old_win and old and old.normal_size)
      or nil,
    keys = opts.keys or require("eunoe.config").defaults.keys,
    hints = opts.hints ~= false,
  }
  M.state[buf] = st
  M.layout = layout
  M.decorate(buf, rendered, speakers, {
    style = style,
    time = (opts.heading or {}).time,
    width = box_width,
  })
  set_keymaps(buf, opts.handlers, st.keys)

  local prev = vim.api.nvim_get_current_win()
  if not win then
    win = vim.api.nvim_open_win(buf, false, open_opts(layout, size))
    if not old_win then
      st.prev_win = prev
    end
    if open_zoomed then
      st.zoomed = axis_size(win, layout)
    end
  end
  set_win_options(win, st)
  apply_folds(win, st)
  if opts.keep_view then
    restore_view(win, st, opts.keep_view)
  else
    place_cursor(win, st)
  end
  if old_win and vim.api.nvim_win_is_valid(old_win) then
    local was_current = vim.api.nvim_get_current_win() == old_win
    vim.api.nvim_win_close(old_win, true)
    if was_current then
      vim.api.nvim_set_current_win(win)
    end
  end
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
