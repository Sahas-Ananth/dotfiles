-- widgets/volume.lua - Volume indicator for the wibar.
--
-- Signal-based: nothing polls. A single shared producer reads the volume with
-- `wpctl get-volume` and emits
--     awesome.emit_signal("volume::changed", percent, muted)
-- only when the value actually changed (cached). Every widget instance just
-- listens for that signal.
--
-- The producer re-reads when asked to (volume keys, scrolling/clicking the
-- widget) and when PipeWire reports a change through `pactl subscribe` (other
-- apps, pavucontrol, headphones, Bluetooth). Bursts of requests are debounced
-- into one read, and a read never overlaps another.
--
-- Usage:
--   local volume = require("widgets.volume")   -- after beautiful.init()
--   volume()                                   -- the widget, with defaults
--   volume({ step = 2, max_volume = 150 })     -- override anything below
--   volume.raise() / volume.lower() / volume.toggle_mute()   -- for keybindings
--
-- Every option can also be set from the theme as beautiful.volume_<option>.
-- Options that control the shared producer (sink, step, max_volume, debounce)
-- are taken from the first widget created, or from volume.setup({...}).

local awful = require("awful")
local beautiful = require("beautiful")
local gears = require("gears")
local wibox = require("wibox")
local dpi = beautiful.xresources.apply_dpi

local SIGNAL = "volume::changed"

local defaults = {
    -- producer
    sink = "@DEFAULT_AUDIO_SINK@", -- wpctl target
    step = 5, -- percent per raise/lower/scroll
    max_volume = 100, -- raise() never goes above this percentage
    debounce = 0.05, -- seconds to wait for a burst of events to settle
    subscribe = true, -- follow external changes via `pactl subscribe`

    -- appearance
    style = "ring", -- "ring": a ring filled to the volume (see ring_content)
    --                 "text": icon followed by the percentage
    color_normal = nil, -- nil -> beautiful.fg_normal at creation time
    color_muted = "#f38ba8", -- catppuccin red
    icon_font = "FiraCode Nerd Font Propo 11",
    -- Nerd Font (nf-fa) glyphs; `min` is the minimum percentage for each.
    icons = {
        { min = 50, glyph = "\u{f028}" }, -- volume high
        { min = 1, glyph = "\u{f027}" }, -- volume low
        { min = 0, glyph = "\u{f026}" }, -- volume off (0%)
    },
    muted_icon = "\u{eee8}", -- volume xmark
    format = "%d%%",
    muted_format = "Mute", -- text shown while muted (false -> use `format`)
    spacing = dpi(4),
    margins = { left = dpi(6), right = dpi(6) },
    show_icon = true,
    show_text = true, -- percentage next to the icon / ring (ignored for ring_content = "text")
    show_tooltip = true,

    -- ring style (wibox.container.arcchart)
    ring_content = "icon", -- "icon": speaker glyph inside, percentage beside it
    --                        "text": percentage (or muted_format) inside the
    --                        ring; small, use ring_size = dpi(28) or more
    ring_size = dpi(22), -- diameter; the wibar is dpi(32) tall
    ring_thickness = dpi(2),
    ring_track_color = "#45475a", -- unfilled part (catppuccin surface1)
    ring_start_angle = 3 * math.pi / 2, -- radians; 12 o'clock
    ring_rounded_edge = false,
    ring_icon_font = "FiraCode Nerd Font Propo 8", -- smaller glyph to fit inside
    ring_text_font = "sans bold", -- family/weight for text inside the ring
    -- ring_content = "text": point size by label length, so "65%" stays as
    -- large as possible while "100%" / "Mute" still fit inside a dpi(28)
    -- ring; the last entry is used for anything longer
    ring_text_sizes = { 7, 7, 7, 5.5 },

    -- mouse: set any to false to disable
    mixer = "pavucontrol", -- right click
    scroll = true, -- scroll up/down -> raise/lower
    click_mute = true, -- left click -> toggle mute
}

local function resolve(args, prefix)
    args = args or {}
    local opts = {}
    for k, v in pairs(defaults) do
        local value = args[k]
        if value == nil then
            value = beautiful[prefix .. k]
        end
        if value == nil then
            value = v
        end
        opts[k] = value
    end
    return opts
end

---------------------------------------------------------------------------
-- Producer (shared by all widget instances)
---------------------------------------------------------------------------

