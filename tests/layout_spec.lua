-- The split's width, rewrapping on resize, zoom, the hint line and
-- auto-open.
local h = require("helpers")
local view = require("eunoe.view")

local function reset()
  vim.cmd("silent! only")
  vim.cmd("enew")
  for buf in pairs(view.state) do
    if vim.api.nvim_buf_is_valid(buf) then
      vim.api.nvim_buf_delete(buf, { force = true })
    end
  end
  view.state = {}
  view.kept_mode = nil
  view.layout = nil
end

--- Run `fn` with the editor `cols` wide, then restore it.
local function with_columns(cols, fn)
  local old = vim.o.columns
  vim.o.columns = cols
  local ok, err = pcall(fn)
  reset()
  vim.o.columns = old
  if not ok then
    error(err, 0)
  end
end

--- Whether the text from the top line to the end fills the window's text
--- rows: false when there are empty rows under the end.
local function filled(win)
  return vim.api.nvim_win_call(win, function()
    local top = vim.fn.winsaveview().topline
    local last = vim.fn.line("$")
    if top == 1 then
      return true
    end
    local rows = vim.api.nvim_win_text_height(win, { start_row = top - 1, end_row = last - 1 }).all
    return rows >= vim.fn.winheight(win)
  end)
end

local function words(n)
  return vim.trim(string.rep("word ", n))
end

-- A long paragraph, a code line wider than any wrap, and a long reply to
-- truncate.
local CODE = "local x = " .. string.rep("y", 140)
local TURNS = {
  { n = 1, prompt = words(60), reply = "```lua\n" .. CODE .. "\n```\n\n" .. words(60) },
  { n = 2, prompt = "short", reply = words(400) },
}

local function show(extra)
  return view.show(
    TURNS,
    vim.tbl_extend("force", {
      name = "eunoe://test/" .. tostring(math.random(1e9)),
      truncate = { lines = 4, open_latest = false },
      layout = "right",
      layouts = require("eunoe.config").defaults.view,
      hints = true,
      focus = true,
      handlers = { close = view.close, reload = function() end },
      keys = require("eunoe.config").defaults.keys,
    }, extra or {})
  )
end

--- Display width of the widest buffer line in a message (not a heading).
local function widest_text(buf)
  local st = view.state[buf]
  local w = 0
  for lnum in pairs(st.rendered.line_info) do
    local l = st.rendered.lines[lnum]
    if l ~= CODE then
      w = math.max(w, vim.fn.strdisplaywidth(l))
    end
  end
  return w
end

