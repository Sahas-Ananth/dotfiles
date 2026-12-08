-- widgets/battery.lua - Battery indicator for the wibar.
--
-- Shows a Nerd Font battery glyph and the charge percentage, coloured by state:
--   charging or full on AC -> green (with a bolt), below `critical` -> red, below `low` -> yellow,
--   otherwise the normal foreground colour. Hover for status and time left.
--
-- Data comes from UPower (pushed instantly over D-Bus) and falls back to
-- polling /sys/class/power_supply when UPower is unavailable.
--
-- Usage:
--   local battery = require("widgets.battery")   -- after beautiful.init()
--   battery()                                    -- defaults
--   battery({ low = 40, critical = 15 })         -- override anything below
--
-- Every option can also be set from the theme as beautiful.battery_<option>,
-- e.g. theme.battery_color_charging = "#00ff00".

local awful = require("awful")
local beautiful = require("beautiful")
local gears = require("gears")
local wibox = require("wibox")
local dpi = beautiful.xresources.apply_dpi

local defaults = {
    backend = "auto", -- "auto" (UPower, else sysfs), "upower" or "sysfs"
    device = "BAT0", -- sysfs battery name (UPower uses its combined display device)
    timeout = 30, -- sysfs polling interval in seconds

    low = 50, -- below this percentage -> color_low
    critical = 20, -- below this percentage -> color_critical

    color_normal = nil, -- nil -> beautiful.fg_normal at creation time
    color_charging = "#a6e3a1", -- also used when full and plugged in
    color_low = "#f9e2af",
    color_critical = "#f38ba8",

    icon_font = "FiraCode Nerd Font Propo 11",
    -- Nerd Font (nf-fa) glyphs; thresholds are the minimum percentage for each.
    icons = {
        { min = 90, glyph = "\u{f240}" }, -- battery full
        { min = 65, glyph = "\u{f241}" }, -- three quarters
        { min = 40, glyph = "\u{f242}" }, -- half
        { min = 15, glyph = "\u{f243}" }, -- quarter
        { min = 0, glyph = "\u{f244}" }, -- empty
    },
    charging_icon = "\u{f0e7}", -- bolt, shown after the battery glyph

    format = "%d%%", -- percentage text (string.format)
    spacing = dpi(4), -- gap between icon and text
    margins = { left = dpi(6), right = dpi(6) },

    show_icon = true,
    show_text = true,
    show_tooltip = true,
}

---------------------------------------------------------------------------
-- Data sources
--
-- A source is shared by every widget instance (one per screen), so there is a
-- single D-Bus subscription / timer no matter how many wibars exist. It reports
--   { present, percent, state, time_to_empty, time_to_full }
-- with state one of "charging", "discharging", "full", "pending", "unknown"
-- and times in seconds (0 when unknown).
---------------------------------------------------------------------------

local sources = {}

local function new_source(start)
    local src = { subscribers = {}, data = nil }
    function src.publish(data)
        src.data = data
        for _, fn in ipairs(src.subscribers) do
            fn(data)
        end
    end
    function src.subscribe(fn)
        table.insert(src.subscribers, fn)
        if src.data then
            fn(src.data)
        end
    end
    src.refresh = start(src.publish)
    return src
end

-- org.freedesktop.UPower.Device "State" values.
local upower_states = {
    [1] = "charging",
    [2] = "discharging",
    [3] = "discharging", -- empty
    [4] = "full",
    [5] = "pending", -- pending charge
    [6] = "discharging", -- pending discharge
}

-- UPower.Device properties the widget uses.
local watched_props = { "IsPresent", "Type", "Percentage", "State", "TimeToEmpty", "TimeToFull" }