local producer = {
    started = false,
    cache = nil, -- { percent = n, muted = bool } from the last successful read
    busy = false, -- a `wpctl get-volume` is running
    dirty = false, -- a request arrived while busy; read again when it finishes
    pid = nil, -- `pactl subscribe` process
    retry = 2, -- seconds before resubscribing after pactl exits
    stopping = false,
}

local function read_volume()
    if producer.busy then
        producer.dirty = true
        return
    end
    producer.busy = true
    awful.spawn.easy_async({ "wpctl", "get-volume", producer.opts.sink }, function(stdout, _, _, code)
        producer.busy = false
        local value = code == 0 and tonumber(stdout:match("Volume:%s*([%d%.]+)"))
        if value then
            local state = {
                percent = math.floor(value * 100 + 0.5),
                muted = stdout:find("%[MUTED%]") ~= nil,
            }
            if not producer.dirty then
                producer.target = nil -- reality caught up with the last step
            end
            local old = producer.cache
            if not old or old.percent ~= state.percent or old.muted ~= state.muted then
                producer.cache = state
                awesome.emit_signal(SIGNAL, state.percent, state.muted)
            end
        end
        if producer.dirty then
            producer.dirty = false
            read_volume()
        end
    end)
end

-- Debounce: every request restarts the same single-shot timer.
local debounce_timer

local function request_update()
    if debounce_timer then
        debounce_timer:again()
    end
end

-- `pactl subscribe` prints e.g. "Event 'change' on sink #57". Only sink and
-- server (default-sink switch) events matter; pactl's own client connect /
-- disconnect events, and every other stream, are ignored.
local function start_subscription()
    producer.pid = awful.spawn.with_line_callback({ "pactl", "subscribe" }, {
        stdout = function(line)
            producer.retry = 2 -- connected and receiving events: reset backoff
            if line:find(" on sink #", 1, true) or line:find(" on server", 1, true) then
                request_update()
            end
        end,
        exit = function()
            producer.pid = nil
            if not producer.stopping then
                -- PipeWire restarted or pactl died: resubscribe after a delay
                -- that doubles on each failure (2s .. 60s), then re-read in
                -- case something changed meanwhile.
                local delay = producer.retry
                producer.retry = math.min(delay * 2, 60)
                gears.timer.start_new(delay, function()
                    if not producer.stopping and not producer.pid then
                        start_subscription()
                        request_update()
                    end
                    return false
                end)
            end
        end,
    })
    if type(producer.pid) ~= "number" then
        producer.pid = nil -- spawn failed (pactl missing); keybindings still work
    end
end

local function start(args)
    if producer.started then
        return
    end
    producer.started = true
    producer.opts = resolve(args, "volume_")

    debounce_timer = gears.timer({
        timeout = producer.opts.debounce,
        single_shot = true,
        callback = read_volume,
    })

    if producer.opts.subscribe then
        start_subscription()
    end

    -- somewm hot-reloads in-process: stop the subscriber so each reload does
    -- not leave another `pactl subscribe` running.
    awesome.connect_signal("exit", function()
        producer.stopping = true
        if producer.pid then
            awesome.kill(producer.pid, 15)
            producer.pid = nil
        end
    end)

    read_volume()
end

---------------------------------------------------------------------------
-- Controls
---------------------------------------------------------------------------

local function set_volume(arg)
    start()
    awful.spawn.easy_async({ "wpctl", "set-volume", producer.opts.sink, arg }, request_update)
end

-- Steps set an absolute, clamped volume rather than "N%+": a burst of scrolls
-- or key repeats arrives before the next read, and relative steps from a stale
-- value could overshoot max_volume. `producer.target` tracks the volume the
-- last step asked for, so consecutive steps build on each other.
local function step_volume(delta)
    start()
    local current = producer.target or (producer.cache and producer.cache.percent)
    if not current then
        request_update() -- volume not known yet; ignore this step
        return
    end
    local max = producer.opts.max_volume
    if delta > 0 and current >= max then
        return -- at or above the cap (e.g. set higher from the CLI): never raise
    end
    -- Clamp only when raising: lowering from a CLI-set 120% gives 118%.
    local new = delta > 0 and math.min(current + delta, max) or math.max(0, current + delta)
    if new ~= current then
        producer.target = new
        set_volume(string.format("%.2f", new / 100))
    end
end

local function raise(step)
    step_volume(step or producer.opts.step)
end

