local M = {}

M.root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")

function M.eq(actual, expected, msg)
  if not vim.deep_equal(actual, expected) then
    error((msg and (msg .. ": ") or "") .. vim.inspect(actual) .. "\n  ~= expected " .. vim.inspect(expected), 2)
  end
end

function M.truthy(v, msg)
  if not v then
    error(msg or "expected a truthy value", 2)
  end
end

--- Path of a fixture file.
function M.fixture(name)
  return M.root .. "/tests/fixtures/" .. name
end

--- Lines of a fixture file.
function M.lines(name)
  return vim.fn.readfile(M.fixture(name))
end

--- Run the loop until `done()` is true or the timeout passes.
function M.wait(done, ms)
  M.truthy(vim.wait(ms or 2000, done, 5), "timed out")
end

--- Close every window but one, wipe eunoe's buffers and forget what it
--- keeps between openings.
function M.reset()
  local view = require("eunoe.view")
  vim.cmd("silent! only")
  vim.cmd("enew!")
  for buf in pairs(view.state) do
    if vim.api.nvim_buf_is_valid(buf) then
      vim.api.nvim_buf_delete(buf, { force = true })
    end
  end
  view.state = {}
  view.kept_mode, view.layout, view.zoom_next = nil, nil, nil
end

--- The folds of cut text: `{ first, last }` lines of each.
---@param rendered eunoe.Rendered
---@return integer[][]
function M.folds(rendered)
  local out = {}
  for _, m in ipairs(rendered.messages) do
    if m.fold then
      out[#out + 1] = { m.fold, m.last }
    end
  end
  return out
end

--- Show turns in the split, focused, in the "right" layout unless `o` says
--- otherwise.
---@param turns eunoe.Turn[]
---@param o table? Options by their short names: `view.*`, `width`, `wrap` (of the right layout), `height` (of the top one), `keys`, `truncate`, `heading`; and `agent`, `speakers`, `session`, `total`, `focus`.
---@return integer win, integer buf
function M.show(turns, o)
  o = o or {}
  local view, defaults = require("eunoe.view"), require("eunoe.config").defaults
  local function pick(value, default)
    if value == nil then
      return default
    end
    return value
  end
  return view.show(turns, {
    name = "eunoe://test/" .. math.random(1e9),
    layout = o.layout or "right",
    layouts = {
      right = { width = o.width, wrap = pick(o.wrap, 80), zoom = 0.9 },
      top = { height = o.height or 0.4, wrap = false, zoom = 0.9 },
    },
    truncate = pick(o.truncate, { lines = 4, open_latest = true }),
    focus = pick(o.focus, true),
    handlers = { close = view.close, reload = function() end },
    keys = vim.tbl_extend("force", defaults.keys, o.keys or {}),
    mode = o.mode,
    style = o.style,
    bar = pick(o.bar, defaults.view.bar),
    hints = o.hints,
    auto_close = o.auto_close,
    heading = o.heading,
    agent = o.agent,
    speakers = o.speakers,
    session = o.session,
    total = o.total,
  })
end

return M