-- Talks to UPower over D-Bus directly (no UPowerGlib): one GetAll at start,
-- then PropertiesChanged signals keep a property cache up to date.
-- Returns a refresh function, or errors if UPower is unreachable.
local function start_upower(publish)
    local lgi = require("lgi")
    local Gio, GLib = lgi.Gio, lgi.GLib

    local service = "org.freedesktop.UPower"
    local path = "/org/freedesktop/UPower/devices/DisplayDevice"
    local iface = "org.freedesktop.UPower.Device"

    local bus = assert(Gio.bus_get_sync(Gio.BusType.SYSTEM), "no system bus")

    local props = {}
    local function fetch()
        local reply = bus:call_sync(
            service,
            path,
            "org.freedesktop.DBus.Properties",
            "GetAll",
            GLib.Variant("(s)", { iface }),
            nil,
            Gio.DBusCallFlags.NONE,
            2000
        )
        local all = assert(reply, "UPower GetAll failed")[1]
        props = {}
        for _, key in ipairs(watched_props) do
            props[key] = all[key]
        end
    end

    local function emit()
        publish({
            present = props.IsPresent ~= false and props.Type ~= 0,
            percent = math.floor((props.Percentage or 0) + 0.5),
            state = upower_states[props.State] or "unknown",
            time_to_empty = props.TimeToEmpty or 0,
            time_to_full = props.TimeToFull or 0,
        })
    end

    fetch()

    -- Several properties change together; coalesce them into one render.
    local pending = false
    local sub = bus:signal_subscribe(
        service,
        "org.freedesktop.DBus.Properties",
        "PropertiesChanged",
        path,
        nil,
        Gio.DBusSignalFlags.NONE,
        function(_, _, _, _, _, params)
            -- lgi unpacks the a{sv} into a table that only answers lookups
            -- (pairs() sees nothing under LuaJIT), so copy known keys by name.
            local changed = params[2]
            if changed then
                for _, key in ipairs(watched_props) do
                    local v = changed[key]
                    if v ~= nil then
                        props[key] = v
                    end
                end
            end
            if not pending then
                pending = true
                gears.timer.delayed_call(function()
                    pending = false
                    emit()
                end)
            end
        end
    )

    -- somewm hot-reloads in-process: release the subscription so the old Lua
    -- state's callback is never left registered with GLib.
    awesome.connect_signal("exit", function()
        pcall(function()
            bus:signal_unsubscribe(sub)
        end)
    end)

    emit()
    return function()
        pcall(fetch)
        emit()
    end
end

local function read_file(path)
    local f = io.open(path, "r")
    if not f then
        return nil
    end
    local value = f:read("*l")
    f:close()
    return value
end

local sysfs_states = {
    Charging = "charging",
    Discharging = "discharging",
    Full = "full",
    ["Not charging"] = "pending",
}

local function start_sysfs(publish, device, timeout)
    local base = "/sys/class/power_supply/" .. device .. "/"

    local function read()
        local capacity = tonumber(read_file(base .. "capacity"))
        if not capacity then
            publish({ present = false })
            return
        end
        local state = sysfs_states[read_file(base .. "status")] or "unknown"

        -- Time estimates from energy (µWh) / power (µW); charge/current on
        -- batteries that report those instead.
        local now = tonumber(read_file(base .. "energy_now") or read_file(base .. "charge_now"))
        local full = tonumber(read_file(base .. "energy_full") or read_file(base .. "charge_full"))
        local rate = tonumber(read_file(base .. "power_now") or read_file(base .. "current_now"))
        local tte, ttf = 0, 0
        if now and full and rate and rate > 0 then
            if state == "discharging" then
                tte = math.floor(now / rate * 3600)
            elseif state == "charging" then
                ttf = math.floor((full - now) / rate * 3600)
            end
        end

        publish({
            present = true,
            percent = capacity,
            state = state,
            time_to_empty = tte,
            time_to_full = ttf,
        })
    end

    gears.timer({ timeout = timeout, autostart = true, call_now = true, callback = read })
    return read
end