local function lower(step)
    step_volume(-(step or producer.opts.step))
end

local function toggle_mute()
    start()
    awful.spawn.easy_async({ "wpctl", "set-mute", producer.opts.sink, "toggle" }, request_update)
end

---------------------------------------------------------------------------
-- Widget
---------------------------------------------------------------------------

local function new(args)
    start(args)
    local opts = resolve(args, "volume_")
    opts.color_normal = opts.color_normal or beautiful.fg_normal

    local ring_style = opts.style == "ring"
    local text_in_ring = ring_style and opts.ring_content == "text"
    if text_in_ring then
        opts.show_text = false -- the label is drawn inside the ring instead
    end
    local icon_font = ring_style and opts.ring_icon_font or opts.icon_font

    local icon = wibox.widget.textbox()
    local text = wibox.widget.textbox()
    icon.visible = opts.show_icon
    text.visible = opts.show_text

    local ring
    local indicator = icon
    if ring_style then
        icon.halign = "center"
        icon.valign = "center"
        ring = wibox.widget({
            icon,
            min_value = 0,
            max_value = 100,
            values = { 100, 0 },
            colors = { opts.ring_track_color, opts.color_normal },
            bg = opts.ring_track_color,
            thickness = opts.ring_thickness,
            border_width = 0,
            start_angle = opts.ring_start_angle,
            rounded_edge = opts.ring_rounded_edge,
            forced_width = opts.ring_size,
            forced_height = opts.ring_size,
            widget = wibox.container.arcchart,
        })
        indicator = {
            ring,
            valign = "center",
            widget = wibox.container.place,
        }
    end

    local widget = wibox.widget({
        {
            indicator,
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

    local function pick_glyph(percent, muted)
        if muted then
            return opts.muted_icon
        end
        for _, entry in ipairs(opts.icons) do
            if percent >= entry.min then
                return entry.glyph
            end
        end
        return opts.icons[#opts.icons].glyph
    end

    local function render(percent, muted)
        local color = muted and opts.color_muted or opts.color_normal
        local label = (muted and opts.muted_format) or string.format(opts.format, percent)
        if text_in_ring then
            local sizes = opts.ring_text_sizes
            local size = sizes[math.min(#label, #sizes)]
            icon.markup = string.format(
                '<span font="%s %s" foreground="%s">%s</span>',
                gears.string.xml_escape(opts.ring_text_font),
                size,
                color,
                gears.string.xml_escape(label)
            )
        else
            icon.markup = string.format(
                '<span font="%s" foreground="%s">%s</span>',
                gears.string.xml_escape(icon_font),
                color,
                pick_glyph(percent, muted)
            )
        end
        text.markup = string.format('<span foreground="%s">%s</span>', color, gears.string.xml_escape(label))
        if ring then
            -- arcchart draws counter-clockwise from start_angle. To fill
            -- clockwise from 12 o'clock, draw the empty part first (in the
            -- track colour), then the filled part, which ends back at 12.
            -- Clamp so volume set above 100% from the CLI shows a full ring.
            local filled = math.max(0, math.min(percent, 100))
            ring.values = { 100 - filled, filled }
            ring.colors = { opts.ring_track_color, color }
        end
        if tooltip then
            tooltip.text = muted and string.format("Volume %d%% (muted)", percent)
                or string.format("Volume %d%%", percent)
        end
    end

    awesome.connect_signal(SIGNAL, render)
    if producer.cache then
        render(producer.cache.percent, producer.cache.muted)
    end

    local buttons = {}
    if opts.click_mute then
        table.insert(buttons, awful.button({}, 1, toggle_mute))
    end
    if opts.mixer then
        table.insert(
            buttons,
            awful.button({}, 3, function()
                awful.spawn(opts.mixer)
            end)
        )
    end
    if opts.scroll then
        table.insert(
            buttons,
            awful.button({}, 4, function()
                raise()
            end)
        )
        table.insert(
            buttons,
            awful.button({}, 5, function()
                lower()
            end)
        )
    end
    widget.buttons = buttons

    return widget
end

return setmetatable({
    defaults = defaults,
    signal = SIGNAL,
    setup = start, -- configure the producer without creating a widget
    raise = raise,
    lower = lower,
    toggle_mute = toggle_mute,
    refresh = function()
        start()
        request_update()
    end,
}, {
    __call = function(_, ...)
        return new(...)
    end,
})
