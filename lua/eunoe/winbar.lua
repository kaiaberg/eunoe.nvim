--- The line of key hints at the top of the split ('winbar').
local state = require("eunoe.state")
local text = require("eunoe.text")

local M = {}

-- The hints, in order; the ones that don't fit are left out from the end.
-- `keys` are names in `config.keys`, `mode` is the mode a key sets.
local HINTS = {
  { keys = { "oneline" }, text = "one-line", mode = "oneline" },
  { keys = { "compact" }, text = "compact", mode = "compact" },
  { keys = { "expanded" }, text = "expanded", mode = "expanded" },
  { keys = { "zoom" }, text = "zoom" },
  { keys = { "next_turn", "prev_turn" }, text = "turns" },
  { keys = { "quote" }, text = "quote" },
  { keys = { "cycle" }, text = "next mode" },
  { keys = { "close" }, text = "close" },
  { keys = { "reload" }, text = "reload" },
}

local function esc(str)
  return (str:gsub("%%", "%%%%"))
end

---@class eunoe.Hint
---@field key string
---@field text string
---@field on boolean? The mode or the zoom that's on.
---@field default boolean? The mode `view.mode` opens in: its label is underlined.

--- The hints of a window, without the unmapped keys.
---@param st eunoe.State
---@return eunoe.Hint[] items
---@return eunoe.Hint? layout Shows the layout in brackets: "layout[top]".
---@return eunoe.Hint? help
function M.hint_items(st)
  local keys, items = st.config.keys, {}
  for _, hint in ipairs(HINTS) do
    local mapped = {}
    for _, name in ipairs(hint.keys) do
      mapped[#mapped + 1] = keys[name] or nil
    end
    if #mapped > 0 then
      items[#items + 1] = {
        key = table.concat(mapped, " "),
        text = hint.text,
        on = hint.mode == st.mode or (hint.text == "zoom" and st.zoomed ~= false),
        default = hint.mode == st.config.view.mode,
      }
    end
  end
  return items,
    keys.layout and { key = keys.layout, text = "layout[" .. st.layout .. "]" } or nil,
    keys.help and { key = keys.help, text = "help" } or nil
end

--- 'winbar' of the eunoe window: key hints, the current mode and zoom
--- highlighted. At the right end: the layout, then `help`.
---@return string
function M.render()
  local win = vim.g.statusline_winid
  local st = state.of(win)
  if not st then
    return ""
  end
  local items, layout_hint, help = M.hint_items(st)
  local room = vim.api.nvim_win_get_width(win) - 1
  local function w(item)
    return text.width(item.key) + 1 + text.width(item.text)
  end
  if help then
    room = room - w(help) - 2
  end
  local function piece(item)
    local key_hl, text_hl = "EunoeHintKey", "EunoeHint"
    if item.default then
      text_hl = "EunoeHintDefault"
    end
    if item.on then
      key_hl, text_hl = "EunoeHintOn", "EunoeHintOn"
    end
    return ("%%#%s#%s %%#%s#%s"):format(key_hl, esc(item.key), text_hl, esc(item.text))
  end
  local parts = {}
  for _, item in ipairs(items) do
    local need = w(item) + (#parts > 0 and 2 or 0)
    if need > room then
      break
    end
    room = room - need
    parts[#parts + 1] = piece(item)
  end
  local bar = " " .. table.concat(parts, "%#EunoeHint#  ")
  -- The layout is the first to go: it only shows when the hints fit too.
  local right = {}
  if layout_hint and room >= w(layout_hint) + (help and 2 or 0) then
    right[#right + 1] = piece(layout_hint)
  end
  if help then
    right[#right + 1] = piece(help) .. " "
  end
  if #right > 0 then
    bar = bar .. "%=" .. table.concat(right, "%#EunoeHint#  ")
  end
  return bar .. "%*"
end

return M
