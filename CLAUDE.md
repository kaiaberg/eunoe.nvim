# eunoe.nvim

## Modules (`lua/eunoe/`)

A session is read into turns, rendered to lines and messages, and drawn in
the split:

- `session` finds the agent's session, `readers/` parse its transcript.
- `heading` (templates), `text` and `format` are plain helpers; `render`
  turns turns into lines and `messages`. None of them touch windows.
- `state` holds each split's state, the mode and layout kept between
  openings, and the status data.
- `layout` opens and sizes the split, one table per layout.
- `draw` (boxes, icons, left column, fold lines), `winbar` (key hints),
  `quote`, `place` (cursor, scroll position and folds across redraws) and
  `autoclose` each do one part of the split.
- `view` ties them together: opening, redrawing, modes, zoom and keys. No
  module but `init` requires it.

`view.show()` is for a conversation that was just read. What only changes
how it looks (size, mode, layout) redraws and must not go through it.

A new mode, layout or key starts in `config.lua` (`MODES`, `LAYOUTS`,
`defaults.keys`); a layout also needs its table in `layout.lua`, a key its
row in `KEYS` in `view.lua`.

Measure text with `text.width()`, not `strdisplaywidth()`, which depends on
the current window.

## Tests and formatting

- `make test` runs the suite headless (`nvim -n --clean -l tests/run.lua`).
  `EUNOE_TEST=<Lua pattern> make test` runs only the tests whose names match.
  The runner is dependency-free; each `tests/*_spec.lua` returns a table of
  name → function.
- `make fmt` formats with stylua (`lua/ plugin/ tests/`); CI checks the same with
  `stylua --check`, pinned to stylua 2.6.0.
- `tests/docs_spec.lua` requires every config option (`SCHEMA` in
  `config.lua`, which lists the nil defaults too) in `:help` and in the
  defaults blocks of the README and the help, a `*eunoe.<name>()*` tag for
  every function on `require("eunoe")`, help lines of at most 78 columns,
  and resolving `|links|`.

## Headless gotchas

- Don't call `:redrawstatus!` on code paths the tests hit: under `nvim -l`
  (seen with Neovim 0.12.6) it intermittently crashes Neovim with SIGBUS
  (exit code 138), even with an empty 'winbar'. The winbar refreshes on its
  own after mode and zoom changes.
- `WinResized` doesn't fire under `nvim -l`. Tests call
  `require("eunoe.view").on_resized(wins)` directly.
- `normal! m'` (any `:normal`) resets `v:count1`; read the count first.

## Window size

- `nvim_win_get_height()` counts the 'winbar' row, and the eunoe window has
  one (the hint line). Use `vim.fn.winheight()` for text-row math.
