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

--- `n` numbered lines of 40-odd characters.
function M.long(n, prefix)
  local out = {}
  for i = 1, n do
    out[i] = (prefix or "line ") .. i .. " " .. string.rep("x", 40)
  end
  return out
end

--- Run the loop until `done()` is true or the timeout passes.
function M.wait(done, ms)
  M.truthy(vim.wait(ms or 2000, done, 5), "timed out")
end

--- Close every window but one, wipe eunoe's buffers and forget what it
--- keeps between openings.
function M.reset()
  local state = require("eunoe.state")
  vim.cmd("silent! tabonly!")
  vim.cmd("silent! only")
  vim.cmd("enew!")
  for buf in pairs(state.bufs) do
    if vim.api.nvim_buf_is_valid(buf) then
      vim.api.nvim_buf_delete(buf, { force = true })
    end
  end
  state.bufs, state.kept = {}, {}
end

--- Speakers for `render()` and the split.
---@param agent string?
---@param icons { user: string?, agent: string? }?
function M.speakers(agent, icons)
  icons = icons or {}
  return {
    prompt = { name = "You", hl = "EunoeUser", icon = icons.user },
    reply = { name = agent or "Agent", hl = "EunoeAgent", icon = icons.agent },
  }
end

--- The folds of cut text: `{ first, last }` lines of each.
---@param rendered eunoe.Rendered
---@return integer[][]
function M.folds(rendered)
  local out = {}
  for _, m in ipairs(rendered.messages) do
    for _, f in ipairs(m.folds) do
      out[#out + 1] = { f.first, f.last }
    end
  end
  return out
end

--- Show turns in the split, focused, in the "right" layout unless `o` says
--- otherwise. Sets eunoe's options.
---@param turns eunoe.Turn[]
---@param o table? Options by their short names: `view.*`, `width`, `wrap` (of the right layout), `height` (of the top one), `keys`, `truncate`, `heading`; and `speakers`, `session`, `total`.
---@return integer win, integer buf
function M.show(turns, o)
  o = o or {}
  local config, state = require("eunoe.config"), require("eunoe.state")
  local view = { right = { width = o.width, wrap = o.wrap }, top = { height = o.height }, layout = "right" }
  for _, name in ipairs({ "layout", "mode", "hints", "auto_close" }) do
    if o[name] ~= nil then
      view[name] = o[name]
    end
  end
  local truncate = o.truncate
  if truncate == nil then
    truncate = { lines = 4 }
  end
  config.setup({ view = view, keys = o.keys, truncate = truncate, heading = o.heading })
  if o.layout then
    state.kept.layout = o.layout
  end
  return require("eunoe.view").show({
    turns = turns,
    total = o.total or #turns,
    session = o.session or { reader = "test", id = tostring(math.random(1e9)) },
    speakers = o.speakers or M.speakers(),
  }, { focus = o.focus ~= false, reload = function() end })
end

return M
