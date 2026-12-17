--- Rendering: turns → the buffer's lines, and where each message is in
--- them. Nothing here touches windows or buffers.
local format = require("eunoe.format")
local text = require("eunoe.text")
local tpl = require("eunoe.heading")

local M = {}

---@class eunoe.Message
---@field turn integer Turn number.
---@field role "prompt"|"reply"
---@field line integer Its heading line (1-based).
---@field first integer First line of its text.
---@field last integer Last line of its text.
---@field stop integer The blank line after it; its fold in one-line mode is `line` to `stop`.
---@field fold integer? First line of its cut text, folded up to `last`.
---@field source string[] Its original lines.
---@field values table<string, string?> The values of its heading's template.
---@field icons { col: integer, text: string }[] The speaker's icon as virtual text, with its space: 0-based byte column and text.
---@field spans { [1]: integer, [2]: integer }[] Byte ranges of the heading's speaker-styled text.

---@class eunoe.Rendered
---@field lines string[]
---@field messages eunoe.Message[]
---@field info table<integer, { message: integer, src: integer, skip: integer, delta: integer }> Line of a message's text → its message and where in the source it comes from.
---@field formats table<string, string> The heading template of each role.
---@field field_widths table<string, integer> Widest shown text of each template field, by the field's template text (one-line padding).
---@field heading_width integer Widest heading with its numbers padded, in columns (one-line padding).

---@class eunoe.HeadingOpts
---@field format string|table? The heading template, or a `{ user, agent }` pair.
---@field pad boolean? In one-line mode, line the messages up (default true).

--- The values of a heading's template for one message of a turn. The time
--- is when the prompt was sent or the reply finished. Duration, model and
--- tokens are the reply's; the model goes without the agent's name in front
--- (`claude-opus-5-5` is `opus-5-5`), which the heading shows already.
---@param turn eunoe.Turn
---@param role "prompt"|"reply"
---@param name string
---@param icon string|false|nil
---@param total integer
---@return table<string, string?>
local function heading_values(turn, role, name, icon, total)
  local v = { n = tostring(turn.n), total = tostring(total), name = name, icon = icon or nil }
  if role == "prompt" then
    v.time = format.clock(turn.time)
  else
    -- Without a prompt, the turn's time is the reply's.
    v.time = format.clock(turn.reply_time or (not turn.prompt and turn.time or nil))
    v.duration = format.duration(turn.duration_ms)
    local prefix = name:lower() .. "-"
    v.model = turn.model and vim.startswith(turn.model, prefix) and turn.model:sub(#prefix + 1) or turn.model
    v.input = format.tokens(turn.input_tokens)
    v.output = format.tokens(turn.output_tokens)
  end
  return v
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

--- Render turns into lines and messages.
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
  local formats = {
    prompt = tpl.for_role(hopts.format, "user"),
    reply = tpl.for_role(hopts.format, "agent"),
  }
  local out = {
    lines = {},
    messages = {},
    info = {},
    formats = formats,
    field_widths = {},
    heading_width = 0,
  }
  local lines, messages = out.lines, out.messages
  local limit = opts.truncate and opts.truncate.lines
  local function add(l)
    lines[#lines + 1] = l
  end
  local function message(turn, role, body_text)
    local values = heading_values(turn, role, names[role], icons[role], total)
    local chunks, widths = tpl.render(formats[role], values)
    for src, w in pairs(widths) do
      out.field_widths[src] = math.max(out.field_widths[src] or 0, w)
    end
    local plain, drawn = tpl.without_icons(chunks)
    add(tpl.text(plain))
    local source = vim.split(body_text, "\n", { plain = true })
    local m = {
      turn = turn.n,
      role = role,
      line = #lines,
      source = source,
      values = values,
      icons = drawn,
      spans = tpl.spans(plain),
    }
    messages[#messages + 1] = m
    local body, info = text.wrap(source, opts.wrap)
    if merges(body[1]) then
      add("")
    end
    m.first, m.last = #lines + 1, #lines + #body
    for i, l in ipairs(body) do
      add(l)
      info[i].message = #messages
      out.info[#lines] = info[i]
    end
    local keep = limit and text.cut(body, limit)
    m.fold = keep and m.first + keep or nil
    add("")
    m.stop = #lines
  end

  if #turns == 0 then
    add("_No conversation yet._")
    return out
  end
  if opts.total and opts.total > #turns then
    add(("_The last %d of %d turns. `:Eunoe all` shows all of them._"):format(#turns, opts.total))
    add("")
  end
  for _, turn in ipairs(turns) do
    if turn.prompt then
      message(turn, "prompt", turn.prompt)
    end
    local reply = turn.reply or "_(no reply)_"
    if turn.interrupted then
      reply = reply .. "\n\n_(interrupted)_"
    end
    message(turn, "reply", reply)
  end
  -- Padding the numbers can make another heading the widest, so measure the
  -- padded headings, once all field widths are known.
  for _, m in ipairs(messages) do
    local padded = tpl.text((tpl.render(formats[m.role], m.values, out.field_widths)))
    out.heading_width = math.max(out.heading_width, text.width(padded))
  end
  return out
end

--- The message at a line: the last one whose heading is at or above it.
---@param rendered eunoe.Rendered
---@param lnum integer
---@return eunoe.Message? message, integer? index
function M.message_at(rendered, lnum)
  local all = rendered.messages
  local lo, hi = 1, #all
  while lo <= hi do
    local mid = math.floor((lo + hi) / 2)
    if all[mid].line <= lnum then
      lo = mid + 1
    else
      hi = mid - 1
    end
  end
  if hi > 0 then
    return all[hi], hi
  end
end

return M
