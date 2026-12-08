-- widgets/bt_battery.lua - Battery of a connected Bluetooth audio device.
--
-- Shows a Bluetooth glyph, a Bluetooth battery glyph and the percentage,
-- coloured like the laptop battery widget: below `critical` -> red, below
-- `low` -> yellow, otherwise the normal foreground colour. Hidden when no
-- matching device is connected or it does not report a battery level.
--
-- Data comes from BlueZ over D-Bus (org.bluez.Battery1), pushed on change:
-- one GetManagedObjects at start, then InterfacesAdded / InterfacesRemoved /
-- PropertiesChanged signals keep the device cache current. No polling.
--
-- Usage:
--   local bt_battery = require("widgets.bt_battery")   -- after beautiful.init()
--   bt_battery()                                       -- defaults
--   bt_battery({ match_name = "WH%-1000XM4" })         -- one specific device
--
-- Every option can also be set from the theme as beautiful.bt_battery_<option>.

local awful = require("awful")
local beautiful = require("beautiful")
local gears = require("gears")
local wibox = require("wibox")
local dpi = beautiful.xresources.apply_dpi

local defaults = {
    -- Which devices count: BlueZ "Icon" values, and/or a Lua pattern matched
    -- against the device name (nil = any name). Both must match when set.
    match_icons = { "audio-headset", "audio-headphones", "audio-card" },
    match_name = nil,

    low = 50, -- below this percentage -> color_low
    critical = 20, -- below this percentage -> color_critical

    color_normal = nil, -- nil -> beautiful.fg_normal at creation time
    color_low = "#f9e2af",
    color_critical = "#f38ba8",
    color_bluetooth = "#89b4fa", -- the Bluetooth glyph (nil -> battery colour)

    icon_font = "FiraCode Nerd Font Propo 11",
    bluetooth_icon = "\u{f00af}", -- nf-md-bluetooth
    -- nf-md battery_*_bluetooth glyphs (battery with the Bluetooth mark built
    -- in); thresholds are the minimum percentage for each.
    icons = {
        { min = 95, glyph = "\u{f0948}" }, -- battery_bluetooth (full)
        { min = 85, glyph = "\u{f0946}" }, -- battery_90_bluetooth
        { min = 75, glyph = "\u{f0945}" }, -- battery_80_bluetooth
        { min = 65, glyph = "\u{f0944}" }, -- battery_70_bluetooth
        { min = 55, glyph = "\u{f0943}" }, -- battery_60_bluetooth
        { min = 45, glyph = "\u{f0942}" }, -- battery_50_bluetooth
        { min = 35, glyph = "\u{f0941}" }, -- battery_40_bluetooth
        { min = 25, glyph = "\u{f0940}" }, -- battery_30_bluetooth
        { min = 15, glyph = "\u{f093f}" }, -- battery_20_bluetooth
        { min = 5, glyph = "\u{f093e}" }, -- battery_10_bluetooth
        { min = 0, glyph = "\u{f0947}" }, -- battery_alert_bluetooth (empty)
    },

    format = "%d%%",
    spacing = dpi(4),
    margins = { left = dpi(6), right = dpi(6) },

    show_bluetooth_icon = true, -- separate Bluetooth glyph before the battery
    show_icon = true,
    show_text = true,
    show_tooltip = true,
}

---------------------------------------------------------------------------
-- BlueZ source (shared by every widget instance)
--
-- devices[path] = { name, icon, connected, percent }. Subscribers get the
-- whole table and pick the device they want.
---------------------------------------------------------------------------

local source = { subscribers = {}, devices = {}, started = false }

local DEVICE = "org.bluez.Device1"
local BATTERY = "org.bluez.Battery1"

local function publish()
    for _, fn in ipairs(source.subscribers) do
        fn(source.devices)
    end
end

-- Coalesce bursts of signals (connect sends several) into one render.
local pending = false
local function schedule_publish()
    if pending then
        return
    end
    pending = true
    gears.timer.delayed_call(function()
        pending = false
        publish()
    end)
end

-- lgi's unpacked dictionaries cannot be iterated with pairs() under LuaJIT,
-- so walk the raw GVariants instead. Calls fn(key, value_variant) for each
-- entry of a dictionary variant.
local function each_entry(dict, fn)
    for i = 0, dict:n_children() - 1 do
        local entry = dict:get_child_value(i)
        fn(entry:get_child_value(0).value, entry:get_child_value(1))
    end
end

-- Apply an a{sv} of properties of `iface` to the device at `path`.
local function apply_props(path, iface, props)
    if iface ~= DEVICE and iface ~= BATTERY then
        return false
    end
    local dev = source.devices[path] or {}
    source.devices[path] = dev
    each_entry(props, function(key, v)
        local value = v:get_variant().value
        if iface == DEVICE then
            if key == "Alias" then
                dev.name = value
            elseif key == "Name" and not dev.name then
                dev.name = value
            elseif key == "Icon" then
                dev.icon = value
            elseif key == "Connected" then
                dev.connected = value
            end
        elseif key == "Percentage" then
            dev.percent = value
        end
    end)
    return true
end

