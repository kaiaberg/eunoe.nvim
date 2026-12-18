local h = require("helpers")
local claude = require("eunoe.readers.claude")

local function parse(name)
  return claude.parse(h.lines("claude/" .. name))
end

--- Turns as { prompt, reply } pairs, for compact comparisons.
local function pairs_of(turns)
  return vim.tbl_map(function(t)
    return { t.prompt, t.reply }
  end, turns)
end

return {
  ["plain: replies join text blocks, skip thinking, tool calls and results"] = function()
    local turns = parse("plain.jsonl")
    h.eq(pairs_of(turns), {
      { "Explain the parser.", "Let me look at it.\n\nIt walks the chain." },
      { "Thanks!\nTwo lines.", "You're welcome." },
    })
    h.eq(turns[1].n, 1)
    h.eq(turns[2].n, 2)
    h.eq(turns[1].time, "2026-11-11T10:00:00.000Z")
  end,
  ["plain: tool output never reaches a turn"] = function()
    for _, t in ipairs(parse("plain.jsonl")) do
      h.truthy(not (t.prompt or ""):find("secret") and not (t.reply or ""):find("secret"), "tool output leaked")
    end
  end,
  ["plain: stats count records, invalid lines and unknown types"] = function()
    local _, stats = parse("plain.jsonl")
    h.eq(stats, { records = 13, invalid = 1, unknown = { ["brand-new-record"] = 1 } })
  end,
  ["rewound: only the active branch"] = function()
    h.eq(pairs_of(parse("rewound.jsonl")), {
      { "First prompt", "First reply" },
      { "Prompt after rewind", "Reply after rewind" },
    })
  end,
  ["compacted: follows logicalParentUuid, skips the summary"] = function()
    h.eq(pairs_of(parse("compacted.jsonl")), {
      { "Before compaction", "Old reply" },
      { "After compaction", "New reply" },
    })
  end,
  ["injected: commands, ! output, reminders, images, interrupts"] = function()
    local turns = parse("injected.jsonl")
    h.eq(pairs_of(turns), {
      { "/handoff resume", "Resuming from the handoff." },
      { "[Image #1] What's in this image?", "A cat." },
      { "Write a long essay", "Once upon" },
      { "<div> is not a tag Claude Code adds", "Right." },
    })
    h.eq(turns[1].command, true)
    h.eq(turns[2].command, nil)
    h.eq(turns[3].interrupted, true)
    h.eq(turns[4].interrupted, nil)
  end,
  ["after /clear: the /clear record is not a turn"] = function()
    h.eq(pairs_of(parse("after-clear.jsonl")), { { "say bye", "Bye! 👋" } })
  end,
  ["resumed: turns before and after /resume, in order"] = function()
    local turns, stats = parse("resumed.jsonl")
    h.eq(pairs_of(turns), {
      { "say hi", "Hi! What would you like to work on?" },
      { "say hi again", "Hi again!" },
    })
    h.eq(stats.unknown, {})
    h.eq(stats.invalid, 0)
  end,
  ["parse accepts a string and blank lines"] = function()
    local text = table.concat(h.lines("claude/rewound.jsonl"), "\n") .. "\n\n"
    local turns, stats = claude.parse(text)
    h.eq(#turns, 2)
    h.eq(stats.invalid, 0)
  end,
  ["empty transcript: no turns"] = function()
    local turns, stats = claude.parse({})
    h.eq(turns, {})
    h.eq(stats, { records = 0, invalid = 0, unknown = {} })
  end,
  ["a reply without a prompt starts its own turn"] = function()
    local turns = claude.parse({
      '{"type":"assistant","uuid":"r1","parentUuid":null,"message":{"content":[{"type":"text","text":"Orphan"}]}}',
    })
    h.eq(pairs_of(turns), { { nil, "Orphan" } })
  end,
  ["a message that isn't an object costs only its record"] = function()
    for _, bad in ipairs({ "true", "42", '"text"', "[1,2]" }) do
      local turns = claude.parse({
        '{"type":"user","uuid":"u1","parentUuid":null,"message":{"role":"user","content":"Hi"}}',
        '{"type":"assistant","uuid":"r1","parentUuid":"u1","message":{"content":[{"type":"text","text":"Yo"}]}}',
        '{"type":"assistant","uuid":"r2","parentUuid":"r1","message":' .. bad .. "}",
        '{"type":"user","uuid":"u2","parentUuid":"r2","message":' .. bad .. "}",
      })
      h.eq(pairs_of(turns), { { "Hi", "Yo" } }, bad)
    end
  end,
  ["a parentUuid cycle doesn't hang"] = function()
    local turns = claude.parse({
      '{"type":"user","uuid":"a","parentUuid":"b","message":{"content":"A"}}',
      '{"type":"assistant","uuid":"b","parentUuid":"a","message":{"content":[{"type":"text","text":"B"}]}}',
    })
    h.eq(pairs_of(turns), { { "A", "B" } })
  end,
  ["read: parses a file asynchronously"] = function()
    local got
    claude.read(h.fixture("claude/resumed.jsonl"), function(turns, stats)
      got = { turns = turns, stats = stats }
    end)
    h.wait(function()
      return got ~= nil
    end)
    h.eq(#got.turns, 2)
    h.eq(got.stats.invalid, 0)
  end,
  ["read: a missing file reports ENOENT"] = function()
    local got
    claude.read(h.fixture("claude/does-not-exist.jsonl"), function(turns, err)
      got = { turns = turns, err = err }
    end)
    h.wait(function()
      return got ~= nil
    end)
    h.eq(got.turns, nil)
    h.truthy(tostring(got.err):find("^ENOENT"), "expected ENOENT, got " .. tostring(got.err))
  end,
  -- As Claude Code writes it: the duration hangs off the stop hook's record,
  -- and for the newest turn no user or assistant record follows them.
  ["turns: the newest turn's duration, behind a stop hook; when the reply finished"] = function()
    local function reply(uuid, parent, time)
      local content = { { type = "text", text = uuid } }
      return vim.json.encode({
        type = "assistant",
        uuid = uuid,
        parentUuid = parent,
        timestamp = time,
        message = { content = content },
      })
    end
    local function system(uuid, parent, subtype, ms)
      return vim.json.encode({ type = "system", subtype = subtype, uuid = uuid, parentUuid = parent, durationMs = ms })
    end
    local function prompt(uuid, parent, time)
      return vim.json.encode({
        type = "user",
        uuid = uuid,
        parentUuid = parent,
        timestamp = time,
        message = { content = uuid },
      })
    end
    local turns = claude.parse({
      prompt("u1", nil, "2026-11-11T10:00:00Z"),
      reply("a1", "u1", "2026-11-11T10:00:05Z"),
      system("h1", "a1", "stop_hook_summary"),
      system("d1", "h1", "turn_duration", 5000),
      prompt("u2", "d1", "2026-11-11T10:10:00Z"),
      reply("a2", "u2", "2026-11-11T10:10:03Z"),
      reply("a3", "a2", "2026-11-11T10:10:07Z"),
      system("h2", "a3", "stop_hook_summary"),
      system("d2", "h2", "turn_duration", 7000),
    })
    h.eq({ turns[1].duration_ms, turns[2].duration_ms }, { 5000, 7000 })
    h.eq({ turns[1].reply_time, turns[2].reply_time }, { "2026-11-11T10:00:05Z", "2026-11-11T10:10:07Z" })
  end,
  ["turns: duration, and the records of the prompt and the reply"] = function()
    local function user(uuid, content)
      return { type = "user", uuid = uuid, message = { role = "user", content = content }, gitBranch = uuid }
    end
    local function assistant(uuid, parent, block)
      return { type = "assistant", uuid = uuid, parentUuid = parent, message = { model = uuid, content = { block } } }
    end
    local result = user("r1", { { type = "tool_result", content = "ok" } })
    result.parentUuid = "a1"
    local turns = claude.parse(vim.tbl_map(vim.json.encode, {
      user("u1", "Hi"),
      assistant("a1", "u1", { type = "tool_use", name = "Bash" }),
      result,
      assistant("a2", "r1", { type = "text", text = "Done" }),
      { type = "system", subtype = "turn_duration", uuid = "d1", parentUuid = "a2", durationMs = 3000 },
    }))
    h.eq(#turns, 1)
    h.eq(turns[1].duration_ms, 3000)
    h.eq(turns[1].prompt_record.gitBranch, "u1", "the prompt, not the tool result")
    h.eq(turns[1].reply_record.message.model, "a2", "the reply's last record")
  end,
  ["artifacts: the last version per turn, where it was published; failures and other actions left out"] = function()
    local URL = "https://claude.ai/artifact/"
    local records, parent = {}, nil
    local function add(rec, off_chain)
      rec.uuid, rec.parentUuid = "r" .. #records + 1, parent
      records[#records + 1] = vim.json.encode(rec)
      if not off_chain then
        parent = rec.uuid
      end
    end
    local function prompt(text)
      add({ type = "user", message = { content = text } })
    end
    local function say(text)
      add({ type = "assistant", message = { content = { { type = "text", text = text } } } })
    end
    local function call(id, name)
      local block = { type = "tool_use", id = id, name = name or "Artifact" }
      add({ type = "assistant", message = { content = { block } } })
    end
    local function result(id, text, data, o)
      o = o or {}
      local block = { type = "tool_result", tool_use_id = id, content = text, is_error = o.error }
      add({ type = "user", message = { content = { block } }, toolUseResult = data }, o.off_chain)
    end
    local function page(key, seq)
      return { url = URL .. key, title = "Page " .. key, seq = seq, version = "17-ab", path = "/tmp/" .. key .. ".html" }
    end

    prompt("Make a page")
    say("On it.")
    call("c0")
    result("c0", "Quickstart. Types: " .. URL .. "template", { quickstart = {} })
    call("c1")
    result("c1", "Published", page("a", 1))
    say("Fixing a typo.")
    call("c2")
    result("c2", "Published", page("a", 2))
    call("c3")
    result("c3", "Published /tmp/x.html at " .. URL .. "x (Version 1, version id 1-a)", "Error: no", { error = true })
    say("Done.")

    -- Results without data; of the parallel calls, one result is off the chain.
    prompt("Two more")
    call("c4")
    call("c5")
    result(
      "c4",
      "Published /my files/b.html at " .. URL .. "b (Version 3, version id 1-a)\n\nStored",
      nil,
      { off_chain = true }
    )
    result("c5", { { type = "text", text = "Published /tmp/c.html at " .. URL .. "c (Version 1, version id 1-a)" } })
    add({ type = "frame-link", frameUrl = URL .. "c", title = "Page c" }, true)

    prompt("Another tool")
    call("c6", "Bash")
    result("c6", "Published /tmp/d.html at " .. URL .. "d (Version 1, version id 1-a)")
    say("No page.")

    local turns = claude.parse(records)
    h.eq(pairs_of(turns), {
      { "Make a page", "On it.\n\nFixing a typo.\n\nDone." },
      { "Two more" },
      { "Another tool", "No page." },
    })
    h.eq(turns[1].artifacts, {
      { title = "Page a", url = URL .. "a", version = 2, path = "/tmp/a.html", at = #"On it.\n\nFixing a typo." },
    })
    h.eq(turns[2].artifacts, {
      { title = "b.html", url = URL .. "b", version = 3, path = "/my files/b.html", at = 0 },
      { title = "Page c", url = URL .. "c", version = 1, path = "/tmp/c.html", at = 0 },
    })
    h.eq(turns[3].artifacts, nil)
  end,
  ["artifacts: a parallel call off the chain, behind its message's text"] = function()
    local function assistant(uuid, parent, block)
      return { type = "assistant", uuid = uuid, parentUuid = parent, message = { id = "m1", content = { block } } }
    end
    local function result(uuid, parent, id, key)
      local text = ("Published /tmp/%s.html at https://x.test/%s (Version 1, version id 1-a)"):format(key, key)
      local block = { type = "tool_result", tool_use_id = id, content = text }
      return { type = "user", uuid = uuid, parentUuid = parent, message = { content = { block } } }
    end
    -- The next message continues from the first call's result.
    local turns = claude.parse(vim.tbl_map(vim.json.encode, {
      { type = "user", uuid = "u1", message = { content = "Go" } },
      assistant("a1", "u1", { type = "text", text = "Two pages." }),
      assistant("a2", "a1", { type = "tool_use", id = "c1", name = "Artifact" }),
      assistant("a3", "a2", { type = "tool_use", id = "c2", name = "Artifact" }),
      result("r2", "a3", "c2", "b"),
      result("r1", "a2", "c1", "a"),
      { type = "assistant", uuid = "a4", parentUuid = "r1", message = { id = "m2", content = "Done." } },
    }))
    local got = vim.tbl_map(function(a)
      return { a.title, a.at }
    end, turns[1].artifacts)
    h.eq(got, { { "a.html", #"Two pages." }, { "b.html", #"Two pages." } })
  end,
  ["turns: without a reply or a duration the fields are nil"] = function()
    local turns = claude.parse({
      vim.json.encode({ type = "user", uuid = "u1", message = { role = "user", content = "Hi" } }),
    })
    h.eq({ turns[1].duration_ms, turns[1].reply_record }, {})
  end,
}
