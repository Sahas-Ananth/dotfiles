-- widgets/calendar.lua - Month calendar popup for a wibar widget (the clock).
--
-- Left click the widget to open / close the calendar. It also closes by
-- itself once the pointer has left both the calendar and the widget. While it is open,
-- scroll down (on the widget or the calendar) for the next month, scroll up
-- for the previous one. Clicking the calendar itself also closes it, and it
-- always reopens on the current month with today highlighted.
--
-- Built on awful.widget.calendar_popup.month. Weeks start on Sunday by default.
--
-- Usage:
--   local calendar = require("widgets.calendar")   -- after beautiful.init()
--   calendar.attach(mytextclock)                   -- defaults
--   calendar.attach(mytextclock, { start_sunday = false })
--
-- Every option can also be set from the theme as beautiful.calendar_widget_<option>.

local awful = require("awful")
local beautiful = require("beautiful")
local gears = require("gears")
local dpi = beautiful.xresources.apply_dpi
local hover_close = require("widgets.hover_close")

local defaults = {
    start_sunday = true,
    week_numbers = false,
    long_weekdays = false,
    position = "tc", -- two letters: t/c/b + l/c/r ("tc" = top centre, under the clock)
    margin = dpi(6), -- gap between the popup and the bar / screen edge
    font = nil, -- nil -> beautiful.font
    spacing = dpi(2), -- gap between cells

    -- The calendar needs a fixed size (wibox.widget.calendar docs): in a box
    -- sized to its content the columns do not line up. Tall enough for a
    -- six-week month.
    width = dpi(260),
    height = dpi(240),

    -- colours (catppuccin mocha)
    bg = "#1e1e2e", -- base
    fg = "#cdd6f4", -- text
    border_color = "#cba6f7", -- mauve
    border_width = dpi(2),
    header_fg = "#cba6f7", -- month / year title
    weekday_fg = "#a6adc8", -- Su Mo Tu ... (subtext0)
    today_bg = "#cba6f7", -- mauve
    today_fg = "#1e1e2e", -- base
    radius = dpi(8),

    close_on_leave = true, -- close once the pointer has left the calendar and the clock
    leave_delay = 0.4, -- seconds outside both before it closes
}

local function resolve(args)
    args = args or {}
    local opts = {}
    for k, v in pairs(defaults) do
        local value = args[k]
        if value == nil then
            value = beautiful["calendar_widget_" .. k]
        end
        if value == nil then
            value = v
        end
        opts[k] = value
    end
    opts.font = opts.font or beautiful.font
    return opts
end

local function rounded(radius)
    return function(cr, w, h)
        gears.shape.rounded_rect(cr, w, h, radius)
    end
end

--- Attach a month calendar popup to `widget`.
-- @return a handle: `toggle()` and `get_popup()` (nil until first opened)
local function attach(widget, args)
    local opts = resolve(args)

    -- Cells have no border of their own (calendar_popup otherwise gives every
    -- cell beautiful.border_width); only the popup gets one.
    local cell = { border_width = 0, bg_color = opts.bg, fg_color = opts.fg }

    -- The popup is built on the first click, not here: attach() runs while
    -- rc.lua loads, before somewm has finished setting up the screens, and a
    -- popup created then never gets laid out (it stays 1x1 and invisible).
    local cal

    local hc
    if opts.close_on_leave then
        hc = hover_close(function()
            if cal then
                cal.visible = false
            end
        end, opts.leave_delay)
        hc:watch(widget)
    end

    local function get_cal()
        if cal then
            return cal
        end

        cal = awful.widget.calendar_popup.month({
            start_sunday = opts.start_sunday,
            week_numbers = opts.week_numbers,
            long_weekdays = opts.long_weekdays,
            position = opts.position,
            margin = opts.margin,
            font = opts.font,
            spacing = opts.spacing,
            width = opts.width,
            style_month = {
                padding = dpi(8),
                bg_color = opts.bg,
                border_color = opts.border_color,
                border_width = opts.border_width,
                shape = rounded(opts.radius),
            },
            style_header = gears.table.crush(gears.table.clone(cell), {
                fg_color = opts.header_fg,
                markup = "<b>%s</b>",
            }),
            style_weekday = gears.table.crush(gears.table.clone(cell), {
                fg_color = opts.weekday_fg,
                markup = "<b>%s</b>",
            }),
            style_weeknumber = gears.table.crush(gears.table.clone(cell), { fg_color = opts.weekday_fg }),
            style_normal = gears.table.clone(cell),
            style_focus = gears.table.crush(gears.table.clone(cell), {
                bg_color = opts.today_bg,
                fg_color = opts.today_fg,
                shape = rounded(dpi(4)),
            }),
        })

        local grid = cal:get_widget()
        grid.forced_height = opts.height

        -- Centre every cell's text (day numbers are right-aligned by default,
        -- which puts today's number in the corner of its highlight and out of
        -- line with the centred weekday names).
        local style_cell = grid.fn_embed
        grid.fn_embed = function(cell_widget, flag, date)
            if cell_widget.set_halign then
                cell_widget:set_halign("center")
            end
            return style_cell(cell_widget, flag, date)
        end

        if hc then
            hc:watch(cal)
            -- Closed some other way (clicking it, the clock): nothing left to time.
            cal:connect_signal("property::visible", function()
                if not cal.visible then
                    hc:cancel()
                end
            end)
        end

        return cal
    end

    -- Our own buttons rather than calendar_popup:attach(): it opens on hover
    -- by default and keeps the first screen it was shown on, while the clock
    -- is one widget shared by every screen's bar. Open on the clicked screen.
    local function toggle()
        local c = get_cal()
        if c.visible then
            c.visible = false
        else
            c:call_calendar(0, opts.position, mouse.screen) -- back to this month
            c.visible = true
            if hc then
                hc:cancel()
            end
        end
    end

    local function scroll(offset)
        if cal and cal.visible then
            cal:call_calendar(offset)
        end
    end

    widget.buttons = {
        awful.button({}, 1, toggle),
        awful.button({}, 4, function()
            scroll(-1) -- scroll up: previous month
        end),
        awful.button({}, 5, function()
            scroll(1) -- scroll down: next month
        end),
    }
    -- The popup's own buttons (from calendar_popup) already match: left or
    -- right click closes it, scroll up / down shows the previous / next month.

    return {
        toggle = toggle,
        --- The calendar popup, or nil until it has been opened once.
        get_popup = function()
            return cal
        end,
    }
end

return { attach = attach, defaults = defaults }
