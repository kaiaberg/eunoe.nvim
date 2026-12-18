# eunoe.nvim

[![Tests](https://github.com/kaiaberg/eunoe.nvim/actions/workflows/tests.yml/badge.svg)](https://github.com/kaiaberg/eunoe.nvim/actions/workflows/tests.yml)

> But Eunoe behold, that yonder rises;
> Lead him to it, and, as thou art accustomed,
> Revive again the half-dead virtue in him.
>
> — Beatrice, *Purgatorio* XXXIII (trans. Longfellow)

Shows a coding agent's conversation in Neovim: your earlier prompts and
the agent's replies, starting with
[Claude Code](https://claude.com/claude-code). When you press `Ctrl+G` in
Claude Code to write a prompt in Neovim, the conversation disappears
behind the editor, and "about your point 3" means scrolling back after
you're done. `:Eunoe` opens it in a split next to the prompt, so you can
read it, jump between turns and quote from it while you write.

It also works as a side panel next to an agent running in another
terminal or tmux pane.

eunoe only reads the agent's transcript files on your machine. It sends
nothing anywhere and never changes the transcript.

## Contents

- [Requirements](#requirements)
- [Installation](#installation)
- [Usage](#usage)
- [The raw log](#the-raw-log)
- [Which session it shows](#which-session-it-shows)
- [Long prompts and replies](#long-prompts-and-replies)
- [Artifacts](#artifacts)
- [Modes: one line per message, everything open](#modes-one-line-per-message-everything-open)
- [Quoting into the prompt](#quoting-into-the-prompt)
- [Commands](#commands)
- [Mappings](#mappings)
- [Configuration](#configuration)
- [Colors](#colors)
- [Lua API](#lua-api)
- [Status line](#status-line)
- [Agents](#agents)
- [Limitations](#limitations)
- [Why "eunoe"?](#why-eunoe)

## Requirements

- Neovim 0.11 or newer
- Claude Code, with Neovim as its editor (see [Installation](#installation))
- `ps`, to find the agent Neovim was started from (on macOS and Linux it's
  always there)
- Optional: a [Nerd Font](https://www.nerdfonts.com) for the icons in the
  headings (or `heading = { icons = false }`)

## Installation

With Neovim's built-in `vim.pack` (0.12+):

```lua
vim.pack.add({ "https://github.com/kaiaberg/eunoe.nvim" })
```

With [lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{ "kaiaberg/eunoe.nvim", opts = {} }
```

`setup()` is optional; call it only to change the
[defaults](#configuration). eunoe maps no keys by itself. To open it with
a key, map `<Plug>(eunoe-toggle)`, e.g.:

```lua
vim.keymap.set("n", "<leader>e", "<Plug>(eunoe-toggle)")
```

Claude Code opens the editor from `$VISUAL`, then `$EDITOR`, so for
`Ctrl+G`:

```sh
export VISUAL=nvim
```

To open the split by itself whenever you press `Ctrl+G`, set
`view = { auto_open = true }`. The cursor stays in the prompt, and in a
Neovim not started from an agent nothing happens. eunoe must load at
startup for this (with lazy.nvim, don't lazy-load it on `cmd`).

Run `:checkhealth eunoe` to check the setup. It also shows which session
eunoe finds from where you run it.

## Usage

Press `Ctrl+G` in Claude Code and run `:Eunoe`. A split opens across
the top with every turn of the session, newest at the bottom, scrolled to
the latest reply. Your cursor stays in the prompt; `Ctrl-w k` takes you
to the split to use its keys or quote from it:

```
╭─ #6/12 · You · 09:30 ───────────────────────────────────────
│ Can you make the parser skip system reminders?
╰────────────────────────────────────────────────────────────
╭─ #6/12 · Claude [claude-opus-5-5] · ⏱ 45s · 09:31 ──────────
│ Yes. Three changes:
│
│ 1. …
╰────────────────────────────────────────────────────────────
```

Turns are numbered, so "turn 6, point 2" means the same thing to you and
the agent. Each message sits in a box in its speaker's
[color](#colors) (gray for you, orange for Claude). Each heading has an
icon (left out in these examples) and a time: when you sent the prompt,
or when the reply finished, with its model and how long it took. The
box is open on the right, so long code lines don't break it, and it
needs no extra lines: its top is the heading, its bottom the blank line
between messages. What the headings show is a [template](#heading-format).

The box is drawn on top of the text, and the heading line is the text of
the heading itself (`#6/12 · You · 09:30`), so `/#6\/` finds turn 6. The
icon is drawn on top too, so searching skips it and yanking doesn't copy
it. The headings aren't Markdown `#` headings,
so Markdown renderers like
[render-markdown.nvim](https://github.com/MeanderingProgrammer/render-markdown.nvim)
leave them alone. The rest is plain read-only Markdown: search it, yank
from it, and use your Markdown plugins.

| Key | Does |
|---|---|
| `]]` / `[[` | Next / previous turn |
| `za`, `zo`, `zc` … | Open and close [truncated text](#long-prompts-and-replies) and messages |
| `>` | Visual mode: [quote](#quoting-into-the-prompt) the selection into the prompt |
| `o` | [One line per message](#modes-one-line-per-message-everything-open) |
| `p` | [A few lines per message](#modes-one-line-per-message-everything-open) (the default) |
| `O` | Everything open |
| `gz` | Zoom the split to 90% of the screen, for long code lines, and back |
| `gl` | Switch the [layout](#layouts): across the top, or a column at the right |
| `R` | Reload, e.g. after the agent wrote more |
| `q` | Close |
| `g?` | These keys in `:help` |

A line at the top of the split lists these keys, with the current mode
and zoom highlighted. It's the window's `'winbar'`, so it stays put when
you scroll; `view = { hints = false }` turns it off.

## Layouts

The split opens across the top of the editor, full width, like Claude
Code's own output. `gl` switches to a column at the right instead, as wide
as the text (80 columns, `view.right.wrap`, plus the box's side). Resize
either one and the text wraps again to fit. Code blocks and tables aren't
wrapped; for a long code line, `gz` zooms the split (its width in the
column layout, its height in the top layout) while prose keeps its wrap
and the boxes grow to the widest line.

`:Eunoe` again closes the split. When you're done with the prompt,
`:wq` as usual: the split closes with it and Neovim exits
(`view.auto_close`).

Before the first prompt of a session there is nothing to show yet; eunoe
says "No conversation yet".

## The raw log

The split shows the conversation; the agent's log (its transcript, JSON
Lines for Claude Code) has everything else. `:Eunoe log` opens it in a new
window, like `:help`, so `:q` closes the log and nothing else. Neovim's
command modifiers place the window: `:tab Eunoe log`, `:vert Eunoe log`,
`:botright Eunoe log`. It opens at its end, read-only and not modifiable,
since the agent keeps writing to it (`:set modifiable noreadonly` if you
mean it), and with `'autoread'`, so `:checktime` shows what the agent wrote
since.

## Which session it shows

- **Started from the agent:** after `Ctrl+G`, Neovim runs as a child of
  Claude Code. eunoe walks up Neovim's parent processes and shows the
  session of the nearest agent among them. This is always the right one,
  however many agents run.
- **Next to the agent:** otherwise it looks for sessions running in
  Neovim's current directory. If there are several, it asks which one and
  remembers the choice.

It follows `/clear` and `/resume`: each `:Eunoe` (and `R`) reads the
session again.

## Long prompts and replies

In compact mode (the default), prompts and replies longer than
`truncate.lines` (4) lines show their first lines; the rest sits in a
closed fold:

```
… 23 more lines (za to expand)
```

The newest reply stays open, since it's usually the one you're answering
(`zc` closes it). Code blocks are never split: when the cut would fall
inside one, the text before the block is shown instead, or, when the
block starts the message, its first lines.

Compact mode wraps text at the window's width, so a line is a screen
row. In the column layout, lines longer than 80 characters are broken at
spaces too, in every mode, so long paragraphs fold in compact mode. Code
blocks and tables stay as they are, list items keep their indent, and
quotes keep their `>`. Yanking with `y` copies these line breaks;
quoting doesn't.

Both are [configurable](#configuration): `truncate = false` turns
truncation off, and `view = { right = { wrap = false } }` turns the
column's wrapping off.

## Artifacts

When Claude publishes an artifact, a web page on claude.ai, eunoe shows a
link to it in the reply, where it was published:

```markdown
[Artifact: Trip plan · v3](https://claude.ai/artifact/…)
```

`gx` (a Neovim default) opens it in your browser. An artifact published
several times in one turn shows once, with its last version. In compact
mode the link stays visible when the text around it is folded.

The heading of a reply with artifacts has an icon (nf-cod-browser), with
their number when there are several, so you can find them in one-line mode.
Change it with `heading = { icons = { artifact = "…" } }`. If you set your
own [heading format](#heading-format), add `{artifacts}` to it.

## Modes: one line per message, everything open

Every message is a fold, so the split has three modes:

| Mode | Shows | Keys |
|---|---|---|
| `oneline` | One line per message | `o`, `zM` |
| `compact` | Messages open, long text cut to `truncate.lines` | `p`, `zm`, `zr` |
| `expanded` | Everything open | `O`, `zR` |

`o`, `p` and `O` switch to their mode; a key for the mode that's on does
nothing. `view.mode` (compact by default) is the mode the split opens in,
and its label in the hint line is underlined. The cursor stays on its
message. `:Eunoe mode oneline` and
`require("eunoe").mode("oneline")` switch by name, and `view.mode` sets
the mode the split opens in. After that, the mode is kept when you press
`R` or open the split again.

One-line mode shows each message's heading and the start of its text.
Use it to skim a long session or find a message, then open it with `za`,
or all of them with `p`:

```
#6/12 · You · 09:30                               Can you skip system reminders?
#6/12 · Claude [claude-opus-5-5] · ⏱ 45s · 09:31  Yes. Three changes:…
#7/12 · You · 09:41                               Why drop empty turns?
```

Numbers are padded to the same width, and the headings too, so the
messages line up.

Searching with `/` opens the messages that match. Expanded mode shows
everything, e.g. to read or search a whole session.

## Quoting into the prompt

Select text in the eunoe split and press `>`. eunoe inserts it as a
blockquote in the window you came from (the prompt): on a blank line at
the cursor, or below the cursor line if it has text. The cursor then
waits on the line after the quote, ready for your comment:

```markdown
> Three changes: skip the tags, keep the order, and drop empty turns.

Why drop empty turns?
```

The quote uses the original text, not the folded or wrapped lines on
screen. A characterwise selection (`v`) quotes exactly what you selected,
a linewise one (`V`) whole lines. A selection over closed folds quotes
everything in them, e.g. whole messages in one-line mode.

Quote short passages. The agent already has the conversation, and every
quoted line is sent again.

## Commands

| Command | Does |
|---|---|
| `:Eunoe` | Open the split, or close it |
| `:Eunoe all` | Open the split with every turn, also when `turns` is set |
| `:Eunoe mode [mode]` | Switch to `compact`, `oneline` or `expanded`, or show the mode |
| `:Eunoe zoom` | Zoom the split, and back |
| `:Eunoe layout [layout]` | Switch to `top` or `right`, or show the layout |
| `:Eunoe log` | Open the session's [log](#the-raw-log) read-only in a new window; `:tab Eunoe log` in a tab |
| `:checkhealth eunoe` | Check the setup and the current session |

## Mappings

Global mappings exist only as `<Plug>` mappings:

| Mapping | Mode | Does |
|---|---|---|
| `<Plug>(eunoe-toggle)` | Normal | Like `:Eunoe` |
| `<Plug>(eunoe-quote)` | Visual | Quote the selection (in the eunoe split) |

The keys inside the split are set in `keys` (see below); `false` leaves a
key unmapped.

## Configuration

The defaults:

```lua
require("eunoe").setup({
  -- How many turns :Eunoe shows, the newest; nil shows all of them.
  -- :Eunoe all always shows all of them.
  turns = nil,
  view = {
    -- Where the split opens: "top" (across the top) or "right" (a column).
    -- gl switches between them.
    layout = "top",
    -- The "right" layout: a column at the right of the editor.
    right = {
      -- Width: a fraction of the editor's columns (< 1) or a number of
      -- columns. nil fits the text: wrap + 3 (0.4 without wrap).
      width = nil,
      -- Width when zoomed (gz), for long code lines: a fraction or columns.
      zoom = 0.9,
      -- Break lines longer than this at spaces (not in code blocks or
      -- tables), so long paragraphs fold in compact mode too. false keeps
      -- lines as they are.
      wrap = 80,
    },
    -- The "top" layout: a band across the top of the editor, full width.
    top = {
      -- Height: a fraction of the editor's rows (< 1) or a number of rows.
      height = 0.4,
      -- Height when zoomed (gz): a fraction or rows.
      zoom = 0.9,
      -- As in right, but the text uses the full width by default.
      wrap = false,
    },
    -- Move the cursor into the split when it opens. By default it stays
    -- where it was, e.g. in the prompt.
    focus = false,
    -- Open the split when Neovim starts from an agent (Ctrl+G). The
    -- cursor stays in the prompt; without an agent nothing happens.
    auto_open = false,
    -- A line of key hints at the top of the split ('winbar').
    hints = true,
    -- When you quit the last other window (:q, :wq, ZZ), close the split
    -- too, so Neovim exits and the agent gets your prompt. :close and
    -- :only don't count.
    auto_close = true,
    -- The mode the split opens in: "compact", "oneline" or "expanded".
    mode = "compact",
  },
  -- Keys in the eunoe split (buffer-local). false leaves a key unmapped.
  keys = {
    close = "q",
    next_turn = "]]",
    prev_turn = "[[",
    reload = "R",
    quote = ">", -- Visual mode
    oneline = "o", -- one line per message
    compact = "p", -- a few lines per message
    expanded = "O", -- everything open
    zoom = "gz", -- zoom the split, and back
    layout = "gl", -- switch the layout, top or right
    help = "g?", -- the keys in :help
  },
  -- In compact mode, long prompts and replies show their first lines; the
  -- rest goes into a closed fold. The newest reply starts open. false turns
  -- truncation off.
  truncate = {
    -- Lines to show before folding the rest. A code block is never split.
    lines = 4,
  },
  -- What the message headings show, as a template (see "Heading format").
  heading = {
    -- The heading lines of your prompts and of the agent's replies.
    format = {
      user = "#{n}/{total} · {icon} {name} · {time}",
      agent = "#{n}/{total} · {icon} {name} [{.message.model}] · {artifacts} · ⏱ {duration} · {time}",
    },
    -- Icons in the headings (Nerd Font glyphs). false turns them off,
    -- e.g. without a Nerd Font.
    icons = {
      user = "\u{f007}", -- nf-fa-user
      -- nil: the agent's own icon (Claude Code: nf-cod-claude), or
      -- nf-md-robot for agents without one.
      agent = nil,
      artifact = "\u{eaae}", -- nf-cod-browser: a reply with artifacts
    },
  },
})
```

The Claude icon (nf-cod-claude) is only in recent Nerd Fonts releases. If
it shows as a box while the other icons work, update the font, or use
the robot instead: `heading = { icons = { agent = "\u{f06a9}" } }`.

### Heading format

`heading.format` is a template for each heading: one for your prompts
(`user`) and one for the agent's replies (`agent`). A plain string sets
both. Placeholders are in braces:

| Placeholder | Shows | Your prompts | Replies |
|---|---|---|---|
| `{n}` | The turn number | yes | yes |
| `{total}` | The turns in the session | yes | yes |
| `{icon}` | The speaker's icon | yes | yes |
| `{name}` | "You", or the agent's name | yes | yes |
| `{time}` | When the prompt was sent, or the reply finished: `09:30` today, `Nov 10 09:30` before | yes | yes |
| `{duration}` | How long the reply took, e.g. `45s`, `3m 12s` | | yes |
| `{artifacts}` | An icon when the reply has [artifacts](#artifacts), with their number when there are several | | yes |
| `{.path}` | Any value of the message's JSON record, e.g. `{.message.model}` | yes | yes |

The leading dot makes a placeholder a path into the JSON record that the
agent wrote for the message, as in `jq`. For Claude Code:

| Path | Example | Your prompts | Replies |
|---|---|---|---|
| `{.message.model}` | `claude-opus-5-5` | | yes |
| `{.effort}` | `medium` | | yes |
| `{.gitBranch}` | `main` | yes | yes |
| `{.cwd}` | `/home/you/project` | yes | yes |
| `{.version}` | `2.1.347` | yes | yes |

A reply can have many records; paths read its last one. Values are shown as
they are stored, and a path that leads to nothing, or not to text or a
number, is empty. To see what there is, look at a line of the session's
`.jsonl` file in `~/.claude/projects`. The format is internal to Claude
Code, so a path can stop working after an update.

The defaults:

```lua
format = {
  user = "#{n}/{total} · {icon} {name} · {time}",
  agent = "#{n}/{total} · {icon} {name} [{.message.model}] · {artifacts} · ⏱ {duration} · {time}",
}
```

The template is split into fields at `·`. A field whose placeholders are
all empty is left out with its `·`, and `[…]` is a group: it's shown
(brackets included) only when a placeholder inside has a value, so
`[{.message.model}]` disappears when the model is unknown. `**text**` is bold in
the speaker's color, like `{icon}`, `{name}` and `{artifacts}`; everything
else is plain text. For example:

```lua
format = { agent = "{n} out of {total} · {name} · {duration}" }
format = "**#{n}** {name} [{.message.model}] · {.gitBranch}"
```

`setup()` warns about unknown options and wrong values, and
`:checkhealth eunoe` lists them again.

### Upgrading from 0.6

The split now opens across the top, in compact mode. For a column at the
right, as before, set `view = { layout = "right" }`. These options
changed:

| 0.6 | Now |
|---|---|
| `view.width` | `view.right.width` |
| `view.zoom` | `view.right.zoom`, `view.top.zoom` |
| `view.wrap` | `view.right.wrap`, `view.top.wrap` |
| `view.mode = "default"` | `view.mode = "compact"` |
| `truncate.chars`, `truncate.prompt`, `truncate.reply` | `truncate.lines` (lines, not characters) |
| `heading.number`, `heading.separator`, `heading.names`, `heading.time` | [`heading.format`](#heading-format) |

`view.style`, `view.bar`, `heading.pad`, `truncate.open_latest` and
`keys.cycle` are gone; eunoe does what their defaults did. The `EunoeTime`
highlight group is gone too: the time is part of the heading.

## Colors

The split uses these highlight groups. Colorschemes can set them, and so
can you (after `:colorscheme`, which clears all groups). eunoe never
overwrites a group a colorscheme or you set.

| Group | Default |
|---|---|
| `EunoeUser` | Your prompts' headings and boxes: slate gray `#8A93A6`, adjusted |
| `EunoeAgent` | Agents without a color of their own: linked to `Title` |
| `EunoeAgentClaude` | Claude Code's replies: Claude's orange `#D97757`, adjusted |
| `EunoeHeading` | The plain text of the headings: `Normal`'s color |
| `EunoeOneline` | The text in one-line mode: linked to `Normal` |
| `EunoeFolded` | Closed folds in the split (it maps `Folded` to this): linked to `Normal` |
| `EunoeTruncated` | The "… 23 more lines" line: linked to `Comment` |
| `EunoeWinBar` | The hint line (it maps `WinBar` and `WinBarNC` to this): linked to `Normal` |
| `EunoeHint` | The hints' words: linked to `Comment` |
| `EunoeHintKey` | The hints' keys: linked to `Special` |
| `EunoeHintOn` | The current mode, and the zoom when it's on: linked to `Title` |
| `EunoeHintDefault` | The mode `view.mode` opens in, when it's not on: linked to `Underlined` |

```lua
vim.api.nvim_set_hl(0, "EunoeUser", { fg = "#7aa2f7", bold = true })
```

The speaker colors are adjusted to your background: eunoe keeps the hue
and changes the lightness until the color has 4.5:1 contrast with the
background (the WCAG minimum for text). So Claude's orange is darker on
light themes and still orange. It follows `:colorscheme` and
`'background'`, and each color has a 256-color fallback for terminals
without true color.

## Lua API

```lua
local eunoe = require("eunoe")

eunoe.open()              -- open (or refresh) the split
eunoe.open({ all = true })
eunoe.close()
eunoe.toggle()
eunoe.mode("oneline")     -- switch modes; eunoe.mode() returns the mode
eunoe.zoom()              -- zoom the split, and back
eunoe.layout("right")     -- switch the layout; eunoe.layout() returns it
eunoe.log({ mods = { tab = 1 } }) -- the log, read-only (mods: as nvim_cmd() takes them)

-- The current session's turns, oldest first, for pickers and other
-- plugins. Each turn: { n = 6, prompt = "…", reply = "…", time = "…" },
-- and when known reply_time, duration_ms, artifacts ({ title, url,
-- version, path, at } each), and prompt_record and reply_record: the
-- JSON records as the agent wrote them.
eunoe.turns({ n = 5 }, function(turns, session)
  -- session: { id, pid, reader, transcript, … }
end)
```

## Status line

eunoe draws no status line. It exposes data, and you build the
component in lualine, heirline or a plain `'statusline'`:

- `vim.b.eunoe_status`: a table in the eunoe buffer.
- `User EunoeStatus`: fires when the table changes, with the table in
  `ev.data`.
- `require("eunoe").status()`: the same table, computed when called, or
  `nil` when the split isn't open.

```lua
{
  buf = 12,                -- the eunoe buffer
  agent = "Claude Code",   -- the agent's display name
  reader = "claude",
  session = "77044140-…",  -- the session id
  turns = 41,              -- turns shown
  total = 41,              -- turns in the session
  mode = "compact",        -- "oneline", "compact" or "expanded"
  turn = 38,               -- the turn at the cursor (nil above it)
  role = "reply",          -- "prompt" or "reply"
  speaker = "Claude",      -- "You" or the agent's name
  loaded = 1794400000,     -- when the session was read (os.time())
  zoomed = false,          -- whether the split is zoomed
}
```

The cursor fields follow the cursor: the event fires when the cursor
moves to another message, not on every move.

A lualine component, shown in the eunoe window only:

```lua
local function eunoe()
  local s = vim.b.eunoe_status
  return ("%s · turn %s/%d · %s"):format(s.agent, s.turn or "–", s.total, s.mode)
end
require("lualine").setup({
  sections = {
    lualine_c = {
      { eunoe, cond = function() return vim.b.eunoe_status ~= nil end },
    },
  },
})
```

A plain `'statusline'` for the eunoe window:

```lua
vim.api.nvim_create_autocmd("User", {
  pattern = "EunoeStatus",
  callback = function(ev)
    local s, win = ev.data, vim.fn.bufwinid(ev.data.buf)
    if win ~= -1 then
      vim.wo[win].statusline = ("%s · turn %s/%d · %s"):format(s.agent, s.turn or "–", s.total, s.mode)
    end
  end,
})
```

In heirline, update the component on the event:
`update = { "User", pattern = "EunoeStatus" }`.

## Agents

| Agent | Support |
|---|---|
| Claude Code | Built in. Last checked with Claude Code 2.1.322 |

Claude Code's transcript format is internal and undocumented, and it
changes between releases. eunoe skips what it doesn't know rather than
failing, so after an update it may show less, not break.
`:checkhealth eunoe` compares the running version with the last checked
one and warns about records it doesn't recognize; please report those.
eunoe respects `$CLAUDE_CONFIG_DIR`.

### Other agents

Support for another agent is a *reader*: one function that finds the
agent's sessions for this Neovim and one that turns a transcript into
turns. Register it from your config or your own plugin, and it gets the
same split, folds, quoting and API:

```lua
require("eunoe").register_reader("myagent", {
  -- Sessions for this Neovim. ctx.chain holds Neovim's ancestor pids
  -- (nearest first), ctx.cwd its working directory.
  -- via = "parent": the session's pid is in ctx.chain.
  -- via = "cwd": the session runs in ctx.cwd.
  detect = function(ctx)
    return { { id = "…", pid = 123, via = "parent", transcript = "/path/to/log" } }
  end,
  -- Parse a transcript (whatever detect put there) into turns, then call
  -- cb(turns), or cb(nil, err). A missing transcript: cb(nil, "ENOENT: …").
  read = function(transcript, cb)
    -- Optional per turn, for the headings: time and reply_time (ISO, UTC),
    -- duration_ms, and prompt_record and reply_record (tables) for paths.
    -- artifacts ({ { title = "…", url = "…" } }) shows links in the reply.
    cb({ { n = 1, prompt = "…", reply = "…" } })
  end,
  -- Optional: label = "My Agent" (for messages), speaker = "Mine" (name
  -- in the reply headings), icon = "…", color = "#rrggbb" (its
  -- EunoeAgentMyagent group), tested_version = "1.2.3",
  -- health = function(health) … end (extra checks for :checkhealth).
})
```

The nearest agent among Neovim's parents wins across all readers.
Registering a reader under the name `claude` replaces the built-in one;
`register_reader("claude", false)` turns it off.

## Limitations

- **No live updates.** In the `Ctrl+G` editor the agent waits for your
  prompt anyway; next to a running agent, press `R`.
- **Prompts and replies only.** Tool calls, their output and thinking
  aren't shown, except for links to [artifacts](#artifacts).
- **Subagents and compaction:** subagent conversations are left out.
  After `/compact` eunoe still shows the earlier turns, as the transcript
  keeps them.
- Windows is untested.

## Why "eunoe"?

In Dante's *Purgatorio*, two rivers flow at the top of Mount Purgatory.
Lethe washes away the memory of past sins, and Eunoe, a river Dante made
up (from the Greek for "good mind"), brings back the memory of the good
that was done. Dante drinks from Eunoe in the last canto of
*Purgatorio*, just before he climbs into Paradise. This plugin does a
smaller job: when the agent's screen is hidden behind your editor, it
brings the conversation back. The name is also a nod to its sibling
plugin, [vergil.nvim](https://github.com/kaiaberg/vergil.nvim): Virgil
guides Dante most of the way up the mountain but leaves him shortly
before he reaches Eunoe.

## License

[MIT](LICENSE)
