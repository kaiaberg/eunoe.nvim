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
---@field folds eunoe.Fold[] The folds of its cut text. Links to artifacts stay out of them, so there can be several.
---@field source string[] Its original lines.
---@field values table<string, string?> The values of its heading's template.
---@field icons { col: integer, text: string }[] The heading's icons as virtual text, with their spaces: 0-based byte column and text.
---@field spans { [1]: integer, [2]: integer }[] Byte ranges of the heading's speaker-styled text.
---@field links table<integer, boolean> The lines of `source` that are links to artifacts.

---@class eunoe.Fold
---@field first integer
---@field last integer
---@field links integer How many of the message's links come before it: the same fold at any width.

---@class eunoe.Rendered
---@field lines string[]
---@field messages eunoe.Message[]
---@field info table<integer, { message: integer, src: integer, skip: integer, delta: integer }> Line of a message's text → its message and where in the source it comes from.
---@field formats table<string, string> The heading template of each role.
---@field field_widths table<string, integer> Widest shown text of each template field, by the field's template text (one-line padding).
---@field heading_width integer Widest heading with its numbers padded, in columns (one-line padding).

---@class eunoe.HeadingOpts
---@field format string|table? The heading template, or a `{ user, agent }` pair.
---@field icons { artifact: string? }|false|nil

--- The values of a heading's template for one message of a turn. The time
--- is when the prompt was sent or the reply finished, the duration is the
--- reply's. `record` is the message's raw record, for paths.
---@param turn eunoe.Turn
---@param role "prompt"|"reply"
---@param speaker eunoe.Speaker
---@param total integer
---@param artifact_icon string|false|nil
---@return table
local function heading_values(turn, role, speaker, total, artifact_icon)
  local v = { n = tostring(turn.n), total = tostring(total), name = speaker.name, icon = speaker.icon or nil }
  if role == "prompt" then
    v.time = format.clock(turn.time)
    v.record = turn.prompt_record
  else
    -- Without a prompt, the turn's time is the reply's.
    v.time = format.clock(turn.reply_time or (not turn.prompt and turn.time or nil))
    v.duration = format.duration(turn.duration_ms)
    v.record = turn.reply_record
    local count = turn.artifacts and #turn.artifacts or 0
    if count > 0 and artifact_icon and artifact_icon ~= "" then
      v.artifacts = count > 1 and ("%s %d"):format(artifact_icon, count) or artifact_icon
    end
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

--- An artifact as a Markdown link, on one line.
---@param a eunoe.Artifact
---@return string
local function artifact_link(a)
  local title = vim.trim((a.title:gsub("%s+", " "))):gsub("[%[%]\\]", "\\%0")
  return ("[Artifact: %s%s](%s)"):format(title, a.version and (" · v%d"):format(a.version) or "", a.url)
end

--- A reply with links to its artifacts, each a paragraph where the agent
--- published it.
---@param reply string?
---@param artifacts eunoe.Artifact[]
---@return string
---@return table<integer, boolean> links The lines that are links.
local function with_artifacts(reply, artifacts)
  reply = reply or ""
  local lines, links, from = {}, {}, 1
  local function add(part)
    if #lines > 0 then
      lines[#lines + 1] = ""
    end
    vim.list_extend(lines, vim.split(part, "\n", { plain = true }))
  end
  local function add_text(to)
    local part = reply:sub(from, to):gsub("^\n+", "")
    if part ~= "" then
      add(part)
    end
    from = math.max(from, to + 1)
  end
  for _, a in ipairs(artifacts) do
    add_text(a.at or #reply)
    add(artifact_link(a))
    links[#lines] = true
  end
  add_text(#reply)
  return table.concat(lines, "\n"), links
end

--- The folds of a message's cut text: from line `from` of its body to the
--- end, without the links to artifacts. Blank lines alone aren't folded.
---@param body string[]
---@param info { src: integer }[] The source line of each body line.
---@param links table<integer, boolean> The source lines that are links.
---@param from integer
---@param offset integer Lines of the buffer before the body.
---@return eunoe.Fold[]
local function cut_folds(body, info, links, from, offset)
  local folds, count, first, text_seen = {}, 0, nil, false
  local function close(last)
    if text_seen then
      folds[#folds + 1] = { first = offset + first, last = offset + last, links = count }
    end
    first, text_seen = nil, false
  end
  for i, line in ipairs(body) do
    if links[info[i].src] then
      close(i - 1)
      -- A wrapped link is several lines.
      if i == 1 or info[i - 1].src ~= info[i].src then
        count = count + 1
      end
    elseif i >= from then
      first = first or i
      text_seen = text_seen or line:find("%S") ~= nil
    end
  end
  close(#body)
  return folds
end

--- Render turns into lines and messages.
---@param turns eunoe.Turn[]
---@param opts { truncate: table|false|nil, total: integer?, wrap: integer|false|nil, heading: eunoe.HeadingOpts?, speakers: { prompt: eunoe.Speaker, reply: eunoe.Speaker }? }
---@return eunoe.Rendered
function M.render(turns, opts)
  local speakers = opts.speakers or { prompt = { name = "You" }, reply = { name = "Agent" } }
  local template = opts.heading and opts.heading.format
  local icons = opts.heading and opts.heading.icons
  local total = math.max(opts.total or 0, #turns)
  for _, turn in ipairs(turns) do
    total = math.max(total, turn.n)
  end
  local formats = {
    prompt = tpl.for_role(template, "user"),
    reply = tpl.for_role(template, "agent"),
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
  local function message(turn, role, body_text, links)
    links = links or {}
    local values = heading_values(turn, role, speakers[role], total, icons and icons.artifact)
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
      links = links,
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
    m.folds = keep and cut_folds(body, info, links, keep + 1, m.first - 1) or {}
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
    local reply, links = turn.reply, nil
    if turn.artifacts and #turn.artifacts > 0 then
      reply, links = with_artifacts(reply, turn.artifacts)
    end
    reply = reply or "_(no reply)_"
    if turn.interrupted then
      reply = reply .. "\n\n_(interrupted)_"
    end
    message(turn, "reply", reply, links)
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
