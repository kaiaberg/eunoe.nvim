local h = require("helpers")
local autoclose = require("eunoe.autoclose")
local draw = require("eunoe.draw")
local format = require("eunoe.format")
local render = require("eunoe.render")
local state = require("eunoe.state")
local view = require("eunoe.view")

local reset = h.reset

--- A fixed width and no wrapping, unless `extra` sets them.
local function show(turns, extra)
  return h.show(turns, vim.tbl_extend("force", { width = 60, wrap = false }, extra or {}))
end

local TURNS = {
  { n = 1, prompt = "First?", reply = table.concat(h.long(10, "a"), "\n") },
  { n = 2, prompt = table.concat(h.long(6, "p"), "\n"), reply = table.concat(h.long(10, "b"), "\n") },
}

return {
  ["show: a read-only Markdown split with closed folds"] = function()
    reset()
    local prev = vim.api.nvim_get_current_win()
    local win, buf = show(TURNS)
    h.eq(#vim.api.nvim_tabpage_list_wins(0), 2)
    h.eq(vim.api.nvim_get_current_win(), win)
    h.eq(vim.bo[buf].filetype, "markdown")
    h.eq(vim.bo[buf].modifiable, false)
    h.eq(vim.api.nvim_win_get_width(win), 60)
    local st = state.bufs[buf]
    local folds = h.folds(st.rendered)
    vim.api.nvim_win_call(win, function()
      h.eq(vim.fn.foldclosed(folds[1][1]), folds[1][1], "older reply folded")
      h.eq(vim.fn.foldclosed(folds[#folds][1]), -1, "newest reply open")
      h.eq(vim.fn.foldclosed(folds[2][1]), folds[2][1], "long prompt folded")
    end)
    h.eq(vim.api.nvim_win_get_cursor(win)[1], st.rendered.messages[#st.rendered.messages].line)
    view.close()
    h.eq(#vim.api.nvim_tabpage_list_wins(0), 1)
    h.eq(vim.api.nvim_get_current_win(), prev)
    h.eq(vim.api.nvim_buf_is_valid(buf), false, "buffer wiped")
  end,
  ["show: fold text says how much is hidden"] = function()
    reset()
    local win, buf = show({
      { n = 1, prompt = "x", reply = table.concat(h.long(30), "\n") },
      { n = 2, prompt = "y", reply = "the newest reply starts open" },
    })
    local fold = h.folds(state.bufs[buf].rendered)[1]
    local text = vim.api.nvim_win_call(win, function()
      return vim.fn.foldtextresult(fold[1])
    end)
    h.eq(text, "… 26 more lines (za to expand)")
    reset()
  end,
  ["show: a second call reuses the split"] = function()
    reset()
    local win1, buf1 = show(TURNS)
    local win2, buf2 = show({ { n = 1, prompt = "New", reply = "Text" } })
    h.eq(win2, win1)
    h.eq(buf2, buf1)
    h.eq(vim.api.nvim_buf_get_lines(buf2, 0, 1, false)[1], "#1/1 · You")
    reset()
  end,
  ["show: the speakers' parts of a heading are colored, the rest is plain"] = function()
    reset()
    local _, buf = show({ { n = 1, prompt = "Hi", reply = "Hello" } }, {
      speakers = h.speakers("Bot", { user = "U" }),
    })
    h.eq(vim.api.nvim_buf_get_lines(buf, 0, -1, false), { "#1/1 · You", "Hi", "", "#1/1 · Bot", "Hello", "" })
    local got = {}
    for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, require("eunoe.highlight").ns, 0, -1, { details = true })) do
      if m[4].hl_group then
        got[#got + 1] = { m[2], m[3], m[4].end_col, m[4].hl_group }
      end
    end
    h.eq(got, {
      { 0, 0, 11, "EunoeHeading" },
      { 0, 8, 11, "EunoeUser" },
      { 3, 0, 11, "EunoeHeading" },
      { 3, 8, 11, "EunoeAgent" },
    })
    local icons = {}
    for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, require("eunoe.highlight").ns, 0, -1, { details = true })) do
      local text = m[4].virt_text and m[4].virt_text[1][1]
      if text and text ~= " " and not text:find("─") then -- not the box
        icons[#icons + 1] = { m[2], m[3], m[4].virt_text_pos, m[4].virt_text }
      end
    end
    h.eq(icons, { { 0, 8, "inline", { { "U ", "EunoeUser" } } } }, "the icon is virtual text")
    reset()
  end,
  ["show: brackets in a heading aren't concealed as a Markdown link"] = function()
    reset()
    local _, buf = show(
      { { n = 1, reply = "Hello", duration_ms = 3000 } },
      { heading = { format = "{n} [{duration}]" } }
    )
    local got = {}
    for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, require("eunoe.highlight").ns, 0, -1, { details = true })) do
      if m[4].conceal then
        got[#got + 1] = { m[2], m[3], m[4].end_col, m[4].conceal }
      end
    end
    h.eq(got, { { 0, 2, 3, "[" }, { 0, 5, 6, "]" } }, "concealed with themselves")
    reset()
  end,
  ["oneline: the numbers and the messages line up"] = function()
    local turns = {
      { n = 9, prompt = "a", reply = "b", time = "2026-11-11T09:30:00Z" },
      { n = 10, prompt = "c", reply = "d", time = "2026-11-11T10:45:00Z" },
    }
    local r = render.render(turns, { truncate = false, speakers = h.speakers("Claude") })
    local st = { rendered = r, speakers = h.speakers() }
    local function row(i)
      return vim.fn.join(
        vim.tbl_map(function(c)
          return c[1]
        end, draw.message_line(st, st.rendered.messages[i], 80)),
        ""
      )
    end
    local t1, t2 = format.clock(turns[1].time), format.clock(turns[2].time)
    -- The numbers line up on the left, and every heading is as wide as the
    -- widest one, so the text starts in one column.
    local head = " #9/10 · You · " .. t1
    local w = vim.fn.strdisplaywidth(head)
    local function to_width(text)
      return text .. string.rep(" ", w - vim.fn.strdisplaywidth(text))
    end
    h.eq({ row(1), row(2), row(3), row(4) }, {
      head .. "  a",
      to_width(" #9/10 · Claude") .. "  b",
      "#10/10 · You · " .. t2 .. "  c",
      to_width("#10/10 · Claude") .. "  d",
    })
  end,
  ["oneline: the messages line up when padding a number makes the widest heading"] = function()
    local function columns(turns, format)
      local r =
        render.render(turns, { truncate = false, speakers = h.speakers("Claude"), heading = { format = format } })
      local st = { rendered = r, speakers = h.speakers() }
      return vim.tbl_map(function(hd)
        local row = ""
        for _, c in ipairs(draw.message_line(st, hd, 90)) do
          row = row .. c[1]
        end
        return vim.fn.strdisplaywidth(row:sub(1, row:find("TEXT") - 1))
      end, r.messages)
    end
    local turns = {
      { n = 9, prompt = "TEXT", reply = "TEXT", reply_record = { model = "a-long-model-name" } },
      { n = 10, prompt = "TEXT", reply = "TEXT", reply_record = { model = "m" } },
    }
    local want = #"10 · Claude [a-long-model-name]  " - 1 -- the · is two bytes
    h.eq(columns(turns, "{n} · {name} [{.model}]"), { want, want, want, want })
    -- Fields that differ don't share a width: nothing pads the 1 here.
    local r = render.render({ { n = 1, prompt = "a", reply = "b" } }, {
      truncate = false,
      heading = { format = { user = "{name} · a long field {n}", agent = "{name} · {n}" } },
    })
    local st = { rendered = r, speakers = h.speakers() }
    h.eq(draw.message_line(st, r.messages[2], 90)[3][1], "1")
  end,
  ["show: the left column"] = function()
    reset()
    local turns = {
      { n = 1, prompt = "Hi", reply = "Hello\nthere", time = "2026-11-11T09:30:00Z" },
      { n = 2, prompt = "More", reply = "Yes" },
    }
    local win, buf = show(turns, { bar = "▎" })
    h.eq(vim.wo[win].signcolumn, "no")
    h.truthy(vim.wo[win].statuscolumn:find("statuscolumn", 1, true), "eunoe's statuscolumn")
    local function column()
      local out = {}
      for l = 1, vim.api.nvim_buf_line_count(buf) do
        out[#out + 1] = (draw.left_column(win, l, 0))
      end
      return out
    end
    -- 1 · You / Hi / (sep) / 1 · Agent / Hello / there / (sep) / 2 · You / More / (sep) / 2 · Agent / Yes
    h.eq(column(), {
      "╭─",
      "│ ",
      "╰─",
      "╭─",
      "│ ",
      "│ ",
      "╰─",
      "╭─",
      "│ ",
      "╰─",
      "╭─",
      "│ ",
      "╰─",
    })
    h.eq({ draw.left_column(win, 5, 1) }, { "│ ", "EunoeAgent" }, "wrapped rows too")
    h.eq((draw.left_column(win, 12, -1)), "  ", "virtual lines")
    vim.cmd("normal o")
    h.eq((draw.left_column(win, 1, 0)), "▎ ", "one-line rows get the bar")
    reset()
  end,
  ["show: the box's borders and the time"] = function()
    reset()
    local turns = {
      { n = 1, prompt = "Hi", reply = "Hello", time = "2026-11-11T09:30:00Z" },
      { n = 2, prompt = "More", reply = "Yes" },
    }
    local _, buf = show(turns, { wrap = 40 })
    local ns = require("eunoe.highlight").ns
    local by_row = {}
    for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })) do
      local d = m[4]
      local text = d.virt_text and table.concat(vim.tbl_map(function(c)
        return c[1]
      end, d.virt_text)) or d.virt_lines and d.virt_lines[1][1][1]
      if text and text ~= " " then
        by_row[m[2]] = by_row[m[2]] or {}
        table.insert(by_row[m[2]], { d.virt_text_pos or "virt_lines", text })
      end
    end
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    -- The heading row adds up to the box width: " " + heading + eol gap + fill.
    local top = by_row[0][1]
    h.eq(top[1], "eol")
    h.truthy(lines[1]:find(format.clock("2026-11-11T09:30:00Z") .. "$"), lines[1])
    h.eq(1 + vim.fn.strdisplaywidth(lines[1]) + 1 + vim.fn.strdisplaywidth(top[2]), 41)
    h.eq(by_row[2][1], { "overlay", string.rep("─", 41) }, "bottom border over the separator")
    local last = by_row[#lines - 1]
    h.eq(last[#last], { "overlay", string.rep("─", 41) }, "over the blank line after the last message")
    local clock = format.clock("2026-11-11T09:30:00Z")
    -- In one-line mode the heading, with its time, starts the row.
    local st = state.bufs[buf]
    local row = table.concat(vim.tbl_map(function(c)
      return c[1]
    end, draw.message_line(st, st.rendered.messages[1], 40)))
    h.truthy(row:find("^#1/2 · You · " .. clock .. "  "), row)
    h.truthy(vim.fn.strdisplaywidth(row) <= 40, row)
    reset()
  end,
  ["show: widths don't depend on the window the cursor is in"] = function()
    reset()
    local turns = { { n = 1, prompt = string.rep("word ", 30), reply = "a\tb" } }
    show(turns, { focus = false })
    local function marks()
      local _, st = state.current()
      local buf = st.buf
      local all = vim.api.nvim_buf_get_extmarks(buf, require("eunoe.highlight").ns, 0, -1, { details = true })
      return vim.tbl_map(function(m)
        return { m[2], m[4].virt_text }
      end, all)
    end
    local before = marks()
    -- A narrow prompt that breaks lines at words.
    vim.wo.linebreak = true
    vim.wo.showbreak = "+++ "
    h.eq(vim.api.nvim_win_get_width(0), 19)
    show(turns, { focus = false })
    h.eq(marks(), before)
    vim.wo.linebreak = false
    vim.wo.showbreak = ""
    reset()
  end,
  ["show: lines wrap at the window's width when it is narrower than view.wrap"] = function()
    reset()
    local words = string.rep("word ", 40)
    local _, buf = show({ { n = 1, prompt = words, reply = "ok" } }, { wrap = 80, width = 40 })
    for _, l in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
      h.truthy(vim.fn.strdisplaywidth(l) <= 40 - 3, "too wide: " .. l)
    end
    reset()
  end,
  ["oneline: links to artifacts give way to the heading's icon, if it shows"] = function()
    local a = { title = "A", url = "https://x.test/a", at = 0 }
    local function previews(heading)
      reset()
      show({ { n = 1, reply = "Done.", artifacts = { a } }, { n = 2, artifacts = { a } } }, {
        mode = "oneline",
        heading = heading,
      })
      return vim.tbl_map(function(m)
        return vim.fn.foldtextresult(m.line)
      end, state.of().rendered.messages)
    end
    h.eq(previews({ format = "{n} · {artifacts}", icons = { artifact = "W" } }), {
      "1 · W  Done.",
      "2 · W  [Artifact: A]",
    })
    h.eq(previews({ format = "{n} · {artifacts}", icons = false }), { "1  [Artifact: A] Done.", "2  [Artifact: A]" })
    h.eq(previews({ format = "{n}" }), { "1  [Artifact: A] Done.", "2  [Artifact: A]" })
    reset()
  end,
  ["oneline: o folds every message to one line and back, the cursor stays"] = function()
    reset()
    local win, buf = show(TURNS, { speakers = h.speakers("Agent", { user = "U" }) })
    local st = state.bufs[buf]
    local hd = st.rendered.messages
    -- The first reply, inside its text.
    vim.api.nvim_win_set_cursor(win, { hd[2].line + 3, 0 })
    vim.cmd("normal o")
    h.eq(vim.wo[win].foldlevel, 0)
    st = state.bufs[buf]
    hd = st.rendered.messages
    for _, x in ipairs(hd) do
      h.eq(vim.fn.foldclosed(x.line), x.line, "message folded")
      h.eq(vim.fn.foldclosedend(x.line), x.stop)
    end
    h.eq(vim.fn.foldclosed(vim.fn.line(".")), hd[2].line, "cursor on the same message")
    local text = vim.fn.foldtextresult(hd[1].line)
    h.eq(text, "#1/2 · U You  First?", "the heading padded to the width of the reply's")
    local reply = vim.fn.foldtextresult(hd[2].line)
    h.truthy(reply:find("^#1/2 · Agent  a1 x+"), reply)
    h.truthy(vim.fn.strdisplaywidth(reply) <= 60, "fits the window: " .. reply)
    h.truthy(reply:find("…$"), reply)
    st.wrap = 40
    h.eq(vim.fn.strdisplaywidth(vim.fn.foldtextresult(hd[2].line)), 40, "capped at view.wrap")
    st.wrap = nil
    vim.cmd("normal j")
    h.eq(vim.fn.foldclosed(vim.fn.line(".")), hd[3].line, "j goes to the next message")
    vim.cmd("normal p")
    h.eq(vim.wo[win].foldlevel, 1)
    h.eq(vim.fn.line("."), hd[3].line, "back on the same message")
    local folds = h.folds(state.bufs[buf].rendered)
    h.eq(vim.fn.foldclosed(folds[1][1]), folds[1][1], "truncation folds closed again")
    h.eq(vim.fn.foldclosed(folds[#folds][1]), -1, "newest reply open again")
    reset()
  end,
  ["oneline: the mode survives a reload, zR and zM included"] = function()
    reset()
    local win = show(TURNS)
    vim.cmd("normal o")
    show(TURNS)
    h.eq(vim.wo[win].foldlevel, 0, "after R")
    vim.cmd("normal zR")
    show(TURNS)
    h.eq(state.mode(), "expanded", "zR kept, and reloaded as expanded")
    vim.cmd("normal zm")
    h.eq(state.mode(), "compact", "zm steps down to compact")
    vim.cmd("normal zM")
    h.eq(state.mode(), "oneline", "zM goes to one line")
    vim.cmd("normal p")
    h.eq(state.mode(), "compact", "p sets compact again")
    view.close()
    local win2 = show(TURNS)
    h.eq(state.mode(), "compact", "kept across closing")
    reset()
  end,
  ["modes: o, p and O set their mode; the current one's key does nothing"] = function()
    reset()
    local win = show(TURNS)
    h.eq(state.mode(), "compact")
    vim.cmd("normal O")
    h.eq(state.mode(), "expanded")
    local buf = vim.api.nvim_win_get_buf(win)
    for _, hd in ipairs(state.bufs[buf].rendered.messages) do
      h.eq(vim.fn.foldclosed(hd.line), -1, "everything open")
    end
    vim.cmd("normal O")
    h.eq(state.mode(), "expanded", "O again: still expanded")
    -- It doesn't scroll either.
    vim.fn.winrestview({ topline = 1 })
    vim.api.nvim_win_set_cursor(win, { 4, 0 })
    local before = vim.fn.winsaveview()
    vim.cmd("normal O")
    h.eq(vim.fn.winsaveview(), before, "O again: the view stays")
    vim.cmd("normal o")
    h.eq(state.mode(), "oneline")
    vim.cmd("normal o")
    h.eq(state.mode(), "oneline", "o again: still one-line")
    vim.cmd("normal p")
    h.eq(state.mode(), "compact", "p from one-line: compact")
    vim.cmd("normal O")
    h.eq(state.mode(), "expanded", "O from compact: expanded")
    vim.cmd("normal p")
    h.eq(state.mode(), "compact", "p from expanded: compact")
    reset()
  end,
  ["modes: switching at the end leaves no empty rows under it"] = function()
    reset()
    local turns = {}
    for i = 1, 20 do
      turns[i] = { n = i, prompt = "Question", reply = table.concat(h.long(10, "a"), "\n") }
    end
    turns[21] = { n = 21, prompt = "Last?", reply = "Short" }
    local win, buf = show(turns)
    for _, key in ipairs({ "O", "p", "o", "O", "o", "p", "zR", "zM", "zr", "zr", "zm", "zm" }) do
      vim.cmd("normal " .. key)
      local messages = state.bufs[buf].rendered.messages
      local last = messages[#messages]
      h.truthy(vim.fn.line(".") >= last.line, key .. ": the cursor is on the last message")
      local top = vim.fn.line("w0")
      local rows = vim.api.nvim_win_text_height(win, { start_row = top - 1 }).all
      h.truthy(rows >= vim.fn.winheight(win), key .. ": empty rows, only " .. rows .. " filled")
    end
    -- Away from the end, the message goes to the top.
    vim.cmd("normal p")
    vim.api.nvim_win_set_cursor(win, { state.bufs[buf].rendered.messages[5].line, 0 })
    vim.cmd("normal O")
    h.eq(vim.fn.line("w0"), state.bufs[buf].rendered.messages[5].line, "the message is at the top")
    reset()
  end,
  ["modes: compact renders cut lines, the rest is open in the other modes"] = function()
    reset()
    local win, buf = show(TURNS)
    h.truthy(#h.folds(state.bufs[buf].rendered) > 0, "compact folds")
    vim.cmd("normal O")
    h.eq(#h.folds(state.bufs[buf].rendered), 0, "expanded has no cut text")
    vim.cmd("normal p")
    h.truthy(#h.folds(state.bufs[buf].rendered) > 0, "back to compact folds the text again")
    reset()
  end,
  ["modes: view.mode is for the first open"] = function()
    reset()
    show(TURNS, { mode = "oneline" })
    h.eq(state.mode(), "oneline", "opens in view.mode")
    vim.cmd("normal zR")
    show(TURNS, { mode = "oneline" })
    h.eq(state.mode(), "expanded", "a reload keeps the mode, not view.mode")
    reset()
  end,
  ["modes: eunoe.mode() and :Eunoe mode"] = function()
    reset()
    local eunoe = require("eunoe")
    h.eq(eunoe.mode(), "compact", "closed: the mode it will open in")
    local win = show(TURNS)
    h.eq(eunoe.mode("expanded"), "expanded")
    h.eq(state.mode(), "expanded")
    vim.opt.rtp:prepend(h.root)
    vim.cmd("runtime plugin/eunoe.lua")
    vim.cmd("Eunoe mode oneline")
    h.eq(eunoe.mode(), "oneline")
    h.eq(vim.fn.getcompletion("Eunoe mode ", "cmdline"), { "compact", "expanded", "oneline" })
    h.eq(vim.fn.getcompletion("Eunoe m", "cmdline"), { "mode" })
    h.truthy(not pcall(eunoe.mode, "folded"), "unknown mode")
    reset()
  end,
  ["status: b:eunoe_status and User EunoeStatus follow the cursor and the mode"] = function()
    reset()
    local events = {}
    local id = vim.api.nvim_create_autocmd("User", {
      pattern = "EunoeStatus",
      callback = function(ev)
        events[#events + 1] = ev.data
      end,
    })
    local win, buf = show(TURNS, { session = { reader = "claude", id = "abc", label = "Claude Code" }, total = 5 })
    local st = vim.b[buf].eunoe_status
    h.eq(st.agent, "Claude Code")
    h.eq({ st.reader, st.session, st.turns, st.total, st.mode }, { "claude", "abc", 2, 5, "compact" })
    h.eq({ st.turn, st.role, st.speaker }, { 2, "reply", "Agent" }, "the cursor starts on the newest reply")
    h.eq(events[#events], st)
    local n = #events
    local hd = state.bufs[buf].rendered.messages
    vim.api.nvim_win_set_cursor(win, { hd[1].line, 0 })
    vim.api.nvim_exec_autocmds("CursorMoved", { buffer = buf })
    h.eq({ vim.b[buf].eunoe_status.turn, vim.b[buf].eunoe_status.role }, { 1, "prompt" })
    h.eq(#events, n + 1)
    vim.api.nvim_exec_autocmds("CursorMoved", { buffer = buf })
    h.eq(#events, n + 1, "no event when nothing changed")
    vim.cmd("normal zR")
    h.eq(vim.b[buf].eunoe_status.mode, "expanded", "zR refreshes the status")
    vim.cmd("normal o")
    h.eq(vim.b[buf].eunoe_status.mode, "oneline")
    h.eq(require("eunoe").status(), state.status())
    vim.api.nvim_del_autocmd(id)
    reset()
    h.eq(require("eunoe").status(), nil, "no split")
  end,
  ["show: a reload keeps the window eunoe was opened from"] = function()
    reset()
    local prev = vim.api.nvim_get_current_win()
    local _, buf = show(TURNS)
    show(TURNS)
    h.eq(state.bufs[buf].prev_win, prev)
    reset()
  end,
  ["show: focus = false leaves the cursor in the window it came from"] = function()
    reset()
    local prev = vim.api.nvim_get_current_win()
    local win, buf = show(TURNS, { focus = false })
    h.eq(vim.api.nvim_get_current_win(), prev)
    local hd = state.bufs[buf].rendered.messages
    h.eq(vim.api.nvim_win_get_cursor(win)[1], hd[#hd].line, "the split's cursor is on the newest reply")
    reset()
  end,
  ["auto_close: quitting the last other window quits, the rest doesn't"] = function()
    reset()
    local quits = 0
    local real = autoclose._quit
    autoclose._quit = function()
      quits = quits + 1
    end
    local ok, err = pcall(function()
      local function settle()
        vim.wait(50, function()
          return false
        end)
      end
      -- :q in the window eunoe was opened from: eunoe quits too.
      local main = vim.api.nvim_get_current_win()
      vim.cmd("vsplit")
      local other = vim.api.nvim_get_current_win()
      show(TURNS, { focus = false })
      vim.api.nvim_set_current_win(main)
      vim.cmd("quit")
      settle()
      h.eq(quits, 0, "another window is still open")
      vim.api.nvim_set_current_win(other)
      vim.cmd("quit")
      settle()
      h.eq(quits, 1, "only eunoe was left")
      -- :close and :only don't count, nor quitting eunoe itself.
      reset()
      vim.cmd("vsplit")
      show(TURNS, { focus = false })
      vim.cmd("close")
      settle()
      h.eq(quits, 1, ":close")
      local win = state.current()
      vim.api.nvim_set_current_win(win)
      vim.cmd("only")
      settle()
      h.eq(quits, 1, ":only")
      -- view.auto_close = false
      reset()
      show(TURNS, { focus = false, auto_close = false })
      vim.cmd("quit")
      settle()
      h.eq(quits, 1, "auto_close = false")
      -- With another tab page, only this tab page closes.
      reset()
      vim.cmd("tabnew")
      local tabs = #vim.api.nvim_list_tabpages()
      show(TURNS, { focus = false })
      vim.cmd("quit")
      settle()
      h.eq(#vim.api.nvim_list_tabpages(), tabs - 1, "the tab page closed")
      h.eq(quits, 1, "Neovim keeps running")
    end)
    autoclose._quit = real
    vim.cmd("silent! tabonly")
    reset()
    if not ok then
      error(err, 0)
    end
  end,
  ["keys: ]] and [[ jump between turns, q closes"] = function()
    reset()
    local win, buf = show(TURNS, { truncate = false })
    local hd = state.bufs[buf].rendered.messages
    vim.api.nvim_win_set_cursor(win, { 1, 0 })
    vim.cmd("normal ]]")
    h.eq(vim.api.nvim_win_get_cursor(win)[1], hd[3].line, "next turn's prompt")
    vim.cmd("normal [[")
    h.eq(vim.api.nvim_win_get_cursor(win)[1], hd[1].line)
    local last = vim.api.nvim_buf_line_count(buf)
    vim.api.nvim_win_set_cursor(win, { last, 0 })
    vim.cmd("normal 2[[")
    h.eq(vim.api.nvim_win_get_cursor(win)[1], hd[1].line, "a count")
    vim.cmd("normal 9]]")
    h.eq(vim.api.nvim_win_get_cursor(win)[1], hd[3].line, "a count past the end goes to the last turn")
    vim.cmd("normal q")
    h.eq(#vim.api.nvim_tabpage_list_wins(0), 1)
  end,
  ["log: :Eunoe log opens it read-only, at its end, in a window that :q closes alone"] = function()
    vim.opt.rtp:prepend(h.root)
    vim.cmd("runtime plugin/eunoe.lua")
    reset()
    local prev = vim.api.nvim_get_current_win()
    local editor = vim.api.nvim_get_current_buf()
    local path = vim.fn.tempname() .. ".jsonl"
    vim.fn.writefile({ "{}", "{}", "{}" }, path)
    local win = show(TURNS, { session = { reader = "test", id = "log", transcript = path } })
    vim.cmd("Eunoe log")
    local log = vim.api.nvim_get_current_win()
    h.truthy(log ~= prev and log ~= win, "a new window")
    h.eq(vim.api.nvim_win_get_buf(prev), editor, "the editor window keeps its buffer")
    h.eq(vim.api.nvim_buf_get_name(0), vim.uv.fs_realpath(path))
    h.eq({ vim.bo.readonly, vim.bo.modifiable, vim.bo.autoread }, { true, false, true })
    h.eq(vim.api.nvim_win_get_cursor(0)[1], 3, "at the end")
    h.eq(vim.api.nvim_win_get_width(log), vim.api.nvim_win_get_width(prev), "the editor window was split, not eunoe's")

    -- :q closes the log, not the editor, so auto_close stays out of it.
    local autoclose = require("eunoe.autoclose")
    local quit, quits = autoclose._quit, 0
    autoclose._quit = function()
      quits = quits + 1
    end
    vim.cmd("quit")
    vim.wait(20)
    autoclose._quit = quit
    h.eq(quits, 0)
    h.truthy(vim.api.nvim_win_is_valid(prev) and vim.api.nvim_win_is_valid(win), "the editor and the split stay")
    reset()
  end,
  ["log: :Eunoe log takes modifiers; without a log it says so"] = function()
    reset()
    vim.opt.rtp:prepend(h.root)
    vim.cmd("runtime plugin/eunoe.lua")
    local path = vim.fn.tempname() .. ".jsonl"
    vim.fn.writefile({ "{}" }, path)
    show(TURNS, { session = { reader = "test", id = "log", transcript = path } })
    vim.cmd("tab Eunoe log")
    h.eq(#vim.api.nvim_list_tabpages(), 2)
    h.eq(vim.api.nvim_buf_get_name(0), vim.uv.fs_realpath(path))
    vim.cmd("tabclose")
    local wins = #vim.api.nvim_tabpage_list_wins(0)
    vim.cmd("vertical Eunoe log")
    h.eq(#vim.api.nvim_tabpage_list_wins(0), wins + 1, "a new window")
    reset()

    local notify, got = vim.notify, nil
    vim.notify = function(msg)
      got = msg
    end
    show(TURNS)
    local ok, err = pcall(vim.cmd, "Eunoe log")
    vim.notify = notify
    h.truthy(ok, err)
    h.eq(got, "eunoe: the session has no log yet")
    reset()
  end,
  ["eunoe: :Eunoe end to end with a fake Claude Code parent"] = function()
    reset()
    local session = require("eunoe.session")
    local ctx
    session.context(function(c)
      ctx = c
    end)
    h.wait(function()
      return ctx ~= nil
    end)
    local ppid = ctx.chain[1]
    local root = vim.fn.tempname()
    vim.fn.mkdir(root .. "/sessions", "p")
    vim.fn.mkdir(root .. "/projects/p", "p")
    vim.fn.writefile({
      vim.json.encode({ pid = ppid, sessionId = "abc-123", cwd = ctx.cwd, procStart = ctx.procs[ppid].start }),
    }, ("%s/sessions/%d.json"):format(root, ppid))
    vim.fn.writefile(h.lines("claude/resumed.jsonl"), root .. "/projects/p/abc-123.jsonl")
    local old = vim.env.CLAUDE_CONFIG_DIR
    vim.env.CLAUDE_CONFIG_DIR = root
    local ok, err = pcall(function()
      vim.opt.rtp:prepend(h.root)
      vim.cmd("runtime plugin/eunoe.lua")
      require("eunoe.config").setup({})
      vim.cmd("Eunoe")
      h.wait(function()
        return state.current() ~= nil
      end)
      local buf = select(2, state.current()).buf
      h.eq(vim.api.nvim_buf_get_name(buf), "eunoe://claude/abc-123")
      local text = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
      h.truthy(text:find("#2/2 · You · .-\nsay hi again"), text)
      h.truthy(text:find("#2/2 · Claude · .-\nHi again!"), text)
      local groups = {}
      for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, require("eunoe.highlight").ns, 0, -1, { details = true })) do
        if m[4].hl_group then
          groups[m[4].hl_group] = true
        end
      end
      h.eq(
        groups,
        { EunoeHeading = true, EunoeUser = true, EunoeAgentClaude = true },
        "the headings, and the speakers' icons and names"
      )
      vim.cmd("Eunoe")
      h.eq(state.current(), nil, "second :Eunoe closes")
      -- After a /clear: the sessions file points at an id without transcript.
      vim.fn.writefile({
        vim.json.encode({ pid = ppid, sessionId = "fresh", cwd = ctx.cwd, procStart = ctx.procs[ppid].start }),
      }, ("%s/sessions/%d.json"):format(root, ppid))
      vim.cmd("Eunoe")
      h.wait(function()
        return state.current() ~= nil
      end)
      local buf2 = select(2, state.current()).buf
      h.eq(vim.api.nvim_buf_get_lines(buf2, 0, -1, false), { "_No conversation yet._" })
    end)
    vim.env.CLAUDE_CONFIG_DIR = old
    reset()
    if not ok then
      error(err, 0)
    end
  end,
  ["eunoe: no session found is a warning, not an error"] = function()
    reset()
    local old, notify = vim.env.CLAUDE_CONFIG_DIR, vim.notify
    local got
    vim.env.CLAUDE_CONFIG_DIR = vim.fn.tempname()
    vim.notify = function(msg, level)
      got = { msg = msg, level = level }
    end
    local ok, err = pcall(function()
      require("eunoe").open()
      h.wait(function()
        return got ~= nil
      end)
      h.eq(got.level, vim.log.levels.WARN)
      h.truthy(got.msg:find("no agent session found"), got.msg)
      h.eq(state.current(), nil)
    end)
    vim.env.CLAUDE_CONFIG_DIR, vim.notify = old, notify
    if not ok then
      error(err, 0)
    end
  end,
}
