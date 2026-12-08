-- widgets/hover_close.lua - Close a popup once the pointer has left it.
--
-- Watches any number of objects (the bar widget and its popup / menu wibox)
-- for mouse::enter / mouse::leave. When the pointer leaves one of them a short
-- timer starts; entering any watched object cancels it. If the timer runs
-- out, `close` is called. The delay lets the pointer travel from the widget
-- across the gap into its popup without the popup closing.
--
-- Usage:
--   local hover_close = require("widgets.hover_close")
--   local hc = hover_close(function() popup.visible = false end, 0.4)
--   hc:watch(widget)
--   hc:watch(popup)       -- a wibox / popup / awful.menu's .wibox
--   hc:cancel()           -- e.g. right after opening, or after closing

local gears = require("gears")

return function(close, delay)
    local timer = gears.timer({
        timeout = delay or 0.4,
        single_shot = true,
        callback = close,
    })

    local self = {}

    function self:watch(obj)
        obj:connect_signal("mouse::leave", function()
            timer:again()
        end)
        obj:connect_signal("mouse::enter", function()
            timer:stop()
        end)
    end

    function self:cancel()
        timer:stop()
    end

    return self
end
