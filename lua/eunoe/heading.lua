--- Heading templates: the text of each message's heading, from the
--- `heading.format` option.
---
--- A template is split into fields at "·". A field is literal text with
--- placeholders (`{n}`, `{name}`, ...), `**bold**` spans and `[optional]`
--- groups. `{.message.model}` is a path into the message's raw record, as
--- in `jq`. A field whose placeholders are all empty is left out, with its
--- separator; a group is left out when its placeholders are all empty.
--- `{icon}`, `{name}` and `{artifacts}` are in the speaker's color and bold,
--- as are `**` spans; everything else is plain text.
local width_of = require("eunoe.text").width

local M = {}

--- The placeholders and what they stand for (see `heading.format` in
--- the README).
M.PLACEHOLDERS = {
  n = true,
  total = true,
  icon = true,
  name = true,
  time = true,
  duration = true,
  artifacts = true,
}

--- The templates when `heading.format` doesn't set them: your prompts
--- show the number, the name and the time; the agent's replies also whether
--- they have artifacts and what the reply took.
M.DEFAULTS = {
  user = "#{n}/{total} · {icon} {name} · {time}",
  agent = "#{n}/{total} · {icon} {name} [{.message.model}] · {artifacts} · ⏱ {duration} · {time}",
}

-- Placeholders always drawn in the speaker's style.
local SPEAKER = { icon = true, name = true, artifacts = true }
-- Placeholders that are icons, drawn as virtual text.
local ICON = { icon = true, artifacts = true }
-- Placeholders that are numbers: their fields pad on the left.
local NUMERIC = { n = true, total = true }
local SEP = "·"

--- Whether a placeholder is a path like `.message.model`.
---@param name string
---@return boolean
local function is_path(name)
  return name:find("^%.[%w_.-]*[%w_-]$") ~= nil and not name:find("..", 1, true)
end

--- A placeholder's text: its value, or what its path leads to in
--- `values.record` when that's text or a number, on one line.
---@param values table
---@param name string
---@return string?
local function value_of(values, name)
  if not is_path(name) then
    return M.PLACEHOLDERS[name] and values[name] or nil
  end
  local v = vim.tbl_get(values.record or {}, unpack(vim.split(name:sub(2), ".", { plain = true })))
  if type(v) == "string" or type(v) == "number" then
    return vim.trim((tostring(v):gsub("%s+", " ")))
  end
end

--- Whether items hold a placeholder, directly or in a group.
---@param items table[]
---@return boolean
local function has_ph(items)
  for _, it in ipairs(items) do
    if it.ph or (it.items and has_ph(it.items)) then
      return true
    end
  end
  return false
end

--- Whether items hold a number placeholder, directly or in a group.
---@param items table[]
---@return boolean
local function numeric(items)
  for _, it in ipairs(items) do
    if (it.ph and NUMERIC[it.ph]) or (it.items and numeric(it.items)) then
      return true
    end
  end
  return false
end