--- What WinResized does (it doesn't fire in `nvim -l`).
local function settle()
  view.on_resized(vim.api.nvim_list_wins())
end

--- The hint line as plain text.
local function hint_text(win)
  local bar = vim.api.nvim_win_call(win, function()
    return vim.api.nvim_eval_statusline(vim.wo[win].winbar, { winid = win, use_winbar = true }).str
  end)
  return bar
end

return {
  ["split_width: fits the text by default, else a fraction or columns"] = function()
    with_columns(200, function()
      h.eq(view.split_width(nil, 80, true), 83, "wrap + left column + margin")
      h.eq(view.split_width(nil, 80, false), 81, "no left column")
      h.eq(view.split_width(nil, false, true), 80, "no wrap: 40%")
      h.eq(view.split_width(0.5, 80, true), 100)
      h.eq(view.split_width(70, 80, true), 70)
      h.eq(view.split_width(nil, 300, true), 180, "20 columns stay for the other windows")
    end)
    with_columns(90, function()
      h.eq(view.split_width(nil, 80, true), 70)
    end)
  end,
  ["zoom_width: fraction or columns, leaving a strip of 10"] = function()
    with_columns(200, function()
      h.eq(view.zoom_width(0.9), 180)
      h.eq(view.zoom_width(0.99), 190)
      h.eq(view.zoom_width(120), 120)
    end)
  end,
  ["show: the split fits wrap; boxes stop at wrap, code lines aside"] = function()
    with_columns(200, function()
      local win, buf = show()
      h.eq(vim.api.nvim_win_get_width(win), 83)
      h.eq(view.state[buf].wrap, 80)
      h.eq(view.state[buf].box_width, 81)
      h.truthy(widest_text(buf) <= 80, "prose wraps at 80")
    end)
  end,
  ["resize: narrower rewraps to the window, wider never past wrap"] = function()
    with_columns(200, function()
      local win, buf = show()
      vim.api.nvim_win_set_width(win, 50)
      settle()
      h.eq(view.state[buf].wrap, 47)
      h.truthy(widest_text(buf) <= 47, "rewrapped at 47: " .. widest_text(buf))
      vim.api.nvim_win_set_width(win, 120)
      settle()
      h.eq(view.state[buf].wrap, 80)
      h.truthy(widest_text(buf) <= 80)
      h.eq(view.state[buf].box_width, 118, "the box grows toward the code line, up to the window")
    end)
  end,
  ["resize: the cursor stays on its word, open folds stay open"] = function()
    with_columns(200, function()
      local win, buf = show({ mode = "compact" })
      local st = view.state[buf]
      -- The second reply is truncated; open it and put the cursor in it.
      local fold = st.rendered.folds[#st.rendered.folds]
      vim.cmd(fold.first .. "foldopen")
      vim.api.nvim_win_set_cursor(win, { fold.first + 1, 12 })
      vim.cmd("normal! zz")
      local function word_at_cursor()
        return vim.fn.expand("<cword>"), vim.api.nvim_win_get_cursor(win)[2]
      end
      -- Source position of the cursor: its section and byte.
      local function source_pos()
        local s = view.state[buf]
        local c = vim.api.nvim_win_get_cursor(win)
        local info = s.rendered.line_info[c[1]]
        return info.section, info.src, c[2] + info.delta
      end
      local before = { source_pos() }
      h.eq(word_at_cursor(), "word")
      vim.api.nvim_win_set_width(win, 50)
      settle()
      h.eq({ source_pos() }, before, "same source position")
      local new = view.state[buf].rendered.folds[#view.state[buf].rendered.folds]
      h.eq(vim.fn.foldclosed(new.first), -1, "the opened fold is still open")
      local first = view.state[buf].rendered.folds[1]
      h.truthy(vim.fn.foldclosed(first.first) ~= -1, "the others stay closed")
    end)
  end,
  ["zoom: wider, prose still at wrap, boxes fit the code; back to the width before"] = function()
    with_columns(200, function()
      local win, buf = show()
      vim.api.nvim_win_set_width(win, 70)
      settle()
      view.toggle_zoom(win)
      h.eq(vim.api.nvim_win_get_width(win), 180)
      local st = view.state[buf]
      h.eq(st.wrap, 80)
      h.truthy(widest_text(buf) <= 80)
      h.eq(st.box_width, #CODE + 1)
      h.eq(view.status(buf).zoomed, true)
      h.eq(vim.b[buf].eunoe_status.zoomed, true)
      view.toggle_zoom(win)
      h.eq(vim.api.nvim_win_get_width(win), 70, "the width before zooming")
      h.eq(view.status(buf).zoomed, false)
    end)
  end,
  ["zoom: resizing by hand ends it"] = function()
    with_columns(200, function()
      local win, buf = show()
      view.toggle_zoom(win)
      vim.api.nvim_win_set_width(win, 100)
      settle()
      h.eq(view.status(buf).zoomed, false)
      view.toggle_zoom(win)
      h.eq(vim.api.nvim_win_get_width(win), 180, "zooms again")
    end)
  end,
  ["zoom: the key, :Eunoe zoom and eunoe.zoom() opening it zoomed"] = function()
    with_columns(200, function()
      local win, buf = show()
      vim.cmd("normal gz")
      h.eq(vim.api.nvim_win_get_width(win), 180)
      vim.cmd("normal gz")
      h.eq(vim.api.nvim_win_get_width(win), 83)
      view.close()
      view.zoom_next = true
      win, buf = show()
      h.eq(vim.api.nvim_win_get_width(win), 180, "opened zoomed")
      h.eq(view.status(buf).zoomed, true)
      view.toggle_zoom(win)
      h.eq(vim.api.nvim_win_get_width(win), 83, "back to the normal width")
    end)
  end,
  ["compact: the top layout wraps at the window's width, not at wrap"] = function()
    with_columns(200, function()
      local _, buf = show({ layout = "top" })
      local st = view.state[buf]
      h.eq(st.mode, "compact")
      h.truthy(st.wrap > 80, "wider than the column layout's 80: " .. st.wrap)
      h.truthy(widest_text(buf) <= st.wrap, "wrapped at " .. st.wrap)
      h.truthy(widest_text(buf) > 80, "and uses the width")
      local win = view.current()
      view.set_mode(win, "expanded")
      h.eq(view.state[buf].wrap, false, "expanded keeps the lines of a top layout")
      view.close()
    end)
  end,
  ["compact: truncate = false shows every line, wrapped"] = function()
    with_columns(200, function()
      local _, buf = show({ truncate = false })
      h.eq(view.state[buf].mode, "compact")
      h.eq(view.state[buf].rendered.folds, {})
      view.close()
    end)
  end,
  ["hints: keys from the config, the mode on, help at the end"] = function()
    with_columns(200, function()
      local win = show()
      local text = hint_text(win)
      h.truthy(text:find("^ o one%-line  p compact  O expanded  gz zoom  %]%] %[%[ turns  > quote  q close"), text)
      h.truthy(text:find("g%? help $"), text)
      view.close()
      local keys = vim.tbl_extend("force", require("eunoe.config").defaults.keys, {
        oneline = "<Tab>",
        reload = false,
        prev_turn = false,
        zoom = "%",
      })
      win = show({ keys = keys })
      text = hint_text(win)
      h.truthy(text:find("<Tab> one-line", 1, true), text)
      h.truthy(text:find("]] turns", 1, true), text)
      h.truthy(text:find("%% zoom"), "a % key shows as itself: " .. text)
      h.truthy(not text:find("reload", 1, true), text)
    end)
  end,
  ["hints: the current mode and zoom are highlighted"] = function()
    with_columns(200, function()
      local win, buf = show()
      local function on()
        local st = view.state[buf]
        local items = view.hint_items(st, win)
        local out = {}
        for _, item in ipairs(items) do
          if item.on then
            out[#out + 1] = item.text
          end
        end
        return out
      end
      h.eq(on(), { "compact" })
      view.set_mode(win, "oneline")
      h.eq(on(), { "one-line" })
      view.toggle_zoom(win)
      view.set_mode(win, "expanded")
      h.eq(on(), { "expanded", "zoom" })
      h.truthy(vim.wo[win].winbar:find("eunoe"), "winbar set")
    end)
  end,
  ["hints: the view.mode's label is marked as the default"] = function()
    with_columns(200, function()
      local _, buf = show()
      local function defaults()
        local out = {}
        for _, item in ipairs((view.hint_items(view.state[buf], view.current()))) do
          if item.default then
            out[#out + 1] = item.text
          end
        end
        return out
      end
      h.eq(defaults(), { "compact" })
      view.close()
    end)
  end,
  ["hints: narrow windows drop hints from the end, help stays; off with hints = false"] = function()
    with_columns(200, function()
      local win = show()
      vim.api.nvim_win_set_width(win, 40)
      settle()
      local text = hint_text(win)
      h.truthy(text:find("^ o one%-line  p compact"), text)
      h.truthy(not text:find("close", 1, true), text)
      h.truthy(text:find("g? help", 1, true), text)
      h.truthy(vim.fn.strdisplaywidth(text) <= 40, text)
      view.close()
      win = show({ hints = false })
      h.eq(vim.wo[win].winbar, "")
    end)
  end,
  ["help: g? opens the keys in :help"] = function()
    with_columns(200, function()
      local tmp = vim.fn.tempname()
      vim.fn.mkdir(tmp .. "/doc", "p")
      vim.fn.writefile(vim.fn.readfile(h.root .. "/doc/eunoe.txt"), tmp .. "/doc/eunoe.txt")
      vim.cmd.helptags(tmp .. "/doc")
      vim.opt.rtp:prepend(tmp)
      show()
      vim.cmd("normal g?")
      h.eq(vim.bo.filetype, "help")
      h.truthy(vim.api.nvim_get_current_line():find("*eunoe-keys*", 1, true), vim.api.nvim_get_current_line())
      vim.cmd.helpclose()
      vim.opt.rtp:remove(tmp)
    end)
  end,
  ["open: the end of the newest reply is at the bottom, a long one too"] = function()
    with_columns(200, function()
      local many = {}
      for i = 1, 15 do
        many[i] = { n = i, prompt = "question " .. i, reply = "answer " .. i }
      end
      local win = view.show(many, {
        name = "eunoe://test/" .. tostring(math.random(1e9)),
        truncate = false,
        wrap = 80,
        focus = true,
        handlers = { close = view.close, reload = function() end },
      })
      local function rows()
        return vim.api.nvim_win_call(win, function()
          return { top = vim.fn.line("w0"), bottom = vim.fn.line("w$"), last = vim.fn.line("$") }
        end)
      end
      local r = rows()
      h.eq(r.bottom, r.last, "the end of the buffer is on screen")
      h.truthy(r.top > 1, "earlier messages fill the window")
      -- No empty rows below the end: one line more at the top wouldn't fit.
      local text_rows = vim.api.nvim_win_text_height(win, { start_row = r.top - 1, end_row = r.last - 1 }).all
      local above = vim.api.nvim_win_text_height(win, { start_row = r.top - 2, end_row = r.top - 2 }).all
      h.truthy(text_rows + above > vim.fn.winheight(win), "the window is full")
      h.eq(vim.api.nvim_get_current_line(), "#15/15 · Agent", "the cursor is on the newest reply")
      view.close()

      many[15].reply = table.concat(vim.split(string.rep("line\n", 60), "\n"), "\n")
      win = view.show(many, {
        name = "eunoe://test/" .. tostring(math.random(1e9)),
        truncate = false,
        wrap = 80,
        focus = true,
        handlers = { close = view.close, reload = function() end },
      })
      local ends = vim.api.nvim_win_call(win, function()
        return { bottom = vim.fn.line("w$"), last = vim.fn.line("$") }
      end)
      h.eq(ends.bottom, ends.last, "a long reply: its end is at the bottom")
      h.truthy(vim.fn.line("w0") > 1, "its beginning is above the window")
      h.truthy(vim.api.nvim_win_get_cursor(win)[1] >= vim.fn.line("w0"), "the cursor is on screen")
    end)
  end,
  ["auto_open: opens for a parent agent, the cursor stays; quiet otherwise"] = function()
    reset()
    local eunoe, config = require("eunoe"), require("eunoe.config")
    local ctx
    require("eunoe.session").context(function(c)
      ctx = c
    end)
    h.wait(function()
      return ctx ~= nil
    end)
    local root = vim.fn.tempname()
    vim.fn.mkdir(root .. "/sessions", "p")
    vim.fn.mkdir(root .. "/projects/p", "p")
    vim.fn.writefile(h.lines("claude/resumed.jsonl"), root .. "/projects/p/abc-123.jsonl")
    local function sessions_file(pid)
      vim.fn.delete(root .. "/sessions", "rf")
      vim.fn.mkdir(root .. "/sessions", "p")
      if pid then
        vim.fn.writefile(
          { vim.json.encode({ pid = pid, sessionId = "abc-123", cwd = ctx.cwd }) },
          ("%s/sessions/%d.json"):format(root, pid)
        )
      end
    end
    local old, notify = vim.env.CLAUDE_CONFIG_DIR, vim.notify
    local notes = {}
    vim.env.CLAUDE_CONFIG_DIR = root
    vim.notify = function(msg)
      notes[#notes + 1] = msg
    end
    local ok, err = pcall(function()
      local function try()
        eunoe._auto_opened = false
        eunoe.auto_open()
        -- Let the lookup finish.
        vim.wait(300, function()
          return view.current() ~= nil
        end, 5)
        return view.current() ~= nil
      end
      config.setup({ view = { focus = true } })
      sessions_file(ctx.chain[1])
      h.eq(try(), false, "off by default")

      config.setup({ view = { auto_open = true, focus = true } })
      local prompt = vim.api.nvim_get_current_win()
      h.eq(try(), true, "Neovim's parent is an agent")
      h.eq(vim.api.nvim_get_current_win(), prompt, "the cursor stays, even with view.focus")
      eunoe._auto_opened = true
      eunoe.auto_open()
      reset()

      -- An agent running in the cwd (here: this Neovim's own pid), not a parent.
      sessions_file(vim.fn.getpid())
      h.eq(try(), false, "only a session by cwd")
      eunoe.open()
      h.wait(function()
        return view.current() ~= nil
      end)
      h.truthy(view.current(), ":Eunoe does find it")
      reset()
      sessions_file(nil)
      h.eq(try(), false, "no session")
      h.eq(notes, {}, "no messages")
    end)
    vim.env.CLAUDE_CONFIG_DIR, vim.notify = old, notify
    config.setup({})
    eunoe._auto_opened = false
    reset()
    if not ok then
      error(err, 0)
    end
  end,
  ["layout: top by default, full width, as tall as view.top.height"] = function()
    with_columns(200, function()
      local win, buf = show({ layout = "top" })
      h.eq(view.state[buf].layout, "top")
      h.eq(vim.api.nvim_win_get_width(win), 200)
      h.eq(vim.api.nvim_win_get_height(win), view.split_height(0.4))
      h.eq(vim.wo[win].winfixheight, true)
      h.eq(vim.wo[win].winfixwidth, false)
      h.eq(view.state[buf].box_width, 197, "the boxes take the full width, less the left column")
    end)
  end,
  ["gl: switches the layout; the place, the folds and the buffer stay"] = function()
    with_columns(200, function()
      local win, buf = show({ layout = "top" })
      vim.api.nvim_win_set_cursor(win, { 7, 0 })
      local section = view.state[buf].rendered.line_info[7].section
      view.toggle_layout(win)
      local new, same_buf = view.current()
      h.truthy(new and new ~= win, "a new window")
      h.eq(same_buf, buf, "the same buffer")
      h.eq(view.state[buf].layout, "right")
      h.eq(vim.api.nvim_win_get_width(new), 83, "the column, as wide as the text")
      h.eq(vim.wo[new].winfixwidth, true)
      h.eq(#vim.api.nvim_tabpage_list_wins(0), 2, "the old window is closed")
      local at = view.state[buf].rendered.line_info[vim.api.nvim_win_get_cursor(new)[1]]
      h.eq(at.section, section, "the cursor stays in its message")
      view.toggle_layout(new)
      local back = view.current()
      h.eq(view.state[buf].layout, "top")
      h.eq(vim.api.nvim_win_get_height(back), view.split_height(0.4))
      h.eq(#vim.api.nvim_tabpage_list_wins(0), 2)
    end)
  end,
  ["gl: the focus stays where it was; in the split it stays in the split"] = function()
    with_columns(200, function()
      local win = show({ layout = "top", focus = false })
      local prompt = vim.api.nvim_get_current_win()
      view.set_layout(win, "right")
      h.eq(vim.api.nvim_get_current_win(), prompt, "from the prompt, the focus stays there")
      vim.api.nvim_set_current_win((view.current()))
      view.toggle_layout()
      h.eq(vim.api.nvim_get_current_win(), view.current(), "from the split, it stays in the split")
    end)
  end,
  ["zoom: in the top layout it's the height, the width stays"] = function()
    with_columns(200, function()
      local win, buf = show({ layout = "top" })
      local normal = vim.api.nvim_win_get_height(win)
      view.toggle_zoom(win)
      h.eq(vim.api.nvim_win_get_height(win), view.split_height(0.9))
      h.eq(vim.api.nvim_win_get_width(win), 200)
      h.eq(view.status(buf).zoomed, true)
      view.toggle_zoom(win)
      h.eq(vim.api.nvim_win_get_height(win), normal, "back to the height before")
    end)
  end,
  ["zoom: growing the top split never leaves empty rows below the end"] = function()
    with_columns(200, function()
      local win, buf = show({ layout = "top" })
      -- The cursor in the middle of the window, near the end: as the window
      -- grows, the cursor keeps its place in it, which must not leave empty
      -- rows under the end.
      local last = vim.api.nvim_buf_line_count(buf)
      local rows = vim.api.nvim_win_get_height(win)
      vim.api.nvim_win_set_cursor(win, { last - 2, 0 })
      vim.api.nvim_win_call(win, function()
        vim.fn.winrestview({ topline = math.max(1, last - 2 - math.floor(rows / 2)) })
      end)
      view.toggle_zoom(win)
      h.truthy(filled(win), "zoomed in: no empty rows under the end")
      view.toggle_zoom(win)
      h.truthy(filled(win), "zoomed out: no empty rows under the end")
    end)
  end,
  ["zoom: in the right layout too, the end isn't left above empty rows"] = function()
    with_columns(200, function()
      local win, buf = show({ layout = "right" })
      local last = vim.api.nvim_buf_line_count(buf)
      vim.api.nvim_win_set_cursor(win, { last - 2, 0 })
      view.toggle_zoom(win)
      h.truthy(filled(win), "zoomed in: no empty rows under the end")
      view.toggle_zoom(win)
      h.truthy(filled(win), "zoomed out: no empty rows under the end")
    end)
  end,
  ["zoom: growing the top split keeps the view when the end is far below"] = function()
    with_columns(200, function()
      local win = show({ layout = "top" })
      vim.api.nvim_win_set_cursor(win, { 1, 0 })
      vim.api.nvim_win_call(win, function()
        vim.fn.winrestview({ topline = 1 })
      end)
      view.toggle_zoom(win)
      h.eq(
        vim.api.nvim_win_call(win, function()
          return vim.fn.winsaveview().topline
        end),
        1,
        "still at the top"
      )
      h.eq(vim.api.nvim_win_get_height(win), view.split_height(0.9))
    end)
  end,
  ["zoom: resizing the top split by hand ends it"] = function()
    with_columns(200, function()
      local win, buf = show({ layout = "top" })
      view.toggle_zoom(win)
      vim.api.nvim_win_set_height(win, 12)
      settle()
      h.eq(view.status(buf).zoomed, false)
    end)
  end,
  ["layout: a new layout starts unzoomed"] = function()
    with_columns(200, function()
      local win, buf = show({ layout = "top" })
      view.toggle_zoom(win)
      view.set_layout(win, "right")
      h.eq(view.status(buf).zoomed, false)
      h.eq(vim.api.nvim_win_get_width((view.current())), 83)
    end)
  end,
  ["hints: the layout in brackets, next to help; the first to go when narrow"] = function()
    with_columns(200, function()
      local win = show({ layout = "top" })
      h.truthy(hint_text(win):find("gl layout%[top%]  g%? help $"), hint_text(win))
      view.set_layout(win, "right")
      local right = view.current()
      vim.api.nvim_win_set_width(right, 120)
      settle()
      h.truthy(hint_text(right):find("gl layout%[right%]  g%? help $"), hint_text(right))
      view.close()
      win = show({ layout = "right" })
      vim.api.nvim_win_set_width(win, 40)
      settle()
      local text = hint_text(win)
      h.truthy(not text:find("layout", 1, true), "dropped: " .. text)
      h.truthy(text:find("g? help", 1, true), text)
      h.truthy(vim.fn.strdisplaywidth(text) <= 40, text)
    end)
  end,
  ["eunoe.layout(): the kept layout when the split is closed"] = function()
    with_columns(200, function()
      local win = show({ layout = "top" })
      view.toggle_layout(win)
      view.close()
      h.eq(require("eunoe").layout(), "right", "the one it will open in")
    end)
  end,
  ["eunoe.layout(): reads and switches the open split's layout"] = function()
    with_columns(200, function()
      local eunoe = require("eunoe")
      show({ layout = "top" })
      h.eq(eunoe.layout(), "top")
      h.eq(eunoe.layout("right"), "right")
      h.eq(view.state[vim.api.nvim_win_get_buf((view.current()))].layout, "right")
      local ok, err = pcall(eunoe.layout, "middle")
      h.eq(ok, false)
      h.truthy(err:find('expected "top" or "right"', 1, true), err)
    end)
  end,
  ["open: the end of the conversation is at the bottom, whatever scrolloff"] = function()
    with_columns(200, function()
      local words = {}
      for i = 1, 8 do
        words[i] = "line " .. i
      end
      local turns = {
        { n = 1, prompt = "first", reply = "short" },
        { n = 2, prompt = "latest", reply = table.concat(words, "\n\n") },
      }
      local old = vim.o.scrolloff
      for _, so in ipairs({ 0, 5, 999 }) do
        vim.o.scrolloff = so
        local win = view.show(
          turns,
          vim.tbl_extend("force", {
            name = "eunoe://test/scrolloff" .. so,
            truncate = false,
            layout = "top",
            layouts = { right = {}, top = { height = 20, wrap = false, zoom = 0.9 } },
            focus = true,
            handlers = { close = view.close, reload = function() end },
          }, {})
        )
        local ends = vim.api.nvim_win_call(win, function()
          return { bottom = vim.fn.line("w$"), last = vim.fn.line("$") }
        end)
        h.eq(ends.bottom, ends.last, "scrolloff " .. so .. ": the last line is on screen at the bottom")
        view.close()
      end
      vim.o.scrolloff = old
    end)
  end,
}
