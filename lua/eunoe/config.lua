--- Configuration. eunoe works without `setup()`; these are the defaults.
local heading = require("eunoe.heading")

local M = {}

---@class eunoe.Config
M.defaults = {
  --- How many turns `:Eunoe` shows, the newest; nil shows all of them.
  --- `:Eunoe all` always shows all of them.
  turns = nil,
  view = {
    --- Where the split opens: "top" (full width, above the editor) or
    --- "right" (a column beside the editor). `gl` switches between them;
    --- after that the split keeps the layout you chose.
    layout = "top",
    --- Settings of the "right" layout.
    right = {
      --- Width of the split: a fraction of the editor's columns (< 1) or
      --- a number of columns. nil fits the text: `wrap` plus the left
      --- column and a margin (40% when `wrap` is false).
      width = nil,
      --- Width of the split when zoomed (`gz`), for long code lines: a
      --- fraction of the editor's columns (< 1) or a number of columns.
      --- Prose still wraps at `wrap`.
      zoom = 0.9,
      --- Break lines longer than this many characters into several lines
      --- (at spaces; not in code blocks or tables), so long paragraphs
      --- folded in compact mode too. `false` keeps lines as they are. Copying
      --- with `y` gets the extra line breaks; quoting uses the original
      --- text.
      wrap = 80,
    },
    --- Settings of the "top" layout.
    top = {
      --- Height of the split: a fraction of the editor's rows (< 1) or a
      --- number of rows.
      height = 0.4,
      --- Height of the split when zoomed (`gz`): a fraction of the
      --- editor's rows (< 1) or a number of rows.
      zoom = 0.9,
      --- As in "right", but the text uses the full width by default,
      --- like Claude Code does. A number still limits the line length.
      wrap = false,
    },
    --- Open the split when Neovim starts from an agent (`Ctrl+G` in
    --- Claude Code). Quiet when there's no agent; the cursor stays in the
    --- file you edit.
    auto_open = false,
    --- A line of key hints at the top of the split ('winbar').
    hints = true,
    --- Move the cursor into the split when it opens. By default it stays
    --- where it was, e.g. in the prompt.
    focus = false,
    --- When you quit the last other window of the tab page (`:q`, `:wq`,
    --- `ZZ`), close the split too, so Neovim exits (or the tab page
    --- closes). Without it, `:wq` in the `Ctrl+G` editor leaves Neovim
    --- running with only the split, and the agent keeps waiting.
    auto_close = true,
    --- "box": a box around each message, in the speaker's color.
    --- "bar": a colored bar next to each message instead.
    style = "box",
    --- The bar's character in bar style (and in one-line mode). `false`
    --- for no bar in bar style.
    bar = "▎",
    --- The mode the split opens in: "compact" (a few lines per message,
    --- the rest folded), "oneline" (one line per message) or "expanded"
    --- (everything open). After that, the split keeps the mode you switch
    --- to. Its key in the hint line is underlined.
    mode = "compact",
  },
  --- What the message headings show.
  heading = {
    --- The heading lines of your prompts and of the agent's replies, as
    --- templates; one string sets both. Placeholders: {n} the turn number,
    --- {total} the turns in the session, {icon} the speaker's icon, {name}
    --- "You" or "Claude", {time} when the prompt was sent or the reply
    --- finished; for replies also {duration} ("1m 12s"), {model}, and the
    --- tokens {input} and {output} ("21.2k"). Fields are separated by "·";
    --- a field or a [group] whose placeholders are all empty is left out.
    --- **text** is bold in the speaker's color, as are {icon} and {name};
    --- the rest is plain.
    format = {
      user = "#{n}/{total} · {icon} {name} · {time}",
      agent = "#{n}/{total} · {icon} {name} [{model}] · ⏱ {duration} · {time}",
    },
    --- Icons before the names (Nerd Font glyphs). `false` turns them off,
    --- e.g. without a Nerd Font.
    icons = {
      --- Your prompts: nf-fa-user.
      user = "\u{f007}",
      --- The agent's replies; nil uses the agent's own icon (Claude Code:
      --- nf-cod-claude), or nf-md-robot for agents without one.
      agent = nil,
    },
    --- In one-line mode, line the numbers and the messages up.
    pad = true,
  },
  --- Keys in the eunoe split (buffer-local). `false` leaves a key unmapped.
  keys = {
    close = "q",
    next_turn = "]]",
    prev_turn = "[[",
    reload = "R",
    --- Visual mode: quote the selection into the prompt window.
    quote = ">",
    --- One line per message.
    oneline = "o",
    --- A few lines per message.
    compact = "p",
    --- Everything open.
    expanded = "O",
    --- The next mode: one-line → compact → expanded. Unset by default;
    --- e.g. "<Tab>".
    cycle = false,
    --- Zoom the split (`view.right.zoom` or `view.top.zoom`), and back.
    zoom = "gz",
    --- Switch the split between the layouts (`view.layout`).
    layout = "gl",
    --- The keys in `:help`.
    help = "g?",
  },
  --- In compact mode, long prompts and replies show their first lines;
  --- the rest goes into a closed fold. Text wraps at the window's width,
  --- so a line here is a screen row. A code block is never split: when the
  --- cut would fall inside one, it moves before the block, or the block's
  --- first lines show when it starts the message. `false` turns
  --- truncation off.
  truncate = {
    --- Lines to show before folding the rest.
    lines = 4,
    --- Leave the newest reply unfolded (it's the one being answered); its
    --- fold still exists, so `zc` closes it.
    open_latest = true,
  },
}

M.options = vim.deepcopy(M.defaults)

local function whole(v)
  return type(v) == "number" and v >= 1 and v == math.floor(v)
end
local function opt(check, expect)
  return { check = check, expect = expect }
end
local BOOL = opt(function(v)
  return type(v) == "boolean"
end, "true or false")
local LIMIT = opt(function(v)
  return v == nil or whole(v)
end, "a positive whole number")
local FORMAT = opt(
  function(v)
    return heading.valid(v)
  end,
  "a heading format, or a table of user and agent formats (placeholders: n, total, icon, name, time, duration, model, input, output)"
)
local ICON = opt(function(v)
  return v == nil or type(v) == "string"
end, "a string")
local KEY = opt(function(v)
  return v == false or (type(v) == "string" and v ~= "")
end, "a key (string) or false")

-- What each option may be. A table with `fields` is a group of options;
-- `or_false` lets the whole group be `false`.
local SCHEMA = {
  turns = opt(function(v)
    return v == nil or whole(v)
  end, "nil or a positive whole number"),
  view = {
    fields = {
      layout = opt(function(v)
        return v == "top" or v == "right"
      end, '"top" or "right"'),
      right = {
        fields = {
          width = opt(function(v)
            return v == nil or (type(v) == "number" and v > 0)
          end, "nil, a fraction below 1 or a number of columns"),
          zoom = opt(function(v)
            return type(v) == "number" and v > 0
          end, "a fraction below 1 or a number of columns"),
          wrap = opt(function(v)
            return v == false or (whole(v) and v >= 20)
          end, "false or a number of columns (20 or more)"),
        },
      },
      top = {
        fields = {
          height = opt(function(v)
            return type(v) == "number" and v > 0
          end, "a fraction below 1 or a number of rows"),
          zoom = opt(function(v)
            return type(v) == "number" and v > 0
          end, "a fraction below 1 or a number of rows"),
          wrap = opt(function(v)
            return v == false or (whole(v) and v >= 20)
          end, "false or a number of columns (20 or more)"),
        },
      },
      auto_open = BOOL,
      hints = BOOL,
      focus = BOOL,
      auto_close = BOOL,
      mode = opt(function(v)
        return v == "compact" or v == "oneline" or v == "expanded"
      end, '"compact", "oneline" or "expanded"'),
      style = opt(function(v)
        return v == "box" or v == "bar"
      end, '"box" or "bar"'),
      bar = opt(function(v)
        return v == false or (type(v) == "string" and vim.fn.strdisplaywidth(v) <= 2)
      end, "false or a string of 1 or 2 columns"),
    },
  },
  keys = {
    fields = {
      close = KEY,
      next_turn = KEY,
      prev_turn = KEY,
      reload = KEY,
      quote = KEY,
      oneline = KEY,
      compact = KEY,
      expanded = KEY,
      cycle = KEY,
      zoom = KEY,
      layout = KEY,
      help = KEY,
    },
  },
  truncate = {
    or_false = true,
    fields = { lines = LIMIT, open_latest = BOOL },
  },
  heading = {
    fields = {
      format = FORMAT,
      icons = { or_false = true, fields = { user = ICON, agent = ICON } },
      pad = BOOL,
    },
  },
}

-- Options of earlier releases, and what replaces them.
local REPLACED = {
  ["view.width"] = "view.right.width",
  ["view.zoom"] = "view.right.zoom and view.top.zoom",
  ["view.wrap"] = "view.right.wrap and view.top.wrap",
  ["truncate.chars"] = "truncate.lines",
  ["truncate.prompt"] = "truncate.lines",
  ["truncate.reply"] = "truncate.lines",
  ["heading.number"] = "heading.format",
  ["heading.separator"] = "heading.format",
  ["heading.names"] = "heading.format",
  ["heading.time"] = "heading.format",
}

--- Problems in user options: wrong types, and unknown or replaced names.
---@param opts table
---@return string[]
function M.validate(opts)
  local problems = {}
  local function walk(value, schema, path)
    if schema.fields then
      if value == false and schema.or_false then
        return
      end
      if type(value) ~= "table" then
        problems[#problems + 1] = ("%s: expected a table%s, got %s"):format(
          path,
          schema.or_false and " or false" or "",
          vim.inspect(value)
        )
        return
      end
      for k, v in pairs(value) do
        local sub = schema.fields[k]
        local name = path == "" and tostring(k) or (path .. "." .. tostring(k))
        if sub then
          walk(v, sub, name)
        else
          local new = REPLACED[name]
          problems[#problems + 1] = new and ("%s: replaced by %s"):format(name, new)
            or ("%s: unknown option"):format(name)
        end
      end
    elseif not schema.check(value) then
      problems[#problems + 1] = ("%s: expected %s, got %s"):format(path, schema.expect, vim.inspect(value))
    end
  end
  walk(opts, { fields = SCHEMA }, "")
  table.sort(problems)
  return problems
end

--- Problems found by the last `setup()`, for `:checkhealth`.
M.problems = {}

---@param opts table?
function M.setup(opts)
  opts = opts or {}
  M.problems = M.validate(opts)
  if #M.problems > 0 then
    vim.notify("eunoe: setup(): " .. table.concat(M.problems, "; "), vim.log.levels.WARN)
  end
  local merged = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts)
  if opts.truncate == false then
    merged.truncate = false
  end
  if type(opts.heading) == "table" and opts.heading.icons == false then
    merged.heading.icons = false
  end
  M.options = merged
end

return M
