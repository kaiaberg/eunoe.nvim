--- eunoe.nvim: show a coding agent's conversation while its screen is
--- hidden behind your editor.
local M = {}

local config = require("eunoe.config")

--- Optional; eunoe works with the defaults.
---@param opts table?
function M.setup(opts)
  config.setup(opts)
  -- Set up after startup (a lazy-loaded plugin): VimEnter has passed.
  if vim.v.vim_did_enter == 1 then
    M.auto_open()
  end
end

local function notify(msg, level)
  vim.notify("eunoe: " .. msg, level or vim.log.levels.INFO)
end

-- The session picked last, so a reload doesn't ask again when several
-- sessions match the cwd.
local last_pid

local function choose(sessions, cb)
  if #sessions == 1 then
    return cb(sessions[1])
  end
  for _, s in ipairs(sessions) do
    if s.pid == last_pid then
      return cb(s)
    end
  end
  vim.ui.select(sessions, {
    prompt = "eunoe: several sessions run in this directory",
    format_item = function(s)
      local when = s.updated and os.date("%H:%M", math.floor(s.updated / 1000)) or "?"
      return ("%s  (%s, updated %s, pid %d)"):format(s.name or s.id, s.reader, when, s.pid)
    end,
  }, function(s)
    if s then
      cb(s)
    end
  end)
end

--- Find the session and read its turns.
---@param cb fun(session: eunoe.Session, turns: eunoe.Turn[])
---@param opts { parent: boolean? }? `parent`: only a session Neovim was started from, and quiet when there's none.
function M.load(cb, opts)
  opts = opts or {}
  local session = require("eunoe.session")
  session.lookup(function(sessions, ctx)
    if opts.parent then
      sessions = vim.tbl_filter(function(s)
        return s.via == "parent"
      end, sessions)
      if #sessions == 0 then
        return
      end
    end
    if #sessions == 0 then
      return notify(
        ("no agent session found: none among Neovim's parent processes, none running in %s"):format(ctx.cwd),
        vim.log.levels.WARN
      )
    end
    choose(sessions, function(s)
      last_pid = s.pid
      if not s.transcript then
        return cb(s, {})
      end
      local reader = require("eunoe.readers").get(s.reader)
      if not reader then
        return notify(("reader %q is no longer registered"):format(s.reader), vim.log.levels.ERROR)
      end
      local ok, err = pcall(reader.read, s.transcript, function(turns, rerr)
        if type(turns) == "table" then
          return cb(s, turns)
        end
        if tostring(rerr):find("^ENOENT") then
          return cb(s, {})
        end
        notify(("can't read %s: %s"):format(s.transcript, tostring(rerr)), vim.log.levels.ERROR)
      end)
      if not ok then
        notify(("reader %q failed: %s"):format(s.reader, tostring(err)), vim.log.levels.ERROR)
      end
    end)
  end)
end

--- Register a reader for another agent, replace one (including the
--- built-in `claude`), or remove one with `false`. See `eunoe.readers`.
---@param name string
---@param reader eunoe.Reader|false
function M.register_reader(name, reader)
  require("eunoe.readers").register(name, reader)
end

---@param turns eunoe.Turn[]
---@param n integer? All of them by default.
---@return eunoe.Turn[]
local function newest(turns, n)
  return n and #turns > n and vim.list_slice(turns, #turns - n + 1) or turns
end

--- The turns of the current session, oldest first.
---@param opts { n: integer? }? `n`: only the last n turns.
---@param cb fun(turns: eunoe.Turn[], session: eunoe.Session)
function M.turns(opts, cb)
  M.load(function(s, turns)
    cb(newest(turns, opts and opts.n), s)
  end)
end

-- nf-md-robot, for agents without an icon.
local ROBOT = "\u{f06a9}"

--- Who speaks in a session, as its headings show it.
---@param name string The reader's name.
---@param reader eunoe.Reader|table
---@return { prompt: eunoe.Speaker, reply: eunoe.Speaker }
local function speakers(name, reader)
  local icons = config.options.heading.icons
  return {
    prompt = { name = "You", hl = "EunoeUser", icon = icons and icons.user },
    reply = {
      name = type(reader.speaker) == "string" and reader.speaker or "Agent",
      hl = require("eunoe.highlight").agent_group(name, reader.color),
      icon = icons and (icons.agent or reader.icon or ROBOT),
    },
  }
end

local showing_all = false

local function reload()
  M.open()
end

-- Counts the calls of `open()`. Loads finish in any order: one that a
-- later `open()` overtook draws nothing.
local opening = 0

