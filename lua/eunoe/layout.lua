--- The split's layouts, "top" (a band across the top) and "right" (a column
--- at the right): opening it, and its sizes. A layout's size is the one that
--- can change: the height at the top, the width at the right.
local M = {}

-- `min`: the smallest size. `spare` and `zoom_spare`: what's left for the
-- other windows, normally and zoomed.
local LAYOUTS = {
  top = {
    split = "above",
    size = "height",
    screen = "lines",
    min = 5,
    spare = 5,
    zoom_spare = 5,
    get = vim.api.nvim_win_get_height, -- 'winbar' included
    set = vim.api.nvim_win_set_height,
  },
  right = {
    split = "right",
    size = "width",
    screen = "columns",
    min = 20,
    spare = 20,
    zoom_spare = 10,
    get = vim.api.nvim_win_get_width,
    set = vim.api.nvim_win_set_width,
  },
}

--- A size option in rows or columns.
---@param layout table
---@param spec number A fraction of the editor (< 1), or rows or columns.
---@param spare integer
---@return integer
local function resolve(layout, spec, spare)
  local screen = vim.o[layout.screen]
  local size = spec < 1 and math.floor(screen * spec) or spec
  return math.max(layout.min, math.min(size, screen - spare))
end

--- The size the split opens with: `view.top.height` or `view.right.width`.
--- Without a width, the column fits the text: `wrap` plus the left column
--- and a margin, or 40% without `wrap`.
---@param name "top"|"right"
---@param opts table `view.top` or `view.right`
---@param left integer Columns of the left column.
---@return integer
function M.normal_size(name, opts, left)
  local layout = LAYOUTS[name]
  local spec = opts[layout.size] or (opts.wrap and opts.wrap + left + 1) or 0.4
  return resolve(layout, spec, layout.spare)
end

--- The size of the zoomed split: `view.top.zoom` or `view.right.zoom`.
---@param name "top"|"right"
---@param opts table
---@return integer
function M.zoomed_size(name, opts)
  return resolve(LAYOUTS[name], opts.zoom, LAYOUTS[name].zoom_spare)
end

---@param win integer
---@param name "top"|"right"
---@return integer
function M.size(win, name)
  return LAYOUTS[name].get(win)
end

---@param win integer
---@param name "top"|"right"
---@param size integer
function M.set_size(win, name, size)
  LAYOUTS[name].set(win, size)
end

--- Open a window for `buf`, without moving the focus.
---@param buf integer
---@param name "top"|"right"
---@param size integer
---@return integer win
function M.open(buf, name, size)
  local layout = LAYOUTS[name]
  local win = vim.api.nvim_open_win(buf, false, { split = layout.split, win = -1, [layout.size] = size })
  vim.wo[win].winfixwidth = layout.size == "width"
  vim.wo[win].winfixheight = layout.size == "height"
  return win
end

--- Columns for text in a window: without the left column and a margin.
---@param win integer
---@param left integer
---@return integer
function M.text_width(win, left)
  return math.max(1, vim.api.nvim_win_get_width(win) - left - 1)
end

--- The width to wrap text at: the layout's `wrap`, or less in a narrower
--- window, since lines that Neovim wraps again are hard to read. Compact
--- mode wraps without the option too, so that its lines count as screen rows.
---@param width integer From `text_width()`.
---@param wrap integer|false|nil
---@param compact boolean
---@return integer|false
function M.wrap_width(width, wrap, compact)
  if wrap then
    return math.max(20, math.min(wrap, width))
  end
  return compact and width
end

--- The width of the boxes: as wide as the widest line (code and tables
--- aren't wrapped), at least `wrap` and at most the window.
---@param width integer From `text_width()`.
---@param wrap integer|false|nil
---@param widest integer
---@return integer
function M.box_width(width, wrap, widest)
  if not wrap then
    return width
  end
  return math.min(width, math.max(M.wrap_width(width, wrap, false), widest)) + 1
end

return M