local function get_source(opts)
    local key = opts.backend == "sysfs" and ("sysfs:" .. opts.device) or "upower"
    if sources[key] then
        return sources[key]
    end

    local src
    if opts.backend ~= "sysfs" then
        local ok, result = pcall(new_source, start_upower)
        if ok then
            src = result
        elseif opts.backend == "upower" then
            error("widgets.battery: UPower unavailable: " .. tostring(result))
        else
            key = "sysfs:" .. opts.device
            if sources[key] then
                return sources[key]
            end
        end
    end
    src = src
        or new_source(function(publish)
            return start_sysfs(publish, opts.device, opts.timeout)
        end)

    sources[key] = src
    return src
end

---------------------------------------------------------------------------
-- Widget
---------------------------------------------------------------------------

local function format_duration(seconds)
    local h = math.floor(seconds / 3600)
    local m = math.floor(seconds % 3600 / 60)
    if h > 0 then
        return string.format("%dh %dm", h, m)
    end
    return string.format("%dm", m)
end

local function tooltip_text(data)
    if data.state == "charging" then
        if data.time_to_full > 0 then
            return string.format("Charging, %s until full (%d%%)", format_duration(data.time_to_full), data.percent)
        end
        return string.format("Charging (%d%%)", data.percent)
    elseif data.state == "discharging" then
        if data.time_to_empty > 0 then
            return string.format("Discharging, %s remaining (%d%%)", format_duration(data.time_to_empty), data.percent)
        end
        return string.format("Discharging (%d%%)", data.percent)
    elseif data.state == "full" then
        return "Fully charged"
    elseif data.state == "pending" then
        return string.format("Plugged in, not charging (%d%%)", data.percent)
    end
    return string.format("Battery %d%%", data.percent)
end

local function new(args)
    args = args or {}
    local opts = {}
    for k, v in pairs(defaults) do
        local value = args[k]
        if value == nil then
            value = beautiful["battery_" .. k]
        end
        if value == nil then
            value = v
        end
        opts[k] = value
    end
    opts.color_normal = opts.color_normal or beautiful.fg_normal

    local icon = wibox.widget.textbox()
    local text = wibox.widget.textbox()
    icon.visible = opts.show_icon
    text.visible = opts.show_text

    local widget = wibox.widget({
        {
            icon,
            text,
            spacing = opts.spacing,
            layout = wibox.layout.fixed.horizontal,
        },
        left = opts.margins.left,
        right = opts.margins.right,
        top = opts.margins.top,
        bottom = opts.margins.bottom,
        widget = wibox.container.margin,
    })

    local tooltip = opts.show_tooltip and awful.tooltip({ objects = { widget } }) or nil

    -- Charging, or plugged in and full: both count as "on power".
    local function on_power(data)
        return data.state == "charging" or data.state == "full"
    end

    local function pick_color(data)
        if on_power(data) then
            return opts.color_charging
        elseif data.percent < opts.critical then
            return opts.color_critical
        elseif data.percent < opts.low then
            return opts.color_low
        end
        return opts.color_normal
    end

    local function pick_glyph(percent)
        for _, entry in ipairs(opts.icons) do
            if percent >= entry.min then
                return entry.glyph
            end
        end
        return opts.icons[#opts.icons].glyph
    end

    local function render(data)
        widget.visible = data.present ~= false
        if not widget.visible then
            return
        end

        local color = pick_color(data)
        local glyphs = pick_glyph(data.percent)
        if on_power(data) then
            glyphs = glyphs .. " " .. opts.charging_icon
        end

        icon.markup = string.format(
            '<span font="%s" foreground="%s">%s</span>',
            gears.string.xml_escape(opts.icon_font),
            color,
            glyphs
        )
        text.markup = string.format(
            '<span foreground="%s">%s</span>',
            color,
            gears.string.xml_escape(string.format(opts.format, data.percent))
        )
        if tooltip then
            tooltip.text = tooltip_text(data)
        end
    end

    local src = get_source(opts)
    src.subscribe(render)

    --- Re-read the battery now (e.g. from a keybinding).
    function widget:update()
        src.refresh()
    end

    return widget
end

return setmetatable({ defaults = defaults }, {
    __call = function(_, ...)
        return new(...)
    end,
})