local function start_source()
    if source.started then
        return
    end
    source.started = true

    local ok, err = pcall(function()
        local lgi = require("lgi")
        local Gio, GLib = lgi.Gio, lgi.GLib
        local bus = assert(Gio.bus_get_sync(Gio.BusType.SYSTEM), "no system bus")
        local service = "org.bluez"

        local subs = {}
        local function subscribe(iface, member, handler)
            subs[#subs + 1] = bus:signal_subscribe(
                service,
                iface,
                member,
                nil,
                nil,
                Gio.DBusSignalFlags.NONE,
                function(_, _, path, _, _, params)
                    handler(path, params)
                end
            )
        end

        subscribe("org.freedesktop.DBus.ObjectManager", "InterfacesAdded", function(_, params)
            local path = params:get_child_value(0).value
            local changed = false
            each_entry(params:get_child_value(1), function(iface, props)
                changed = apply_props(path, iface, props) or changed
            end)
            if changed then
                schedule_publish()
            end
        end)

        subscribe("org.freedesktop.DBus.ObjectManager", "InterfacesRemoved", function(_, params)
            local path = params:get_child_value(0).value
            local dev = source.devices[path]
            if not dev then
                return
            end
            local ifaces = params:get_child_value(1)
            for i = 0, ifaces:n_children() - 1 do
                local iface = ifaces:get_child_value(i).value
                if iface == DEVICE then
                    source.devices[path] = nil
                elseif iface == BATTERY then
                    dev.percent = nil
                end
            end
            schedule_publish()
        end)

        subscribe("org.freedesktop.DBus.Properties", "PropertiesChanged", function(path, params)
            if apply_props(path, params:get_child_value(0).value, params:get_child_value(1)) then
                schedule_publish()
            end
        end)

        local function load_all()
            source.devices = {}
            local reply = bus:call_sync(
                service,
                "/",
                "org.freedesktop.DBus.ObjectManager",
                "GetManagedObjects",
                nil,
                GLib.VariantType("(a{oa{sa{sv}}})"),
                Gio.DBusCallFlags.NONE,
                2000
            )
            if reply then
                each_entry(reply:get_child_value(0), function(path, ifaces)
                    each_entry(ifaces, function(iface, props)
                        apply_props(path, iface, props)
                    end)
                end)
            end
            schedule_publish()
        end

        pcall(load_all)

        -- bluetoothd restarted or stopped: drop its objects, reload when back.
        subs[#subs + 1] = bus:signal_subscribe(
            "org.freedesktop.DBus",
            "org.freedesktop.DBus",
            "NameOwnerChanged",
            "/org/freedesktop/DBus",
            service,
            Gio.DBusSignalFlags.NONE,
            function(_, _, _, _, _, params)
                if params:get_child_value(2).value ~= "" then
                    pcall(load_all)
                else
                    source.devices = {}
                    schedule_publish()
                end
            end
        )

        -- somewm hot-reloads in-process: drop every GLib callback of this state.
        awesome.connect_signal("exit", function()
            pcall(function()
                for _, id in ipairs(subs) do
                    bus:signal_unsubscribe(id)
                end
            end)
        end)
    end)
    if not ok then
        gears.debug.print_warning("bt_battery: BlueZ unavailable: " .. tostring(err))
    end
end

---------------------------------------------------------------------------
-- Widget
---------------------------------------------------------------------------

local function new(args)
    args = args or {}
    local opts = {}
    for k, v in pairs(defaults) do
        local value = args[k]
        if value == nil then
            value = beautiful["bt_battery_" .. k]
        end
        if value == nil then
            value = v
        end
        opts[k] = value
    end
    opts.color_normal = opts.color_normal or beautiful.fg_normal

    local icon_set = {}
    for _, name in ipairs(opts.match_icons or {}) do
        icon_set[name] = true
    end

    local function matches(dev)
        if not dev.connected or dev.percent == nil then
            return false
        end
        if next(icon_set) and not icon_set[dev.icon or ""] then
            return false
        end
        if opts.match_name and not (dev.name or ""):find(opts.match_name) then
            return false
        end
        return true
    end

    local bt_icon = wibox.widget.textbox()
    local icon = wibox.widget.textbox()
    local text = wibox.widget.textbox()
    bt_icon.visible = opts.show_bluetooth_icon
    icon.visible = opts.show_icon
    text.visible = opts.show_text

    local widget = wibox.widget({
        {
            bt_icon,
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
    widget.visible = false

    local tooltip = opts.show_tooltip and awful.tooltip({ objects = { widget } }) or nil

    local function pick_color(percent)
        if percent < opts.critical then
            return opts.color_critical
        elseif percent < opts.low then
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

    local function glyph_markup(glyph, color)
        return string.format(
            '<span font="%s" foreground="%s">%s</span>',
            gears.string.xml_escape(opts.icon_font),
            color,
            glyph
        )
    end

    local function render(devices)
        -- Every matching device, in a stable order; the first one is shown.
        local found = {}
        for path, dev in pairs(devices) do
            if matches(dev) then
                found[#found + 1] = { path = path, dev = dev }
            end
        end
        table.sort(found, function(a, b)
            return a.path < b.path
        end)

        local shown = found[1] and found[1].dev
        widget.visible = shown ~= nil
        if not shown then
            return
        end

        local color = pick_color(shown.percent)
        bt_icon.markup = glyph_markup(opts.bluetooth_icon, opts.color_bluetooth or color)
        icon.markup = glyph_markup(pick_glyph(shown.percent), color)
        text.markup = string.format(
            '<span foreground="%s">%s</span>',
            color,
            gears.string.xml_escape(string.format(opts.format, shown.percent))
        )
        if tooltip then
            local lines = {}
            for _, item in ipairs(found) do
                lines[#lines + 1] = string.format("%s: %d%%", item.dev.name or "Bluetooth device", item.dev.percent)
            end
            tooltip.text = table.concat(lines, "\n")
        end
    end

    table.insert(source.subscribers, render)
    start_source()
    render(source.devices)

    return widget
end

return setmetatable({ defaults = defaults, source = source }, {
    __call = function(_, ...)
        return new(...)
    end,
})
