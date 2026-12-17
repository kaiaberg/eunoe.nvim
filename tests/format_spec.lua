local h = require("helpers")
local format = require("eunoe.format")

return {
  ["duration and tokens: how long, how many"] = function()
    h.eq({ format.duration(45000), format.duration(192000), format.duration(3900000), format.duration(nil) }, {
      "45s",
      "3m 12s",
      "1h 05m",
      nil,
    })
    h.eq({ format.tokens(240), format.tokens(21200), format.tokens(123456), format.tokens(1300000) }, {
      "240",
      "21.2k",
      "123k",
      "1.3M",
    })
  end,
  ["clock: local time today, with the date before"] = function()
    local t = format.epoch("2026-11-11T09:30:00.123Z")
    h.eq(t, 1794389400)
    h.eq(format.clock("2026-11-11T09:30:00Z", t + 60), os.date("%H:%M", t))
    h.eq(format.clock("2026-11-11T09:30:00Z", t + 3 * 86400), os.date("%b %d %H:%M", t))
    h.eq(format.clock("yesterday"), nil)
    h.eq(format.clock(nil), nil)
  end,
}
