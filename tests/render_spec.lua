local h = require("helpers")
local format = require("eunoe.format")
local render = require("eunoe.render")

local TURNS = {
  { n = 1, prompt = "First?", reply = table.concat(h.long(10, "a"), "\n") },
  { n = 2, prompt = table.concat(h.long(6, "p"), "\n"), reply = table.concat(h.long(10, "b"), "\n") },
}

return {
  ["render: wrapped paragraphs can be truncated; messages keep the original text"] = function()
    local para = string.rep("word ", 100) -- one 500-character line
    local r = render.render({ { n = 1, prompt = "x", reply = para } }, { truncate = { lines = 2 }, wrap = 40 })
    h.eq(#h.folds(r), 1)
    h.eq(r.messages[2].source, { para })
    for _, l in ipairs(r.lines) do
      h.truthy(#l <= 40, "line too long: " .. l)
    end
    local plain = render.render({ { n = 1, prompt = "x", reply = para } }, { truncate = { lines = 2 } })
    h.eq(#h.folds(plain), 0, "one long line can't be folded without wrapping")
  end,
  ["render: headings, blank lines, no fold without truncation"] = function()
    local r = render.render({ { n = 1, prompt = "Hi", reply = "Hello\nthere" } }, { truncate = false })
    h.eq(r.lines, { "#1/1 · You", "Hi", "", "#1/1 · Agent", "Hello", "there", "" })
    local got = vim.tbl_map(function(m)
      return { m.turn, m.role, m.line, m.first, m.last, m.stop }
    end, r.messages)
    h.eq(got, { { 1, "prompt", 1, 2, 2, 3 }, { 1, "reply", 4, 5, 6, 7 } })
    h.eq(h.folds(r), {})
    h.eq(r.messages[2].source, { "Hello", "there" })
  end,
  ["render: note when older turns are left out"] = function()
    local r = render.render({ { n = 9, prompt = "Hi", reply = "Yo" } }, { truncate = false, total = 9 })
    h.eq(r.lines[1], "_The last 1 of 9 turns. `:Eunoe all` shows all of them._")
    h.eq(r.messages[1].line, 3)
  end,
  ["render: no prompt, no reply, interrupted, empty"] = function()
    local r = render.render(
      { { n = 1, reply = "Orphan" }, { n = 2, prompt = "Go", interrupted = true } },
      { truncate = false }
    )
    h.eq(r.lines, {
      "#1/2 · Agent",
      "Orphan",
      "",
      "#2/2 · You",
      "Go",
      "",
      "#2/2 · Agent",
      "_(no reply)_",
      "",
      "_(interrupted)_",
      "",
    })
    h.eq(render.render({}, { truncate = false }).lines, { "_No conversation yet._" })
  end,
  ["render: folds of long messages"] = function()
    local r = render.render(TURNS, { truncate = { lines = 4 } })
    -- The one-line prompt isn't folded; the two long replies and the
    -- six-line prompt are.
    h.eq(h.folds(r), {
      { r.messages[2].first + 4, r.messages[2].first + 9 },
      { r.messages[3].first + 4, r.messages[3].first + 5 },
      { r.messages[4].first + 4, r.messages[4].first + 9 },
    })
  end,
  ["render: no folds without a line limit, text wraps at the width given"] = function()
    local r = render.render(
      { { n = 1, prompt = "x", reply = string.rep("word ", 20) } },
      { truncate = false, wrap = 20 }
    )
    h.eq(h.folds(r), {})
    for _, l in ipairs(r.lines) do
      h.truthy(vim.fn.strdisplaywidth(l) <= 20, "wrapped: " .. l)
    end
    h.truthy(#r.lines > 5, "the reply wrapped over several lines")
  end,
  ["render: the agent's heading name, Agent by default"] = function()
    local r = render.render(
      { { n = 3, prompt = "Hi", reply = "Hello" } },
      { truncate = false, speakers = h.speakers("Claude") }
    )
    h.eq(r.lines[1], "#3/3 · You")
    h.eq(r.lines[4], "#3/3 · Claude")
  end,
  ["render: the heading format comes from the options"] = function()
    local turns = {}
    for n = 1, 3 do
      turns[#turns + 1] = { n = n, prompt = "p" .. n, reply = "r" .. n }
    end
    local function first_heading(r)
      return r.lines[r.messages[1].line]
    end
    local fmt = { format = "{n} / {total} · {name}" }
    h.eq(first_heading(render.render(turns, { truncate = false, heading = fmt })), "1 / 3 · You")
    local shown = render.render({ turns[3] }, { truncate = false, heading = fmt, total = 3 })
    h.eq(first_heading(shown), "3 / 3 · You", "the total counts every turn, also when only the last are shown")
  end,
  ["render: the reply's duration, model and tokens, and the prompt's time"] = function()
    local turn = {
      n = 1,
      prompt = "Hi",
      reply = "Yo",
      time = "2026-11-11T09:30:00Z",
      reply_time = "2026-11-11T09:33:00Z",
      duration_ms = 192000,
      model = "claude-opus-5-5",
      input_tokens = 21200,
      output_tokens = 240,
    }
    local r = render.render({ turn }, {
      truncate = false,
      speakers = h.speakers("Claude"),
      heading = { format = "{time} · {duration} · {model} · {input} in · {output} out" },
    })
    h.eq(r.lines[1], format.clock("2026-11-11T09:30:00Z"))
    h.eq(r.lines[4], format.clock("2026-11-11T09:33:00Z") .. " · 3m 12s · opus-5-5 · 21.2k in · 240 out")
    turn.model = "other-model"
    r = render.render({ turn }, { truncate = false, speakers = h.speakers("Claude"), heading = { format = "{model}" } })
    h.eq(r.lines[4], "other-model", "only the agent's own name goes")
  end,
  ["render: a blank line after the heading where the message would merge with it"] = function()
    local function second(reply)
      return render.render({ { n = 1, reply = reply } }, { truncate = false }).lines[2]
    end
    h.eq(second("Text"), "Text")
    h.eq(second("- item"), "- item")
    h.eq(second("1. first"), "1. first")
    h.eq(second("```lua\nx\n```"), "```lua")
    h.eq(second("| a | b |\n|---|---|"), "| a | b |")
    for _, merging in ipairs({ "---", "===", "    code()", "\tcode()", "3. third" }) do
      h.eq(second(merging), "", merging)
    end
    local r = render.render({ { n = 1, reply = "---\nmore" } }, { truncate = false })
    h.eq(r.messages[1].first, 3, "the message starts after the blank line")
  end,
  ["message_at: the message at a line"] = function()
    local r = render.render(TURNS, { truncate = false, total = 3 })
    h.eq(render.message_at(r, 1), nil, "the note above the first heading")
    local hd = r.messages
    h.eq((render.message_at(r, hd[1].line)), hd[1])
    h.eq((render.message_at(r, hd[2].line - 1)), hd[1], "the gap belongs to the message above")
    h.eq((render.message_at(r, hd[4].line + 3)), hd[4])
  end,
}
