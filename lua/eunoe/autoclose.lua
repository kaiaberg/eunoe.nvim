--- `view.auto_close`: quit Neovim (or the tab page) when only eunoe windows
--- would be left. `:wq` in the `Ctrl+G` editor must end the editor, which the
--- agent waits for. Only quitting counts (`:q`, `:wq`, `:x`, `ZZ`, `:q!`, via
--- `QuitPre`), not `:close` or `:only`, and only in a non-eunoe window.
local config = require("eunoe.config")
local state = require("eunoe.state")

local M = {}

-- Replaced in tests: what runs when the last window to keep is eunoe's.
function M._quit()
  -- No bang: unsaved hidden buffers still stop it, as for any `:q`.
  pcall(vim.cmd, "quit")
end

--- After a window was quit: if the current tab page has only eunoe
--- windows left (floating ones aside), close them, or quit Neovim when it
--- is the last tab page.
function M.close_if_alone()
  local wins = vim.tbl_filter(function(w)
    return vim.api.nvim_win_get_config(w).relative == ""
  end, vim.api.nvim_tabpage_list_wins(0))
  if #wins == 0 then
    return
  end
  for _, w in ipairs(wins) do
    if not state.of(w) then
      return
    end
  end
  if #vim.api.nvim_list_tabpages() > 1 then
    vim.cmd("tabclose")
  else
    vim.api.nvim_set_current_win(wins[1])
    M._quit()
  end
end

local done = false

function M.setup()
  if done then
    return
  end
  done = true
  local group = vim.api.nvim_create_augroup("eunoe.auto_close", { clear = true })
  local quitting = false
  vim.api.nvim_create_autocmd("QuitPre", {
    group = group,
    callback = function()
      quitting = config.options.view.auto_close and not state.of()
      -- A quit that fails (unsaved changes) closes no window: forget it.
      vim.schedule(function()
        quitting = false
      end)
    end,
  })
  vim.api.nvim_create_autocmd("WinClosed", {
    group = group,
    callback = function()
      if quitting then
        quitting = false
        vim.schedule(M.close_if_alone)
      end
    end,
  })
end

return M
