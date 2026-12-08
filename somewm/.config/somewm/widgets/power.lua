-- widgets/power.lua - Power button for the wibar.
--
-- Click the icon for a menu: Lock, Suspend, Log out, Reboot, Power off.
-- Actions listed in `confirm` replace the menu with a small Confirm / Cancel
-- menu in the same place first, so a stray click cannot end the session.
--
-- Suspend locks the screen first (awesome.lock()), waits a moment for the
-- lock screen to be drawn, then suspends - so the laptop is already locked
-- before it sleeps. If locking fails, it does not suspend.
--
-- Usage:
--   local power = require("widgets.power")   -- after beautiful.init()
--   power()                                  -- defaults
--   power({ confirm = { poweroff = true } }) -- override anything below
--   mypower:toggle()                         -- open/close the menu (keybindings)
--
-- Every option can also be set from the theme as beautiful.power_<option>.

local awful = require("awful")
local beautiful = require("beautiful")
local gears = require("gears")
local naughty = require("naughty")
local wibox = require("wibox")
local hover_close = require("widgets.hover_close")
local dpi = beautiful.xresources.apply_dpi

local defaults = {
    icon = "\u{f011}", -- nf-fa power off
    icon_font = "FiraCode Nerd Font Propo 11",
    color = nil, -- nil -> beautiful.fg_normal at creation time
    margins = { left = dpi(6), right = dpi(8) },

    -- Menu entries, top to bottom. `id` is matched against `confirm` and
    -- `commands`; set `entries` to reorder or drop options.
    entries = {
        { id = "lock", label = "Lock", glyph = "\u{f023}" },
        { id = "suspend", label = "Suspend", glyph = "\u{f186}" },
        { id = "logout", label = "Log out", glyph = "\u{f08b}" },
        { id = "reboot", label = "Reboot", glyph = "\u{f2f1}" },
        { id = "poweroff", label = "Power off", glyph = "\u{f011}" },
    },
    confirm = { logout = true, reboot = true, poweroff = true },
    commands = {
        suspend = { "systemctl", "suspend" },
        reboot = { "systemctl", "reboot" },
        poweroff = { "systemctl", "poweroff" },
    },
    lock_delay = 0.5, -- seconds between locking and suspending
    menu_width = dpi(180),
    menu_gap = dpi(4), -- space between the menu and the bar / screen edge
    close_on_leave = true, -- close the menu once the pointer has left it and the icon
    leave_delay = 0.4, -- seconds outside both before it closes
}

local function resolve(args)
    args = args or {}
    local opts = {}
    for k, v in pairs(defaults) do
        local value = args[k]
        if value == nil then
            value = beautiful["power_" .. k]
        end
        if value == nil then
            value = v
        end
        opts[k] = value
    end
    opts.color = opts.color or beautiful.fg_normal
    return opts
end

local function notify_error(message)
    naughty.notification({ urgency = "critical", title = "Power menu", message = message })
end

local function run(cmd)
    awful.spawn.easy_async(cmd, function(_, stderr, _, code)
        if code ~= 0 then
            notify_error(table.concat(cmd, " ") .. " failed: " .. (stderr ~= "" and stderr or ("exit " .. code)))
        end
    end)
end

-- Never leave a menu (and its keygrabber) open under the lock screen,
-- whatever locked it (idle timer, keybinding, suspend). One handler for all
-- widgets; widgets from removed screens drop out of the weak table.
local live_widgets = setmetatable({}, { __mode = "k" })
awesome.connect_signal("lock::activate", function()
    for w in pairs(live_widgets) do
        w:close()
    end
end)

local function new(args)
    local opts = resolve(args)

    local actions = {
        lock = function()
            if not awesome.lock() then
                notify_error("Could not lock the screen (no lock screen registered).")
            end
        end,
        suspend = function()
            -- Never sleep unlocked: lock, give the lock screen a frame or two
            -- to be drawn, then suspend.
            if not awesome.lock() then
                notify_error("Could not lock the screen, so not suspending.")
                return
            end
            gears.timer.start_new(opts.lock_delay, function()
                run(opts.commands.suspend)
                return false
            end)
        end,
        logout = function()
            awesome.quit()
        end,
        reboot = function()
            run(opts.commands.reboot)
        end,
        poweroff = function()
            run(opts.commands.poweroff)
        end,
    }

    local menu_theme = { width = opts.menu_width }

    -- The open menu (main or confirm), or nil. A fresh awful.menu is built on
    -- every open and dropped on close, so no state can go stale across a
    -- lock, a suspend or a monitor change.
    local current
    local hc -- hover_close watcher, created below with the widget

    local function close()
        if hc then
            hc:cancel()
        end
        if current then
            current:hide()
            current = nil
        end
    end

    -- awful.menu opens with its left edge at the pointer and does not keep
    -- itself on screen, and this widget sits at the right edge of the bar.
    -- Open just below the bar (workarea top), shifted left to stay on screen.
    local function open(items)
        close()
        current = awful.menu({ items = items, theme = menu_theme })
        local area = mouse.screen.workarea
        local x = math.min(mouse.coords().x, area.x + area.width - opts.menu_width - opts.menu_gap)
        current:show({ coords = { x = math.max(area.x, x), y = area.y + opts.menu_gap } })
        if hc then
            hc:watch(current.wibox) -- a fresh wibox each time; the old one goes with its menu
            hc:cancel()
        end
    end

    -- Menu callbacks return nothing, so awful.menu hides the menu (and stops
    -- its keygrabber) right after calling them. Run the real work on the next
    -- main-loop pass, once the menu is fully gone - locking from inside the
    -- open menu's own callback is what to avoid.
    local function after_close(fn)
        return function()
            current = nil
            gears.timer.delayed_call(fn)
        end
    end

    local function label_for(entry, text)
        return (entry.glyph and (entry.glyph .. "  ") or "") .. text
    end

    local main_items = {}
    for _, entry in ipairs(opts.entries) do
        local action = actions[entry.id] or entry.action
        if action then
            if opts.confirm[entry.id] then
                -- A separate menu in the same place (a submenu would open to
                -- the right, off screen).
                table.insert(main_items, {
                    label_for(entry, entry.label),
                    after_close(function()
                        open({
                            { label_for(entry, "Confirm " .. entry.label:lower()), after_close(action) },
                            { "Cancel", after_close(function() end) },
                        })
                    end),
                })
            else
                table.insert(main_items, { label_for(entry, entry.label), after_close(action) })
            end
        end
    end

    local widget = wibox.widget({
        {
            markup = string.format(
                '<span font="%s" foreground="%s">%s</span>',
                gears.string.xml_escape(opts.icon_font),
                opts.color,
                opts.icon
            ),
            widget = wibox.widget.textbox,
        },
        left = opts.margins.left,
        right = opts.margins.right,
        top = opts.margins.top,
        bottom = opts.margins.bottom,
        widget = wibox.container.margin,
    })

    widget.buttons = {
        awful.button({}, 1, function()
            widget:toggle()
        end),
    }

    if opts.close_on_leave then
        hc = hover_close(close, opts.leave_delay)
        hc:watch(widget)
    end

    --- Open or close the power menu (e.g. from a keybinding).
    function widget:toggle()
        if current and current.wibox.visible then
            close()
        else
            open(main_items)
        end
    end

    --- Close the menu if it is open.
    function widget:close()
        close()
    end

    --- The menu currently open (main or confirm), or nil.
    function widget:get_open_menu()
        return current
    end

    live_widgets[widget] = true
    return widget
end

return setmetatable({ defaults = defaults }, {
    __call = function(_, ...)
        return new(...)
    end,
})
