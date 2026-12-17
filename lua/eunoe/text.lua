--- Text: measuring it, wrapping it, and shortening long messages.
local M = {}

--- Display width of `text` in columns. Not `strdisplaywidth()`: that
--- measures in the current window, where 'linebreak' or 'showbreak' widen
--- text that is longer than the window.
---@param text string
---@return integer
function M.width(text)
  local w, tabstop = 0, vim.bo.tabstop
  for part, tab in text:gmatch("([^\t]*)(\t?)") do
    w = w + vim.api.nvim_strwidth(part)
    if tab ~= "" then
      w = w + tabstop - w % tabstop
    end
  end
  return w
end

--- The fenced code blocks in `lines`. A block ends at a fence of the same
--- character, at least as long and with nothing after it, so a block can show
--- other fences; without one it runs to the end.
---@param lines string[]
---@return table<integer, integer> block Line → first line of its block, the fences included.
---@return table<integer, boolean> fence The lines that are fences.
local function code_blocks(lines)
  local block, fence = {}, {}
  local start, open -- the open block's first line and its fence
  for i, line in ipairs(lines) do
    local mark, rest = line:match("^%s*(```+)(.*)$")
    if not mark then
      mark, rest = line:match("^%s*(~~~+)(.*)$")
    end
    block[i] = start
    if start then
      if mark and mark:sub(1, #open) == open and not rest:find("%S") then
        fence[i], start = true, nil
      end
    elseif mark and not (mark:sub(1, 1) == "`" and rest:find("`", 1, true)) then
      -- Backticks after the fence make it inline code.
      start, open = i, mark
      block[i], fence[i] = i, true
    end
  end
  return block, fence
end

--- A message's text as one line: whitespace collapsed, code fences and
--- leading Markdown markers (`#`, `>`) left out, and the URLs of links to
--- artifacts, which would leave no room for the text after them.
---@param lines string[]
---@return string
function M.flatten(lines)
  local parts = {}
  local _, fence = code_blocks(lines)
  for i, line in ipairs(lines) do
    if not fence[i] then
      local t = vim.trim(line):gsub("^#+%s+", ""):gsub("^>[>%s]*", "")
      t = t:gsub("^(%[Artifact: .*%])%(https://%S+%)$", "%1")
      if t ~= "" then
        parts[#parts + 1] = t
      end
    end
  end
  return (table.concat(parts, " "):gsub("%s+", " "))
end

--- Cut `text` to `width` display columns, with "…" when it's cut.
function M.clip(text, width)
  if M.width(text) <= width then
    return text
  end
  if width < 1 then
    return ""
  end
  local n = vim.fn.strchars(text)
  -- Cut by characters until it fits; wide characters can take two columns.
  local keep = math.min(n, width - 1)
  while keep > 0 and M.width(vim.fn.strcharpart(text, 0, keep)) > width - 1 do
    keep = keep - 1
  end
  return vim.trim(vim.fn.strcharpart(text, 0, keep)) .. "…"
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
  local block = code_blocks(lines)
  local start = block[limit]
  if start and block[limit + 1] == start then
    for j = 1, start - 1 do
      if lines[j]:find("%S") then
        keep = start - 1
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
  if M.width(line) <= width then
    return { { text = line, skip = 0, delta = 0 } }
  end
  local quote = line:match("^%s*>[>%s]*") or ""
  local rest = line:sub(#quote + 1)
  local marker = rest:match("^%s*[-*+]%s+") or rest:match("^%s*%d+[.)]%s+") or rest:match("^%s*")
  local head = #quote + #marker -- bytes of the first piece's prefix
  local cont = quote .. string.rep(" ", M.width(marker))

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
    local prefix_width = #pieces == 0 and M.width(line:sub(1, head)) or M.width(cont)
    return prefix_width + M.width(line:sub(words[from][1], words[to][2]))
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

--- Break the lines of a message longer than `width` into several lines,
--- leaving fenced code blocks and table rows alone.
---@param lines string[]
---@param width integer|false|nil No wrapping when false or nil.
---@return string[] lines
---@return { src: integer, skip: integer, delta: integer }[] info Per output line: its source line and offsets.
function M.wrap(lines, width)
  local out, info = {}, {}
  local block = code_blocks(lines)
  local function keep(i, line)
    out[#out + 1] = line
    info[#info + 1] = { src = i, skip = 0, delta = 0 }
  end
  for i, line in ipairs(lines) do
    if not width or block[i] or line:match("^%s*|") then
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

return M
