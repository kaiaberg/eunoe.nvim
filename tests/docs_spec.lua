local h = require("helpers")
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
local HELP = root .. "/doc/eunoe.txt"

local function read(path)
  return table.concat(vim.fn.readfile(path), "\n")
end

--- The Lua code blocks of the README (```lua) and the help file (>lua).
local function lua_blocks()
  local blocks = {}
  for code in read(root .. "/README.md"):gmatch("```lua\n(.-)\n```") do
    blocks[#blocks + 1] = { "README", code }
  end
  local lines, cur = vim.fn.readfile(HELP), nil
  for _, line in ipairs(lines) do
    if cur then
      if line:match("^%s*<") or line:match("^%S") then
        blocks[#blocks + 1] = { "help", table.concat(cur, "\n") }
        cur = nil
      else
        cur[#cur + 1] = line
      end
    elseif line:match(">lua$") then
      cur = {}
    end
  end
  return blocks
end

--- Every option's dotted path, from the schema: it lists the options whose
--- default is nil too, which `config.defaults` can't.
---@return table<string, boolean>
local function option_paths()
  local paths = {}
  local function walk(fields, prefix)
    for k, schema in pairs(fields) do
      local path = prefix .. k
      if schema.fields then
        walk(schema.fields, path .. ".")
      else
        paths[path] = true
      end
    end
  end
  walk(require("eunoe.config").SCHEMA, "")
  return paths
end

--- The dotted paths a `setup({ ... })` defaults block sets, from its
--- indentation: `nil` values count, which running the code would lose.
---@param code string
---@return table<string, boolean>
local function block_paths(code)
  local paths, stack = {}, {}
  for line in code:gmatch("[^\n]+") do
    local indent, key = line:match("^(%s*)([%w_]+)%s*=")
    if key then
      while #stack > 0 and stack[#stack].indent >= #indent do
        table.remove(stack)
      end
      local names = vim.tbl_map(function(e)
        return e.key
      end, stack)
      names[#names + 1] = key
      paths[table.concat(names, ".")] = true
      if line:match("=%s*{%s*$") then
        stack[#stack + 1] = { indent = #indent, key = key }
      end
    end
  end
  return paths
end

--- The defaults block (`require("eunoe").setup({`) of each document.
---@return { [1]: string, [2]: string }[]
local function defaults_blocks()
  return vim.tbl_filter(function(b)
    return b[2]:match('^%s*require%("eunoe"%)%.setup%({%s*\n')
  end, lua_blocks())
end

--- Whether the help documents the option `path`: a `path ~` heading, or
--- `leaf` in backticks in the section of its nearest documented parent.
---@param lines string[] The help file.
---@param path string
---@return boolean
local function in_help(lines, path)
  local heading = {}
  for i, line in ipairs(lines) do
    local name = line:match("^([%w_.]+) ~$")
    if name then
      heading[name] = i
    end
  end
  if heading[path] then
    return true
  end
  local parent, leaf = path:match("^(.*)%.([^.]+)$")
  while parent and not heading[parent] do
    parent = parent:match("^(.*)%.[^.]+$")
  end
  if not parent then
    return false
  end
  for i = heading[parent] + 1, #lines do
    if lines[i]:match(" ~$") then
      return false
    end
    if lines[i]:find("`" .. leaf .. "`", 1, true) then
      return true
    end
  end
  return false
end

return {
  ["every Lua example compiles"] = function()
    local blocks = lua_blocks()
    h.truthy(#blocks >= 10, "found " .. #blocks .. " blocks")
    for _, b in ipairs(blocks) do
      -- A block is code, or a value such as the status table.
      local ok = loadstring(b[2]) or loadstring("return " .. b[2])
      h.truthy(ok, ("%s example doesn't compile:\n%s"):format(b[1], b[2]))
    end
  end,
  ["the README's plain statusline example works"] = function()
    local code
    for _, b in ipairs(lua_blocks()) do
      if b[1] == "README" and b[2]:find('pattern = "EunoeStatus"', 1, true) and b[2]:find("statusline", 1, true) then
        code = b[2]
      end
    end
    h.truthy(code, "example not found")
    local view = require("eunoe.view")
    assert(loadstring(code))()
    local win = h.show({ { n = 1, prompt = "Hi", reply = "Yo" } }, {
      session = { reader = "claude", id = "abc", label = "Claude Code" },
    })
    h.eq(vim.wo[win].statusline, "Claude Code · turn 1/1 · compact")
    view.close()
    vim.api.nvim_clear_autocmds({ event = "User", pattern = "EunoeStatus" })
  end,
  [":helptags succeeds and :help finds the main tags"] = function()
    local tmp = vim.fn.tempname()
    vim.fn.mkdir(tmp .. "/doc", "p")
    vim.fn.writefile(vim.fn.readfile(HELP), tmp .. "/doc/eunoe.txt")
    vim.cmd.helptags(tmp .. "/doc")
    vim.opt.rtp:prepend(tmp)
    for _, tag in ipairs({ "eunoe.txt", ":Eunoe", ":Eunoe-all", "eunoe-config", "eunoe.turns()", "eunoe-readers" }) do
      vim.cmd.help(tag)
      h.eq(vim.bo.filetype, "help", tag)
      vim.cmd.helpclose()
    end
    vim.opt.rtp:remove(tmp)
  end,
  ["every |link| in the help file resolves"] = function()
    local text = read(HELP)
    local defined = {}
    for tag in text:gmatch("%*([^%s*]+)%*") do
      defined[tag] = true
    end
    for link in text:gmatch("|([^%s|]+)|") do
      -- An exact help tag: `:help` itself would also accept a partial match.
      local builtin = vim.tbl_contains(vim.fn.getcompletion(link, "help"), link)
      h.truthy(defined[link] or builtin, "unresolved |" .. link .. "|")
    end
  end,
  ["lines fit in 78 columns"] = function()
    for i, line in ipairs(vim.fn.readfile(HELP)) do
      h.truthy(vim.fn.strdisplaywidth(line) <= 78, ("line %d is too long: %s"):format(i, line))
    end
  end,
  ["every option, <Plug> mapping and API function is documented"] = function()
    vim.cmd("runtime plugin/eunoe.lua")
    local help, readme = read(HELP), read(root .. "/README.md")
    local options = option_paths()
    h.truthy(vim.tbl_count(options) >= 25, "found " .. vim.tbl_count(options) .. " options")
    h.eq(require("eunoe.config").validate(require("eunoe.config").defaults), {}, "the defaults fit the schema")
    local help_lines = vim.fn.readfile(HELP)
    for path in pairs(options) do
      h.truthy(in_help(help_lines, path), path .. " undocumented in :help")
    end
    local blocks = defaults_blocks()
    h.eq(
      vim.tbl_map(function(b)
        return b[1]
      end, blocks),
      { "README", "help" },
      "one defaults block in each"
    )
    for _, b in ipairs(blocks) do
      local set = block_paths(b[2])
      for path in pairs(options) do
        h.truthy(set[path], ("%s missing from the %s defaults"):format(path, b[1]))
      end
      -- Its names are options, or inside one (the templates of `heading.format`).
      for path in pairs(set) do
        local known = options[path]
        for option in pairs(options) do
          known = known or vim.startswith(path, option .. ".") or vim.startswith(option, path .. ".")
        end
        h.truthy(known, ("%s in the %s defaults is no option"):format(path, b[1]))
      end
    end
    for _, plug in ipairs({ "eunoe-toggle", "eunoe-quote" }) do
      h.truthy(vim.fn.maparg("<Plug>(" .. plug .. ")", plug == "eunoe-quote" and "x" or "n") ~= "", plug)
      h.truthy(help:find("*<Plug>(" .. plug .. ")*", 1, true), plug .. " undocumented in :help")
      h.truthy(readme:find("<Plug>(" .. plug .. ")", 1, true), plug .. " missing from the README")
    end
    for name, fn in pairs(require("eunoe")) do
      if type(fn) == "function" and name ~= "load" then
        h.truthy(help:find("*eunoe." .. name .. "()*", 1, true), "eunoe." .. name .. "() undocumented in :help")
      end
    end
  end,
}
