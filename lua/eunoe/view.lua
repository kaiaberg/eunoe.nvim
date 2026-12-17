--- The split: opening it with a conversation, drawing it again when its
--- size or mode changes, and its keys.
local autoclose = require("eunoe.autoclose")
local config = require("eunoe.config")
local draw = require("eunoe.draw")
local layout = require("eunoe.layout")
local place = require("eunoe.place")
local quote = require("eunoe.quote")
local render = require("eunoe.render")
local state = require("eunoe.state")
local text = require("eunoe.text")

local M = {}

-- Each mode is a fold level, in the order of `config.MODES`: one line per
-- message, compact (messages open, long text cut to `truncate.lines` and the
-- rest folded), everything open.
local LEVEL = {}
for i, name in ipairs(config.MODES) do
  LEVEL[name] = i - 1
end

--- Set the fold level of the eunoe window for its mode. In compact mode the
--- newest reply's truncation fold is opened (`truncate.open_latest`).
---@param win integer
---@param st eunoe.State
local function set_level(win, st)
  vim.wo[win].foldlevel = LEVEL[st.mode]
  local truncate = st.config.truncate
  local latest = st.rendered.messages[#st.rendered.messages]
  if st.mode == "compact" and truncate and truncate.open_latest and latest and latest.fold then
    vim.api.nvim_win_call(win, function()
      vim.cmd(("silent! %dfoldopen"):format(latest.fold))
    end)
  end
end

local function apply_folds(win, st)
  vim.api.nvim_win_call(win, function()
    vim.cmd("silent! normal! zE")
    -- The cut text's fold first: an Ex range inside a closed fold would
    -- grow to the whole fold. The message's fold then wraps around it.
    for _, m in ipairs(st.rendered.messages) do
      if m.fold then
        vim.cmd(("%d,%dfold"):format(m.fold, m.last))
      end
      vim.cmd(("%d,%dfold"):format(m.line, m.stop))
    end
  end)
  set_level(win, st)
end

local function set_win_options(win, st)
  local wo = vim.wo[win]
  if st.config.view.hints then
    wo.winbar = "%!v:lua.require'eunoe.winbar'.render()"
  end
  wo.foldmethod = "manual"
  wo.foldenable = true
  wo.foldtext = "v:lua.require'eunoe.draw'.foldtext()"
  wo.foldcolumn = "0"
  wo.number = false
  wo.relativenumber = false
  wo.signcolumn = "no"
  wo.statuscolumn = "%!v:lua.require'eunoe.draw'.statuscolumn()"
  wo.spell = false
  -- A global 'scrolloff' (e.g. 999 to keep the cursor centered) would move
  -- the view off the end of the conversation; the split is read, not edited.
  wo.scrolloff = 0
  wo.wrap = true
  wo.linebreak = true
  wo.list = false
  wo.fillchars = "fold: ,eob: "
  wo.winhighlight = "Folded:EunoeFolded,WinBar:EunoeWinBar,WinBarNC:EunoeWinBar"
end

--- Jump to the next (`dir` = 1) or previous (-1) turn, or with a count that
--- many turns.
---@param dir 1|-1
function M.jump(dir)
  local st = state.of()
  local row = vim.api.nvim_win_get_cursor(0)[1]
  -- The first lines of the turns on that side, the nearest one first.
  local targets, last_turn = {}, nil
  for _, m in ipairs(st and st.rendered.messages or {}) do
    if m.turn ~= last_turn and (m.line - row) * dir > 0 then
      table.insert(targets, dir > 0 and #targets + 1 or 1, m.line)
    end
    last_turn = m.turn
  end
  local target = targets[math.min(vim.v.count1, #targets)]
  if target then
    vim.cmd("normal! m'")
    vim.api.nvim_win_set_cursor(0, { target, 0 })
  end
end

--- The wrap and box widths for the window, its layout and its mode.
---@return integer|false wrap, integer box_width
local function widths(win, st)
  local width, wrap = layout.text_width(win, st.left), st.config.view[st.layout].wrap
  return layout.wrap_width(width, wrap, st.mode == "compact"), layout.box_width(width, wrap, st.widest or 0)
end

--- Render the conversation for the window's width and the mode, and draw it:
--- text, boxes and folds.
---@param win integer
local function paint(win)
  local st = state.of(win)
  local buf = st.buf
  st.wrap = widths(win, st)
  local rendered = render.render(st.turns, {
    -- Only compact mode cuts text into folds.
    truncate = st.mode == "compact" and st.config.truncate,
    total = st.total,
    wrap = st.wrap,
    heading = st.config.heading,
    speakers = st.speakers,
  })
  st.rendered = rendered
  st.widest = 0
  for lnum in pairs(rendered.info) do
    local l = rendered.lines[lnum]
    if #l > st.widest or l:find("\t", 1, true) then
      st.widest = math.max(st.widest, text.width(l))
    end
  end
  st.box_width = select(2, widths(win, st))

  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, rendered.lines)
  vim.bo[buf].modifiable = false
  vim.bo[buf].modified = false
  draw.decorate(st)
  apply_folds(win, st)
end

--- Draw the same conversation again, after its width or mode changed,
--- keeping the view.
---@param win integer
local function redraw(win)
  local st = state.of(win)
  local saved = place.save(win, st)
  paint(win)
  place.restore(win, st, saved)
end

--- Draw again when the wrap or the box width changes with the window's
--- width, and leave no empty rows under the end.
---@param win integer
local function refit(win)
  local st = state.of(win)
  local wrap, box_width = widths(win, st)
  if wrap ~= st.wrap or box_width ~= st.box_width then
    redraw(win)
  end
  place.fill(win)
end

--- Make `name` the mode of the eunoe window, without moving the cursor.
--- Compact mode renders differently (cut lines, wrapped at the window's
--- width), so entering or leaving it draws the split again.
---@param win integer
---@param name "oneline"|"compact"|"expanded"
local function apply_mode(win, name)
  local st = state.of(win)
  local was = st.mode
  st.mode, state.kept.mode = name, name
  if (name == "compact") ~= (was == "compact") then
    redraw(win)
  else
    set_level(win, st)
  end
end

--- Switch the eunoe window to a mode; nothing happens when it's on already.
--- The cursor stays on its message: one-line mode fills the window, the
--- other modes put the message at the top.
---@param win integer
---@param name "oneline"|"compact"|"expanded"
function M.set_mode(win, name)
  if state.of(win).mode == name then
    return
  end
  apply_mode(win, name)
  if name == "oneline" then
    place.fill(win)
  else
    vim.api.nvim_win_call(win, function()
      vim.cmd("normal! zt")
    end)
  end
  state.update_status()
end

--- After windows were resized (`WinResized`): draw eunoe windows again
--- whose wrap or box width changes. A zoomed window resized by hand
--- is no longer zoomed.
---@param wins integer[]
function M.on_resized(wins)
  for _, win in ipairs(wins) do
    if vim.api.nvim_win_is_valid(win) then
      local st = state.of(win)
      if st then
        if st.zoomed and layout.size(win, st.layout) ~= st.zoomed then
          st.zoomed = false
          state.update_status()
        end
        refit(win)
      end
    end
  end
end

local resize_set = false

function M.setup_resize()
  if resize_set then
    return
  end
  resize_set = true
  vim.api.nvim_create_autocmd("WinResized", {
    group = vim.api.nvim_create_augroup("eunoe.resize", { clear = true }),
    callback = function()
      M.on_resized(vim.v.event.windows or {})
    end,
  })
end

--- Zoom the eunoe window to its layout's `zoom` (for long code lines), or
--- back to the size it had before.
---@param win integer
function M.toggle_zoom(win)
  local st = state.of(win)
  if st.zoomed then
    st.zoomed = false
    layout.set_size(win, st.layout, st.normal_size)
  else
    st.normal_size = layout.size(win, st.layout)
    layout.set_size(win, st.layout, layout.zoomed_size(st.layout, st.config.view[st.layout]))
    -- The zoomed size (it may be less than asked for, on a small screen).
    st.zoomed = layout.size(win, st.layout)
  end
  -- WinResized comes later; render now, so the window is right at once.
  refit(win)
  state.update_status()
end

--- Open a window for the conversation in its layout, unfocused, in place of
--- its window `old`; the focus moves along. Draw after this: closing `old`
--- can still change the new window's size.
---@param buf integer
---@param old integer?
---@param zoomed boolean?
---@return integer win
local function open_window(buf, old, zoomed)
  local st = state.bufs[buf]
  local opts = st.config.view[st.layout]
  st.normal_size = layout.normal_size(st.layout, opts, st.left)
  local win = layout.open(buf, st.layout, zoomed and layout.zoomed_size(st.layout, opts) or st.normal_size)
  st.zoomed = zoomed and layout.size(win, st.layout) or false
  set_win_options(win, st)
  if old then
    local was_current = vim.api.nvim_get_current_win() == old
    vim.api.nvim_win_close(old, true)
    if was_current then
      vim.api.nvim_set_current_win(win)
    end
  end
  return win
end

--- Switch the split to the layout `name`: it opens again in that layout,
--- keeping its place, mode and folds.
---@param win integer
---@param name "top"|"right"
function M.set_layout(win, name)
  local st = state.of(win)
  if st.layout == name then
    return
  end
  local saved = place.save(win, st)
  st.layout, state.kept.layout = name, name
  local new = open_window(st.buf, win)
  paint(new)
  place.restore(new, st, saved)
  state.update_status()
end

--- Close the eunoe split in the current tab page and return to the window
--- it was opened from.
function M.close()
  local win, st = state.current()
  if not st then
    return
  end
  local prev = st.prev_win
  if #vim.api.nvim_tabpage_list_wins(0) == 1 then
    vim.cmd("enew")
  else
    vim.api.nvim_win_close(win, true)
  end
  if vim.api.nvim_win_is_valid(prev) then
    vim.api.nvim_set_current_win(prev)
  end
end

local function jump(dir)
  return function()
    M.jump(dir)
  end
end

local function mode(name)
  return function(win)
    M.set_mode(win, name)
  end
end

local function next_mode(win)
  M.set_mode(win, config.MODES[(LEVEL[state.of(win).mode] + 1) % #config.MODES + 1])
end

local function other_layout(win)
  M.set_layout(win, state.of(win).layout == "top" and "right" or "top")
end

local function reload(win)
  state.of(win).reload()
end

--- `:help eunoe-keys`.
function M.help()
  local ok = pcall(vim.cmd.help, "eunoe-keys")
  if not ok then
    vim.notify("eunoe: no help for eunoe-keys (run :helptags ALL)", vim.log.levels.WARN)
  end
end

-- The keys of the split: the name in `config.keys`, a description, and what
-- to do with the window.
local KEYS = {
  { "close", "close", M.close },
  { "next_turn", "next turn", jump(1) },
  { "prev_turn", "previous turn", jump(-1) },
  { "reload", "reload", reload },
  { "oneline", "one line per message", mode("oneline") },
  { "compact", "a few lines per message", mode("compact") },
  { "expanded", "everything open", mode("expanded") },
  { "cycle", "next mode", next_mode },
  { "zoom", "zoom the split, and back", M.toggle_zoom },
  { "layout", "switch the layout, top or right", other_layout },
  { "help", "keys in :help", M.help },
  { "quote", "quote into the prompt", quote.visual, mode = "x" },
}

---@param buf integer
---@param keys table<string, string|false>
local function set_keymaps(buf, keys)
  local function map(in_mode, lhs, desc, fn, nowait)
    vim.keymap.set(in_mode, lhs, function()
      fn(vim.api.nvim_get_current_win())
    end, { buffer = buf, nowait = nowait, silent = true, desc = "eunoe: " .. desc })
  end
  for _, key in ipairs(KEYS) do
    local name, desc, fn = unpack(key)
    if keys[name] then
      map(key.mode or "n", keys[name], desc, fn, true)
    end
  end
  -- zR and zM are the expanded and one-line modes. zr and zm step the fold
  -- level (`zr` can go past the last mode): run them as usual, then follow
  -- the level with the mode.
  for z, name in pairs({ zR = "expanded", zM = "oneline" }) do
    map("n", z, z .. " (and refresh the status)", function(win)
      apply_mode(win, name)
      state.update_status()
    end)
  end
  for _, z in ipairs({ "zr", "zm" }) do
    map("n", z, z .. " (and refresh the status)", function(win)
      vim.cmd("normal! " .. (vim.v.count > 0 and vim.v.count or "") .. z)
      local name = config.MODES[math.min(vim.wo[win].foldlevel + 1, #config.MODES)]
      if name ~= state.of(win).mode then
        apply_mode(win, name)
      end
      state.update_status()
    end)
  end
end

--- The buffer of a conversation: Markdown, read-only, wiped with its window.
---@return integer buf
local function create_buffer()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = "markdown"
  vim.api.nvim_create_autocmd("BufWipeout", {
    buffer = buf,
    callback = function()
      state.bufs[buf] = nil
    end,
  })
  vim.api.nvim_create_autocmd("CursorMoved", {
    buffer = buf,
    callback = state.update_status,
  })
  set_keymaps(buf, config.options.keys)
  return buf
end

--- Show a conversation as it was just read: open the split, or put it in
--- the one that's open. Everything that only changes how it looks (mode,
--- size, layout) draws it again without coming here.
---@param conversation { turns: eunoe.Turn[], total: integer, session: { reader: string, id: string, label: string? }, speakers: { prompt: eunoe.Speaker, reply: eunoe.Speaker } } `total` counts the turns left out too.
---@param opts { focus: boolean, reload: fun() }
---@return integer win, integer buf
function M.show(conversation, opts)
  local options, kept = config.options, state.kept
  local win, old = state.current()
  local buf = old and old.buf or create_buffer()
  local session, bar = conversation.session, options.view.bar
  pcall(vim.api.nvim_buf_set_name, buf, ("eunoe://%s/%s"):format(session.reader, session.id))
  require("eunoe.highlight").setup()

  -- The mode and the layout are kept across reloads and closing; the
  -- options are for the first time.
  kept.mode = kept.mode or options.view.mode
  kept.layout = kept.layout or options.view.layout
  local st = {
    buf = buf,
    turns = conversation.turns,
    total = conversation.total,
    session = session,
    speakers = conversation.speakers,
    loaded = os.time(),
    reload = opts.reload,
    config = options,
    -- The box's side, or the bar (unless it's off).
    left = (options.view.style ~= "bar" or (bar and bar ~= "")) and 2 or 0,
    mode = kept.mode,
    layout = kept.layout,
    zoomed = old and old.zoomed or false,
    normal_size = old and old.normal_size,
    prev_win = old and old.prev_win or vim.api.nvim_get_current_win(),
  }
  state.bufs[buf] = st

  if not win or old.layout ~= st.layout then
    win = open_window(buf, win, not win and kept.zoom)
  end
  kept.zoom = nil
  paint(win)
  place.at_end(win, st)
  M.setup_resize()
  if opts.focus then
    vim.api.nvim_set_current_win(win)
  end
  autoclose.setup()
  state.update_status()
  return win, buf
end

return M
