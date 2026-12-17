--- Numbers and times as short text, for headings and fold lines.
local M = {}

--- A duration as `45s`, `3m 12s` or `1h 05m`, or nil.
---@param ms integer?
---@return string?
function M.duration(ms)
  if type(ms) ~= "number" then
    return nil
  end
  local s = math.floor(ms / 1000 + 0.5)
  if s < 60 then
    return s .. "s"
  elseif s < 3600 then
    return ("%dm %02ds"):format(math.floor(s / 60), s % 60)
  end
  return ("%dh %02dm"):format(math.floor(s / 3600), math.floor(s % 3600 / 60))
end

--- A token count as `240`, `21.2k` or `1.3M`, or nil.
---@param n integer?
---@return string?
function M.tokens(n)
  if type(n) ~= "number" then
    return nil
  elseif n < 1000 then
    return tostring(n)
  elseif n < 100000 then
    return ("%.1fk"):format(n / 1000)
  elseif n < 1000000 then
    return ("%.0fk"):format(n / 1000)
  end
  return ("%.1fM"):format(n / 1000000)
end

--- A number with thousands separators: `1,615`.
---@param n integer
---@return string
function M.count(n)
  local s = tostring(n)
  return (s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", ""))
end

--- Seconds since the epoch for an ISO 8601 UTC timestamp
--- (`2026-11-11T09:30:00.123Z`), or nil.
---@param iso string?
---@return integer?
function M.epoch(iso)
  local y, mo, d, hh, mm, ss = tostring(iso):match("^(%d+)-(%d+)-(%d+)T(%d+):(%d+):(%d+)")
  if not y then
    return nil
  end
  -- os.time() reads the table as local time; shift by the UTC offset at
  -- that moment.
  local t = os.time({ year = y, month = mo, day = d, hour = hh, min = mm, sec = ss, isdst = false })
  local utc = os.date("!*t", t)
  utc.isdst = false
  return t + (t - os.time(utc))
end

--- A timestamp as local time: `09:30` today, `Nov 10 09:30` before.
---@param iso string?
---@param now integer? Seconds since the epoch (for tests).
---@return string?
function M.clock(iso, now)
  local t = M.epoch(iso)
  if not t then
    return nil
  end
  if os.date("%Y-%m-%d", t) == os.date("%Y-%m-%d", now or os.time()) then
    return os.date("%H:%M", t)
  end
  return os.date("%b %d %H:%M", t)
end

return M