--- A field's items: `{ lit = text, bold = bool }`, `{ ph = name, bold = bool }`
--- or `{ items = { … } }` for an optional group.
---@param s string
---@return table[]
local function parse_field(s)
  local root = {}
  local stack = { root }
  local bold, i = false, 1
  local function add(item)
    local top = stack[#stack]
    top[#top + 1] = item
  end
  local function lit(text)
    if text ~= "" then
      add({ lit = text, bold = bold })
    end
  end
  while i <= #s do
    local ph_s, ph_e, name = s:find("{([%w_.-]+)}", i)
    local bold_s = s:find("**", i, true)
    local open_s = s:find("[", i, true)
    local close_s = s:find("]", i, true)
    local at = math.min(ph_s or math.huge, bold_s or math.huge, open_s or math.huge, close_s or math.huge)
    if at == math.huge then
      lit(s:sub(i))
      break
    end
    lit(s:sub(i, at - 1))
    if at == bold_s then
      bold = not bold
      i = at + 2
    elseif at == ph_s then
      add({ ph = name, bold = bold })
      i = ph_e + 1
    elseif at == open_s then
      local group = { items = {} }
      add(group)
      stack[#stack + 1] = group.items
      i = at + 1
    else
      -- An unmatched "]" is text.
      if #stack > 1 then
        table.remove(stack)
      else
        lit("]")
      end
      i = at + 1
    end
  end
  return root
end

local parsed = {}

--- A template split into fields (cached), each `{ src, items, ph, numeric }`:
--- `src` is its template text, `ph` is set when it has placeholders,
--- `numeric` when one of them is a number.
---@param fmt string
---@return { src: string, items: table[], ph: boolean, numeric: boolean }[]
function M.parse(fmt)
  if parsed[fmt] then
    return parsed[fmt]
  end
  local fields = {}
  for _, raw in ipairs(vim.split(fmt, SEP, { plain = true })) do
    local src = vim.trim(raw)
    local items = parse_field(src)
    if #items > 0 then
      fields[#fields + 1] = { src = src, items = items, ph = has_ph(items), numeric = numeric(items) }
    end
  end
  parsed[fmt] = fields
  return fields
end

--- The placeholders in a template that are neither known nor paths:
--- anything else in braces, so typos like `{nmae}` or `{foo_bar}` don't pass
--- as text.
---@param fmt string
---@return string[]
function M.unknown(fmt)
  local bad = {}
  for name in fmt:gmatch("{([^{}]*)}") do
    if not M.PLACEHOLDERS[name] and not is_path(name) and not vim.tbl_contains(bad, name) then
      bad[#bad + 1] = name
    end
  end
  return bad
end

--- Whether `heading.format` is valid: a template, or a table with a
--- `user` and/or `agent` template.
---@param v any
---@return boolean
function M.valid(v)
  if type(v) == "string" then
    return #M.unknown(v) == 0
  end
  if type(v) ~= "table" then
    return false
  end
  for k, x in pairs(v) do
    if (k ~= "user" and k ~= "agent") or type(x) ~= "string" or #M.unknown(x) > 0 then
      return false
    end
  end
  return true
end

--- The template for a role: `format` itself when it's a string, else its
--- `user` or `agent` entry, else the default.
---@param format string|table|nil
---@param role "user"|"agent"
---@return string
function M.for_role(format, role)
  if type(format) == "string" then
    return format
  end
  if type(format) == "table" and type(format[role]) == "string" then
    return format[role]
  end
  return M.DEFAULTS[role]
end

--- Remove the whitespace at both ends of a run of chunks.
---@param chunks { text: string, speaker: boolean? }[]
---@return { text: string, speaker: boolean? }[]
local function trim(chunks)
  local all = {}
  for _, c in ipairs(chunks) do
    all[#all + 1] = c.text
  end
  local text = table.concat(all)
  local first = #text:match("^%s*") + 1
  local last = #text - #text:match("%s*$")
  local out, pos = {}, 0
  for _, c in ipairs(chunks) do
    local from, to = pos + 1, pos + #c.text
    local a, b = math.max(from, first), math.min(to, last)
    if a <= b then
      out[#out + 1] = { text = c.text:sub(a - pos, b - pos), speaker = c.speaker, icon = c.icon }
    end
    pos = to
  end
  return out
end

--- Render items into `out`; true when a placeholder had a value.
---@param items table[]
---@param values table
---@param out { text: string, speaker: boolean? }[]
---@return boolean
local function render_items(items, values, out)
  local any = false
  for _, it in ipairs(items) do
    if it.lit then
      out[#out + 1] = { text = it.lit, speaker = it.bold or nil }
    elseif it.ph then
      local v = value_of(values, it.ph)
      if v and v ~= "" then
        any = true
        local speaker = (it.bold or SPEAKER[it.ph]) or nil
        out[#out + 1] = { text = v, speaker = speaker, icon = ICON[it.ph] }
      end
    else
      local inner = {}
      local got = render_items(it.items, values, inner)
      any = any or got
      if got or not has_ph(it.items) then
        out[#out + 1] = { text = "[" }
        vim.list_extend(out, inner)
        out[#out + 1] = { text = "]" }
      end
    end
  end
  return any
end

--- Render a template.
---
--- `values` gives each placeholder's text, and the record for paths in
--- `record`; a missing or empty one is empty. `pad` gives the width to pad
--- each field to, by its template text, so only equal fields of two
--- templates share a width; only numeric fields pad, on the left, so the
--- numbers line up.
---@param fmt string
---@param values table
---@param pad table<string, integer>?
---@return { text: string, speaker: boolean?, icon: boolean?, sep: boolean? }[] chunks
---@return table<string, integer> widths Each shown field's width, unpadded, by its template text.
function M.render(fmt, values, pad)
  local chunks, widths, shown = {}, {}, false
  for _, field in ipairs(M.parse(fmt)) do
    local fc = {}
    local any = render_items(field.items, values, fc)
    if not field.ph or any then
      fc = trim(fc)
      local w = 0
      for _, c in ipairs(fc) do
        w = w + width_of(c.text)
      end
      widths[field.src] = math.max(widths[field.src] or 0, w)
      local want = pad and pad[field.src]
      if field.numeric and want and w < want then
        table.insert(fc, 1, { text = string.rep(" ", want - w) })
      end
      if shown then
        chunks[#chunks + 1] = { text = " " .. SEP .. " ", sep = true }
      end
      vim.list_extend(chunks, fc)
      shown = true
    end
  end
  return chunks, widths
end

--- The text of chunks.
---@param chunks { text: string }[]
---@return string
function M.text(chunks)
  local all = {}
  for _, c in ipairs(chunks) do
    all[#all + 1] = c.text
  end
  return table.concat(all)
end

--- Take the icons out of chunks: they're drawn as virtual text, so that
--- searching and yanking a heading don't see them. Each icon takes along
--- the space next to it (or the separator, when it's a field of its own),
--- so the text left reads as if there was no icon.
---@param chunks { text: string, speaker: boolean?, icon: boolean?, sep: boolean? }[]
---@return { text: string, speaker: boolean? }[] chunks The buffer's text.
---@return { col: integer, text: string }[] icons Where to draw them (0-based byte column).
function M.without_icons(chunks)
  local all = vim.deepcopy(chunks)
  local out, icons, col = {}, {}, 0
  for i, c in ipairs(all) do
    if not c.icon then
      out[#out + 1] = c
      col = col + #c.text
    else
      local prev, nxt, text = out[#out], all[i + 1], c.text
      if nxt then
        local alone = nxt.sep and (not prev or prev.sep)
        local taken = alone and nxt.text or nxt.text:match("^%s*")
        nxt.text = nxt.text:sub(#taken + 1)
        text = text .. taken
      elseif prev then
        local taken = prev.sep and prev.text or prev.text:match("%s*$")
        prev.text = prev.text:sub(1, #prev.text - #taken)
        col = col - #taken
        text = taken .. text
      end
      icons[#icons + 1] = { col = col, text = text }
    end
  end
  return out, icons
end

--- The byte ranges, `{ from, to }` (0-based, `to` exclusive), of the
--- speaker-styled chunks.
---@param chunks { text: string, speaker: boolean? }[]
---@return { [1]: integer, [2]: integer }[]
function M.spans(chunks)
  local spans, col = {}, 0
  for _, c in ipairs(chunks) do
    local last = spans[#spans]
    if c.speaker and #c.text > 0 then
      if last and last[2] == col then
        last[2] = col + #c.text
      else
        spans[#spans + 1] = { col, col + #c.text }
      end
    end
    col = col + #c.text
  end
  return spans
end

return M
