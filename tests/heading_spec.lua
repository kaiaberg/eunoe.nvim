local h = require("helpers")
local tpl = require("eunoe.heading")

--- The text of a rendered template.
local function text(fmt, values, pad)
  return (tpl.text((tpl.render(fmt, values, pad))))
end

local ALL = { n = "4", total = "10", name = "You", icon = "I", time = "09:30", duration = "3m 12s" }

return {
  ["heading: placeholders fill in, plain text stays as written"] = function()
    h.eq(text("{n} of {total}", ALL), "4 of 10")
    h.eq(text("#{n}/{total} · {name}", ALL), "#4/10 · You")
    h.eq(text("{n}", ALL), "4")
  end,
  ["heading: a field whose placeholders are all empty is left out with its separator"] = function()
    h.eq(text("#{n}/{total} · {icon} {name} · {time}", { n = "4", total = "10", name = "You" }), "#4/10 · You")
    h.eq(
      text("#{n}/{total} · {icon} {name} · {time}", { n = "4", total = "10", name = "You", time = "" }),
      "#4/10 · You"
    )
    h.eq(text("{time} · {duration}", ALL), "09:30 · 3m 12s")
    h.eq(text("{time} · {duration}", { duration = "3s" }), "3s")
    h.eq(text("{time} · {duration}", {}), "", "nothing shown")
  end,
  ["heading: a literal field is always shown"] = function()
    h.eq(text("hello · {time}", {}), "hello")
    h.eq(text("{n} · {time} · end", { n = "1" }), "1 · end")
  end,
  ["heading: the separator is a field boundary, not a character inside a field"] = function()
    h.eq(text("{n}·{name}", ALL), "4 · You", "spaces around the separator are added")
  end,
  ["heading: edge spaces of a field go, inner ones stay"] = function()
    h.eq(text("  {icon}   {name}  ", { name = "You" }), "You")
    h.eq(text("{name}  {duration}", { name = "You", duration = "3s" }), "You  3s")
  end,
  ["heading: **bold** and the icon and name are speaker-styled, the rest is plain"] = function()
    local chunks = tpl.render("#{n} · {icon} {name} · **{time}**", ALL)
    local spans = tpl.spans(chunks)
    -- "#4 · I You · 09:30" (the · is two bytes): icon, name, time.
    h.eq(tpl.text(chunks), "#4 · I You · 09:30")
    h.eq(spans, { { 6, 7 }, { 8, 11 }, { 15, 20 } })
    h.eq(tpl.spans(tpl.render("#{n}", ALL)), {}, "plain text has no span")
  end,
  ["heading: a bold span can wrap a placeholder with text around it"] = function()
    local chunks = tpl.render("**#{n}** of {total}", ALL)
    h.eq(tpl.text(chunks), "#4 of 10")
    h.eq(tpl.spans(chunks), { { 0, 2 } })
  end,
  ["heading: numeric fields pad on the left, the others don't pad"] = function()
    local pad = { ["#{n}/{total}"] = 6, ["{name}"] = 8 }
    h.eq(text("#{n}/{total} · {name}", ALL, pad), " #4/10 · You")
  end,
  ["heading: padding leaves an empty field out"] = function()
    local chunks, widths = tpl.render("#{n} · {time}", { n = "4" }, { ["#{n}"] = 6, ["{time}"] = 5 })
    h.eq(tpl.text(chunks), string.rep(" ", 4) .. "#4")
    h.eq(widths, { ["#{n}"] = 2 }, "unpadded widths of the fields shown")
  end,
  ["heading: the icon comes out of the text, with the space next to it"] = function()
    local function split(fmt)
      local chunks, icons = tpl.without_icons((tpl.render(fmt, ALL)))
      return { tpl.text(chunks), icons }
    end
    -- Columns are bytes; the · is two.
    h.eq(split("#{n} · {icon} {name} · {time}"), { "#4 · You · 09:30", { { col = 6, text = "I " } } })
    h.eq(split("{icon} {name}"), { "You", { { col = 0, text = "I " } } })
    h.eq(split("{name} {icon}"), { "You", { { col = 3, text = " I" } } })
    h.eq(split("{name} {icon} · {n}"), { "You · 4", { { col = 4, text = "I " } } })
    h.eq(split("{n} · {icon} · {name}"), { "4 · You", { { col = 5, text = "I · " } } }, "a field of its own")
    h.eq(split("{n} · {icon}"), { "4", { { col = 1, text = " · I" } } })
    h.eq(split("{icon}"), { "", { { col = 0, text = "I" } } })
    h.eq(split("{name}"), { "You", {} })
  end,
  ["heading: unknown placeholders are reported"] = function()
    h.eq(tpl.unknown("{n} {nope} {time} {nope}"), { "nope" })
    h.eq(tpl.unknown("{foo_bar} {in-put} {}"), { "foo_bar", "in-put", "" }, "anything in braces")
    h.eq(tpl.unknown("{n} {total} {icon} {name} {time} {duration} {artifacts} {.message.model} {.a_b-c}"), {})
    h.eq(tpl.unknown("{model} {record} {.} {.a.} {.a..b} {a.b}"), { "model", "record", ".", ".a.", ".a..b", "a.b" })
  end,
  ["heading: optional [groups] go when their placeholders are empty"] = function()
    h.eq(text("{name} [{duration}]", { name = "Claude", duration = "3s" }), "Claude [3s]")
    h.eq(text("{name} [{duration}]", { name = "You" }), "You")
    h.eq(text("{name} [{duration}] · {time}", { name = "You", time = "09:30" }), "You · 09:30")
    h.eq(text("[{n} of {total}]", { n = "1", total = "3" }), "[1 of 3]")
    h.eq(text("[plain]", {}), "[plain]", "a group without placeholders is always shown")
    h.eq(text("[{duration}]", {}), "", "the field goes with its group")
  end,
  ["heading: a path shows a value of the message's record"] = function()
    local values = {
      name = "Claude",
      record = {
        type = "assistant",
        gitBranch = "main",
        message = { model = "opus", usage = { output = 93 }, none = vim.NIL },
      },
    }
    h.eq(text("{.type} {.gitBranch} {.message.model}", values), "assistant main opus")
    h.eq(text("{name} [{.message.model}] · {.message.usage.output} out", values), "Claude [opus] · 93 out")
    h.eq(text("{name} · {.nope} · {.type.x} · {.message} · {.message.none} · {.no.pe}", values), "Claude")
    h.eq(text("{name} [{.message.model}]", { name = "You" }), "You", "no record")
    h.eq(text("{name} · {record}", values), "Claude", "an unknown name is empty")
    h.eq(text("{.text}", { record = { text = " two\nlines\t" } }), "two lines", "a heading is one line")
    h.eq(tpl.spans((tpl.render("{name} **{.type}**", values))), { { 0, 6 }, { 7, 16 } })
  end,
  ["heading: an unmatched ] is text"] = function()
    h.eq(text("{n}]", { n = "2" }), "2]")
  end,
  ["heading: role formats: a string is both, a table gives each role its own"] = function()
    h.eq(tpl.for_role("{n}", "user"), "{n}")
    h.eq(tpl.for_role("{n}", "agent"), "{n}")
    h.eq(tpl.for_role({ agent = "A{n}" }, "agent"), "A{n}")
    h.eq(tpl.for_role({ agent = "A{n}" }, "user"), tpl.DEFAULTS.user, "missing role: the default")
    h.eq(tpl.for_role(nil, "agent"), tpl.DEFAULTS.agent)
    h.truthy(tpl.valid({ user = "{n}" }))
    h.truthy(not tpl.valid({ reply = "{n}" }))
    h.truthy(not tpl.valid({ user = "{nope}" }))
    h.truthy(not tpl.valid(3))
  end,
  ["heading: the default is the number, the icon and the name, then the time"] = function()
    h.eq(tpl.DEFAULTS.user, "#{n}/{total} · {icon} {name} · {time}")
    h.eq(
      tpl.DEFAULTS.agent,
      "#{n}/{total} · {icon} {name} [{.message.model}] · {artifacts} · ⏱ {duration} · {time}"
    )
  end,
}