--- Open (or refresh) the conversation split.
---@param opts { all: boolean?, parent: boolean?, focus: boolean? }?
function M.open(opts)
  opts = opts or {}
  if opts.all ~= nil then
    showing_all = opts.all
  end
  opening = opening + 1
  local this, tab = opening, vim.api.nvim_get_current_tabpage()
  M.load(function(s, turns)
    if this ~= opening or not vim.api.nvim_tabpage_is_valid(tab) then
      return
    end
    local options = config.options
    local reader = require("eunoe.readers").get(s.reader) or {}
    local focus = opts.focus
    if focus == nil then
      focus = options.view.focus
    end
    -- The split opens in the tab it was asked for, even if the user has
    -- moved on to another while it loaded; then it doesn't take the focus.
    local here = tab == vim.api.nvim_get_current_tabpage()
    local function show()
      require("eunoe.view").show({
        turns = newest(turns, not showing_all and options.turns or nil),
        total = #turns,
        session = { reader = s.reader, id = s.id, label = reader.label, transcript = s.transcript },
        speakers = speakers(s.reader, reader),
      }, { focus = focus and here, reload = reload })
    end
    if here then
      show()
    else
      vim.api.nvim_win_call(vim.api.nvim_tabpage_get_win(tab), show)
    end
  end, { parent = opts.parent })
end

-- Set once auto-open has run (it runs once per Neovim).
M._auto_opened = false

--- `view.auto_open`: open the split once, when Neovim was started from an
--- agent (`Ctrl+G`); nothing otherwise. The cursor stays where it is.
function M.auto_open()
  if M._auto_opened or not config.options.view.auto_open then
    return
  end
  M._auto_opened = true
  M.open({ parent = true, focus = false })
end

--- Read or switch what the split keeps: its mode or its layout.
---@param what "mode"|"layout"
---@param values string[]
---@param name string?
---@param set fun(win: integer, name: string)
---@return string
local function switch(what, values, name, set)
  local state = require("eunoe.state")
  if name == nil then
    return state[what]()
  end
  if not vim.tbl_contains(values, name) then
    error(("eunoe.%s(): expected %s, got %s"):format(what, config.choices(values), vim.inspect(name)), 3)
  end
  local win = state.current()
  if win then
    set(win, name)
  else
    state.kept[what] = name
    M.open()
  end
  return name
end

--- The split's mode, or switch it: "oneline", "compact" or "expanded".
--- Switching opens the split if it's closed.
---@param name string?
---@return string mode The mode (after switching).
function M.mode(name)
  return (switch("mode", config.MODES, name, require("eunoe.view").set_mode))
end

--- The split's layout, or switch it: "top" (full width, above the editor)
--- or "right" (a column beside it). Switching opens the split if it's
--- closed.
---@param name string?
---@return string layout The layout (after switching).
function M.layout(name)
  return (switch("layout", config.LAYOUTS, name, require("eunoe.view").set_layout))
end

--- Zoom the split to its layout's `zoom` (for long code lines), or back. Opens
--- the split if it's closed, zoomed.
function M.zoom()
  local state = require("eunoe.state")
  local win = state.current()
  if win then
    require("eunoe.view").toggle_zoom(win)
  else
    state.kept.zoom = true
    M.open()
  end
end

--- Status data of the eunoe split in this tab page, for status lines:
--- agent, reader, session, turns, total, mode, and the turn, role and
--- speaker at the cursor. nil when the split isn't open. The same table
--- is in `b:eunoe_status` of the eunoe buffer, and `User EunoeStatus`
--- fires when it changes.
---@return eunoe.Status?
function M.status()
  return require("eunoe.state").status()
end

--- Open the session's log (its transcript) read-only, at its end, in a new
--- window: the one the split shows, when it's open.
---@param opts { mods: table? }? `mods`: command modifiers such as `:tab` or `:vertical`, as `nvim_cmd()` takes them.
function M.log(opts)
  local mods = opts and opts.mods
  local _, st = require("eunoe.state").current()
  if st then
    return require("eunoe.log").open(st.session.transcript, mods)
  end
  M.load(function(s)
    require("eunoe.log").open(s.transcript, mods)
  end)
end

--- Close the conversation split.
function M.close()
  require("eunoe.view").close()
end

--- Open the split, or close it when it's open.
---@param opts { all: boolean? }?
function M.toggle(opts)
  if require("eunoe.state").current() then
    M.close()
  else
    M.open(opts or { all = false })
  end
end

return M
