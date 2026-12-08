-- widgets/vpn.lua - GlobalProtect VPN status and toggle.
--
-- Shows a shield and "VPN", coloured by the connection state:
--   connected -> green, disconnected -> red, OnDemand mode -> amber,
--   connecting / disconnecting -> blue, unknown -> grey.
-- Left click toggles: connected -> disconnect; disconnected or OnDemand ->
-- connect. Hover for the full status line.
--
-- The state comes from `globalprotect show --status`. It is re-read when the
-- tunnel interface (gpd0) changes, reported by `ip monitor link`, after
-- every connect / disconnect, and on a slow fallback poll (OnDemand and
-- Disconnected can switch without touching the interface).
--
-- Usage:
--   local vpn = require("widgets.vpn")   -- after beautiful.init()
--   vpn()                                -- defaults
--   vpn({ portal = "vpn.example.com" })  -- override anything below
--
-- Every option can also be set from the theme as beautiful.vpn_<option>.

local awful = require("awful")
local beautiful = require("beautiful")
local gears = require("gears")
local wibox = require("wibox")
local dpi = beautiful.xresources.apply_dpi

local defaults = {
    portal = "vpn.torc.tech",
    cli = "globalprotect",
    interface = "gpd0", -- tunnel interface watched with `ip monitor link`
    timeout = 30, -- fallback poll interval in seconds
    command_timeout = 120, -- give up waiting for connect / disconnect after this

    color_connected = "#a6e3a1",
    color_disconnected = "#f38ba8",
    color_ondemand = "#fab387",
    color_busy = "#89b4fa", -- connecting / disconnecting
    color_unknown = "#6c7086",

    icon_font = "FiraCode Nerd Font Propo 11",
    icon = "\u{f132}", -- nf-fa-shield
    label = "VPN",
    spacing = dpi(4),
    margins = { left = dpi(6), right = dpi(6) },

    show_icon = true,
    show_text = true,
    show_tooltip = true,
}

local tooltips = {
    connected = "GlobalProtect: connected",
    disconnected = "GlobalProtect: disconnected (click to connect)",
    ondemand = "GlobalProtect: OnDemand mode (click to connect)",
    connecting = "GlobalProtect: connecting...",
    disconnecting = "GlobalProtect: disconnecting...",
    unknown = "GlobalProtect: status unknown",
}

-- "GlobalProtect status: OnDemand mode." etc. Order matters: "disconnected"
-- contains "connected".
local function parse_status(stdout)
    local s = stdout:lower():gsub("\27%[[%d;]*m", "")
    if s:find("on%s*%-?%s*demand") then
        return "ondemand"
    elseif s:find("disconnecting") then
        return "disconnecting"
    elseif s:find("disconnected") then
        return "disconnected"
    elseif s:find("connecting") then
        return "connecting"
    elseif s:find("connected") then
        return "connected"
    end
    return "unknown"
end

---------------------------------------------------------------------------
-- Shared state (one CLI poller no matter how many widgets)
---------------------------------------------------------------------------

local state = {
    started = false,
    status = nil, -- last parsed status
    detail = nil, -- last raw status line
    busy = nil, -- "connecting" / "disconnecting" while a command runs
    reading = false,
    dirty = false,
    subscribers = {},
    stopping = false,
}

local function publish()
    local shown = state.busy or state.status or "unknown"
    for _, fn in ipairs(state.subscribers) do
        fn(shown, state.detail)
    end
end

local function read_status()
    if state.reading then
        state.dirty = true
        return
    end
    state.reading = true
    awful.spawn.easy_async({ state.opts.cli, "show", "--status" }, function(stdout, _, _, code)
        state.reading = false
        local status = code == 0 and parse_status(stdout) or "unknown"
        local detail = stdout:gsub("^%s+", ""):gsub("%s+$", "")
        if status ~= state.status or detail ~= state.detail then
            state.status, state.detail = status, detail
            publish()
        end
        if state.dirty then
            state.dirty = false
            read_status()
        end
    end)
end

local debounce
local function request_update()
    debounce:again()
end

local function watch_interface()
    state.pid = awful.spawn.with_line_callback({ "ip", "monitor", "link" }, {
        stdout = function(line)
            if line:find(state.opts.interface, 1, true) then
                request_update()
            end
        end,
        exit = function()
            state.pid = nil
            if not state.stopping then
                gears.timer.start_new(10, function()
                    if not state.stopping and not state.pid then
                        watch_interface()
                    end
                    return false
                end)
            end
        end,
    })
    if type(state.pid) ~= "number" then
        state.pid = nil
    end
end

local function start(opts)
    if state.started then
        return
    end
    state.started = true
    state.opts = opts

    debounce = gears.timer({ timeout = 0.5, single_shot = true, callback = read_status })
    state.poll = gears.timer({ timeout = opts.timeout, autostart = true, callback = read_status })
    watch_interface()

    -- somewm hot-reloads in-process: stop the monitor so reloads don't pile
    -- up `ip monitor` processes.
    awesome.connect_signal("exit", function()
        state.stopping = true
        state.poll:stop()
        if state.pid then
            awesome.kill(state.pid, 15)
            state.pid = nil
        end
    end)

    read_status()
end

-- Run connect / disconnect; show `busy` until it finishes (or times out),
-- then re-read the real status.
local function run(busy, argv)
    if state.busy then
        return
    end
    state.busy = busy
    publish()
    local done = false
    local function finish()
        if done then
            return
        end
        done = true
        state.busy = nil
        state.status = nil -- force a publish of whatever the CLI says now
        read_status()
    end
    local guard = gears.timer.start_new(state.opts.command_timeout, function()
        finish()
        return false
    end)
    awful.spawn.easy_async(argv, function()
        guard:stop()
        finish()
    end)
end

local function connect()
    run("connecting", { state.opts.cli, "connect", "-p", state.opts.portal })
end

local function disconnect()
    run("disconnecting", { state.opts.cli, "disconnect" })
end

-- Connected -> disconnect; disconnected / OnDemand -> connect. Ignored while
-- a command is already running.
local function toggle()
    if state.busy then
        return
    end
    if state.status == "connected" then
        disconnect()
    else
        connect()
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
            value = beautiful["vpn_" .. k]
        end
        if value == nil then
            value = v
        end
        opts[k] = value
    end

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

    local function render(status, detail)
        local color = opts["color_" .. status]
            or (status == "connecting" or status == "disconnecting") and opts.color_busy
            or opts.color_unknown
        icon.markup = string.format(
            '<span font="%s" foreground="%s">%s</span>',
            gears.string.xml_escape(opts.icon_font),
            color,
            opts.icon
        )
        text.markup = string.format('<span foreground="%s">%s</span>', color, gears.string.xml_escape(opts.label))
        if tooltip then
            local t = tooltips[status] or tooltips.unknown
            if status == "unknown" and detail and detail ~= "" then
                t = t .. "\n" .. detail
            end
            tooltip.text = t
        end
    end

    widget.buttons = { awful.button({}, 1, toggle) }

    table.insert(state.subscribers, render)
    start(opts)
    render(state.busy or state.status or "unknown", state.detail)

    return widget
end

return setmetatable({
    defaults = defaults,
    toggle = toggle,
    connect = connect,
    disconnect = disconnect,
    refresh = read_status,
    parse_status = parse_status,
}, {
    __call = function(_, ...)
        return new(...)
    end,
})
