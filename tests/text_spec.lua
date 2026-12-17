local h = require("helpers")
local text = require("eunoe.text")

return {
  ["cut: short text isn't folded"] = function()
    h.eq(text.cut({ "short", "text" }, 4), nil)
    h.eq(text.cut(h.long(4), 4), nil, "exactly the limit")
  end,
  ["cut: keeps the first `limit` lines"] = function()
    h.eq(text.cut(h.long(10), 4), 4)
  end,
  ["cut: a fence the cut splits moves before it, when there's text before it"] = function()
    local l = { "intro", "```lua", "x = 1", "y = 2", "z = 3", "```", "after" }
    h.eq(text.cut(l, 3), 1)
    h.eq(text.cut(l, 2), 1)
  end,
  ["cut: a message that starts with a fence shows the first lines of it"] = function()
    local l = { "```", "a", "b", "c", "d", "```", "after" }
    h.eq(text.cut(l, 3), 3)
    h.eq(text.cut({ "```", "a", "unclosed" }, 2), 2)
  end,
  ["cut: a fence that closes within the limit isn't split"] = function()
    h.eq(text.cut({ "a", "```", "x", "```", "b", "c" }, 4), 4)
  end,
  ["cut: nothing to fold when only blank lines remain"] = function()
    h.eq(text.cut({ "x", "", "  " }, 1), nil)
  end,
  ["wrap: breaks long lines at spaces"] = function()
    h.eq(text.wrap({ "one two three four five", "short" }, 10), { "one two", "three four", "five", "short" })
  end,
  ["wrap: list items indent their continuation, quotes repeat >"] = function()
    h.eq(text.wrap({ "- alpha beta gamma delta" }, 12), { "- alpha beta", "  gamma", "  delta" })
    h.eq(text.wrap({ "  12. alpha beta gamma" }, 14), { "  12. alpha", "      beta", "      gamma" })
    h.eq(text.wrap({ "> alpha beta gamma" }, 10), { "> alpha", "> beta", "> gamma" })
  end,
  ["wrap: leaves code blocks, tables and long words alone"] = function()
    local code = { "```", "local x = 'a very long line of code that must not be broken'", "```" }
    h.eq(text.wrap(code, 10), code)
    h.eq(text.wrap({ "| a long | table row |" }, 5), { "| a long | table row |" })
    h.eq(text.wrap({ "see https://example.com/a/very/long/url" }, 10), { "see", "https://example.com/a/very/long/url" })
  end,
  ["wrap: width counts display cells, not bytes"] = function()
    h.eq(text.wrap({ "äöü äöü äöü" }, 7), { "äöü äöü", "äöü" })
  end,
  ["flatten: one line, without fences and Markdown markers"] = function()
    h.eq(
      text.flatten({ "## Plan", "", "> quoted  text", "```lua", "x = 1", "```", "- item" }),
      "Plan quoted text x = 1 - item"
    )
  end,
  ["fences: a block ends at a fence of its own kind, at least as long"] = function()
    local prose = "one two three four"
    for _, block in ipairs({
      { "````markdown", "```lua", prose, "```", prose, "````" },
      { "~~~", "```", prose, "~~~" },
      { "```", "~~~", prose, "```" },
      { "```", "```lua", prose, "````" },
      { "  ```", prose, "  ```  " },
    }) do
      local lines = vim.list_extend(vim.deepcopy(block), { prose })
      local want = vim.list_extend(vim.deepcopy(block), { "one two", "three four" })
      h.eq(text.wrap(lines, 10), want, "only the text after the block wraps")
      h.eq(text.cut(vim.list_extend({ "intro" }, lines), #block), 1, "the cut moves before the block")
    end
    h.eq(text.wrap({ "```", prose }, 10), { "```", prose }, "an unclosed block runs to the end")
  end,
  ["fences: inline code at the start of a line isn't one"] = function()
    h.eq(text.wrap({ "```x``` is code", "one two three four" }, 10), { "```x``` is", "code", "one two", "three four" })
    h.eq(text.flatten({ "```x``` is code", "more" }), "```x``` is code more")
    h.eq(text.flatten({ "[Artifact: A · v2](https://x.test/a)", "", "Done." }), "[Artifact: A · v2] Done.")
  end,
}
