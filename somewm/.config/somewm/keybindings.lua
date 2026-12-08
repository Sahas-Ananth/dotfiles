-- keybindings.lua - Global and per-client keybindings.
--
-- Usage (rc.lua, after the widgets and menus exist):
--   require("keybindings").setup({
--       modkey = modkey,
--       terminal = terminal,
--       volume_widget = volume_widget,
--   })
--
-- Press Mod4+s to see every binding (grouped by the `group` fields below).

local gears = require("gears")
local awful = require("awful")
local naughty = require("naughty")
local menubar = require("menubar")
local hotkeys_popup = require("awful.hotkeys_popup")

local M = {}

function M.setup(env)
    local modkey = env.modkey
    local terminal = env.terminal
    local volume_widget = env.volume_widget

    -- somewm
    awful.keyboard.append_global_keybindings({
        awful.key({
            modifiers = { modkey },
            key = "slash",
            on_press = hotkeys_popup.show_help,
            description = "show help",
            group = "somewm",
        }),
        awful.key({
            modifiers = { modkey },
            key = "F2",
            on_press = function()
                mymainmenu:show()
            end,
            description = "show main menu",
            group = "somewm",
        }),
        awful.key({
            modifiers = { modkey },
            key = "F5",
            on_press = awesome.restart,
            description = "reload somewm",
            group = "somewm",
        }),
        awful.key({
            modifiers = { modkey },
            key = "F4",
            on_press = awesome.quit,
            description = "quit somewm",
            group = "somewm",
        }),
        awful.key({
            modifiers = { modkey },
            key = "Escape",
            on_press = function()
                awesome.lock()
            end,
            description = "lock screen",
            group = "somewm",
        }),
        awful.key({
            modifiers = { modkey },
            key = "F3",
            on_press = function()
                awful.prompt.run({
                    prompt = "Run Lua code: ",
                    textbox = awful.screen.focused().mypromptbox.widget,
                    exe_callback = function(s)
                        return assert((loadstring or load)(s))()
                    end,
                    history_path = gears.filesystem.get_cache_dir() .. "history_eval",
                })
            end,
            description = "lua execute prompt",
            group = "somewm",
        }),
        awful.key({
            modifiers = { modkey, "Shift" },
            key = "d",
            on_press = function()
                naughty.suspended = not naughty.suspended
                naughty.notification({
                    title = "Notifications",
                    text = naughty.suspended and "Do Not Disturb" or "Resumed",
                    timeout = 2,
                    ignore_suspend = true,
                })
            end,
            description = "toggle do-not-disturb",
            group = "somewm",
        }),
    })

    -- launcher
    awful.keyboard.append_global_keybindings({
        awful.key({
            modifiers = { modkey },
            key = "t",
            on_press = function()
                awful.spawn(terminal)
            end,
            description = "open a terminal",
            group = "launcher",
        }),
        awful.key({
            modifiers = { modkey },
            key = "r",
            on_press = function()
                awful.screen.focused().mypromptbox:run()
            end,
            description = "run prompt",
            group = "launcher",
        }),
        awful.key({
            modifiers = { modkey },
            key = "p",
            on_press = function()
                menubar.show()
            end,
            description = "show the menubar",
            group = "launcher",
        }),
    })

    -- tag
    awful.keyboard.append_global_keybindings({
        awful.key({
            modifiers = { modkey },
            key = "Left",
            on_press = awful.tag.viewprev,
            description = "view previous",
            group = "tag",
        }),
        awful.key({
            modifiers = { modkey },
            key = "Right",
            on_press = awful.tag.viewnext,
            description = "view next",
            group = "tag",
        }),
        awful.key({
            modifiers = { modkey },
            key = "BackSpace",
            on_press = awful.tag.history.restore,
            description = "go back",
            group = "tag",
        }),
        awful.key({
            modifiers = { modkey, "Shift" },
            key = "r",
            on_press = function()
                local s = awful.screen.focused()
                local t = s.selected_tag
                if not t then
                    return
                end
                awful.prompt.run({
                    prompt = "Rename tag: ",
                    text = t.name,
                    textbox = s.mypromptbox.widget,
                    exe_callback = function(new_name)
                        if new_name and new_name ~= "" then
                            t.name = new_name
                        end
                    end,
                })
            end,
            description = "rename current tag",
            group = "tag",
        }),
    })

    -- client
    awful.keyboard.append_global_keybindings({
        awful.key({
            modifiers = { modkey },
            key = "j",
            on_press = function()
                awful.client.focus.byidx(1)
            end,
            description = "focus next by index",
            group = "client",
        }),
        awful.key({
            modifiers = { modkey },
            key = "k",
            on_press = function()
                awful.client.focus.byidx(-1)
            end,
            description = "focus previous by index",
            group = "client",
        }),
        awful.key({
            modifiers = { modkey },
            key = "Tab",
            on_press = function()
                awful.client.focus.history.previous()
                if client.focus then
                    client.focus:raise()
                end
            end,
            description = "go back",
            group = "client",
        }),
        awful.key({
            modifiers = { modkey },
            key = "u",
            on_press = awful.client.urgent.jumpto,
            description = "jump to urgent client",
            group = "client",
        }),
        awful.key({
            modifiers = { modkey, "Shift" },
            key = "j",
            on_press = function()
                awful.client.swap.byidx(1)
            end,
            description = "swap with next client by index",
            group = "client",
        }),
        awful.key({
            modifiers = { modkey, "Shift" },
            key = "k",
            on_press = function()
                awful.client.swap.byidx(-1)
            end,
            description = "swap with previous client by index",
            group = "client",
        }),
        awful.key({
            modifiers = { modkey, "Control" },
            key = "n",
            on_press = function()
                local c = awful.client.restore()
                if c then
                    c:activate({ raise = true, context = "key.unminimize" })
                end
            end,
            description = "restore minimized",
            group = "client",
        }),
    })

    -- screen
    awful.keyboard.append_global_keybindings({
        awful.key({
            modifiers = { modkey, "Control" },
            key = "j",
            on_press = function()
                awful.screen.focus_relative(1)
            end,
            description = "focus the next screen",
            group = "screen",
        }),
        awful.key({
            modifiers = { modkey, "Control" },
            key = "k",
            on_press = function()
                awful.screen.focus_relative(-1)
            end,
            description = "focus the previous screen",
            group = "screen",
        }),
    })

    -- audio (requires wpctl from wireplumber; widgets/volume.lua caps at 100% and
    -- refreshes the volume widget immediately)
    awful.keyboard.append_global_keybindings({
        awful.key({
            modifiers = {},
            key = "XF86AudioRaiseVolume",
            on_press = function()
                volume_widget.raise()
            end,
            description = "raise volume",
            group = "audio",
        }),
        awful.key({
            modifiers = {},
            key = "XF86AudioLowerVolume",
            on_press = function()
                volume_widget.lower()
            end,
            description = "lower volume",
            group = "audio",
        }),
        awful.key({
            modifiers = {},
            key = "XF86AudioMute",
            on_press = function()
                volume_widget.toggle_mute()
            end,
            description = "mute output",
            group = "audio",
        }),
        awful.key({
            modifiers = {},
            key = "XF86AudioMicMute",
            on_press = function()
                awful.spawn("wpctl set-mute @DEFAULT_SOURCE@ toggle")
            end,
            description = "mute microphone",
            group = "audio",
        }),
    })

    -- media (requires playerctl; playerctld, autostarted in rc.lua, sends these
    -- to the most recently active player)
    awful.keyboard.append_global_keybindings({
        awful.key({
            modifiers = {},
            key = "XF86AudioPlay",
            on_press = function()
                awful.spawn({ "playerctl", "play-pause" })
            end,
            description = "play / pause",
            group = "media",
        }),
        awful.key({
            modifiers = {},
            key = "XF86AudioPrev",
            on_press = function()
                awful.spawn({ "playerctl", "previous" })
            end,
            description = "previous track",
            group = "media",
        }),
        awful.key({
            modifiers = {},
            key = "XF86AudioNext",
            on_press = function()
                awful.spawn({ "playerctl", "next" })
            end,
            description = "next track",
            group = "media",
        }),
    })

    -- brightness (requires brightnessctl)
    awful.keyboard.append_global_keybindings({
        awful.key({
            modifiers = {},
            key = "XF86MonBrightnessUp",
            on_press = function()
                awful.spawn("brightnessctl set 5%+")
            end,
            description = "raise brightness",
            group = "brightness",
        }),
        awful.key({
            modifiers = {},
            key = "XF86MonBrightnessDown",
            on_press = function()
                awful.spawn("brightnessctl set 5%-")
            end,
            description = "lower brightness",
            group = "brightness",
        }),
    })

    -- screenshot (requires grim, slurp and satty). Drag a region or click an
    -- output, then annotate / save / copy in satty. Esc in slurp cancels.
    -- GDK_DEBUG=portals: satty 0.23.0 drops its Save As dialog right after
    -- opening it, which kills GTK's built-in chooser ("The folder contents
    -- could not be displayed: Operation was cancelled"). The portal's chooser
    -- runs in another process and is unaffected.
    awful.keyboard.append_global_keybindings({
        awful.key({
            modifiers = {},
            key = "Print",
            on_press = function()
                awful.spawn.with_shell(
                    "geom=$(slurp -o -c '#ff0000ff') && grim -g \"$geom\" -t png - | GDK_DEBUG=portals satty --filename -"
                )
            end,
            description = "screenshot region / output and annotate",
            group = "screenshot",
        }),
    })

    -- layout
    awful.keyboard.append_global_keybindings({
        awful.key({
            modifiers = { modkey },
            key = "l",
            on_press = function()
                awful.tag.incmwfact(0.05)
            end,
            description = "increase master width factor",
            group = "layout",
        }),
        awful.key({
            modifiers = { modkey },
            key = "h",
            on_press = function()
                awful.tag.incmwfact(-0.05)
            end,
            description = "decrease master width factor",
            group = "layout",
        }),
        awful.key({
            modifiers = { modkey },
            key = "z",
            on_press = function()
                awful.tag.incnmaster(1, nil, true)
            end,
            description = "increase the number of master clients",
            group = "layout",
        }),
        awful.key({
            modifiers = { modkey, "Shift" },
            key = "z",
            on_press = function()
                awful.tag.incnmaster(-1, nil, true)
            end,
            description = "decrease the number of master clients",
            group = "layout",
        }),
        awful.key({
            modifiers = { modkey },
            key = "c",
            on_press = function()
                awful.tag.incncol(1, nil, true)
            end,
            description = "increase the number of columns",
            group = "layout",
        }),
        awful.key({
            modifiers = { modkey, "Shift" },
            key = "c",
            on_press = function()
                awful.tag.incncol(-1, nil, true)
            end,
            description = "decrease the number of columns",
            group = "layout",
        }),
        awful.key({
            modifiers = { modkey },
            key = "a",
            on_press = function()
                awful.layout.inc(1)
            end,
            description = "select next",
            group = "layout",
        }),
        awful.key({
            modifiers = { modkey, "Shift" },
            key = "a",
            on_press = function()
                awful.layout.inc(-1)
            end,
            description = "select previous",
            group = "layout",
        }),
    })

    -- tag (numrow)
    --
    -- These bindings work as four Mod variants:
    --   Mod+N            view only this tag
    --   Mod+Ctrl+N       toggle viewing this tag (multi-tag view)
    --   Mod+Shift+N      move focused client to this tag
    --   Mod+Ctrl+Shift+N toggle focused client on this tag (one client, many tags)
    awful.keyboard.append_global_keybindings({
        awful.key({
            modifiers = { modkey },
            keygroup = "numrow",
            description = "only view tag",
            group = "tag",
            on_press = function(index)
                local screen = awful.screen.focused()
                local tag = screen.tags[index]
                if tag then
                    tag:view_only()
                end
            end,
        }),
        awful.key({
            modifiers = { modkey, "Control" },
            keygroup = "numrow",
            description = "toggle tag",
            group = "tag",
            on_press = function(index)
                local screen = awful.screen.focused()
                local tag = screen.tags[index]
                if tag then
                    awful.tag.viewtoggle(tag)
                end
            end,
        }),
        awful.key({
            modifiers = { modkey, "Shift" },
            keygroup = "numrow",
            description = "move focused client to tag",
            group = "tag",
            on_press = function(index)
                if client.focus then
                    local tag = client.focus.screen.tags[index]
                    if tag then
                        client.focus:move_to_tag(tag)
                    end
                end
            end,
        }),
        awful.key({
            modifiers = { modkey, "Control", "Shift" },
            keygroup = "numrow",
            description = "toggle focused client on tag",
            group = "tag",
            on_press = function(index)
                if client.focus then
                    local tag = client.focus.screen.tags[index]
                    if tag then
                        client.focus:toggle_tag(tag)
                    end
                end
            end,
        }),
    })

    -- layout (numpad)
    awful.keyboard.append_global_keybindings({
        awful.key({
            modifiers = { modkey },
            keygroup = "numpad",
            description = "select layout directly",
            group = "layout",
            on_press = function(index)
                local t = awful.screen.focused().selected_tag
                if t then
                    t.layout = t.layouts[index] or t.layout
                end
            end,
        }),
    })

    -- Per-client keybindings, registered via signal so other code can append to
    -- the defaults.
    client.connect_signal("request::default_keybindings", function()
        awful.keyboard.append_client_keybindings({
            awful.key({
                modifiers = { modkey, "Shift" },
                key = "f",
                on_press = function(c)
                    c.fullscreen = not c.fullscreen
                    c:raise()
                end,
                description = "toggle fullscreen",
                group = "client",
            }),
            awful.key({
                modifiers = { modkey },
                key = "q",
                on_press = function(c)
                    c:kill()
                end,
                description = "close",
                group = "client",
            }),
            awful.key({
                modifiers = { modkey },
                key = "f",
                on_press = function(c)
                    c.floating = not c.floating
                end,
                description = "toggle floating",
                group = "client",
            }),
            awful.key({
                modifiers = { modkey, "Shift" },
                key = "Home",
                on_press = function(c)
                    c:swap(awful.client.visible(c.screen)[1])
                end,
                description = "move to master",
                group = "client",
            }),
            awful.key({
                modifiers = { modkey },
                key = "o",
                on_press = function(c)
                    c:move_to_screen()
                end,
                description = "move to screen",
                group = "client",
            }),
            awful.key({
                modifiers = { modkey, "Shift" },
                key = "y",
                on_press = function(c)
                    c.ontop = not c.ontop
                end,
                description = "toggle keep on top",
                group = "client",
            }),
            awful.key({
                modifiers = { modkey },
                key = "y",
                on_press = function(c)
                    c.sticky = not c.sticky
                end,
                description = "toggle sticky (show on all tags)",
                group = "client",
            }),
            awful.key({
                modifiers = { modkey },
                key = "n",
                on_press = function(c)
                    c.minimized = true
                end,
                description = "minimize",
                group = "client",
            }),
            awful.key({
                modifiers = { modkey },
                key = "m",
                on_press = function(c)
                    c.maximized = not c.maximized
                    c:raise()
                end,
                description = "(un)maximize",
                group = "client",
            }),
            awful.key({
                modifiers = { modkey, "Control" },
                key = "m",
                on_press = function(c)
                    c.maximized_vertical = not c.maximized_vertical
                    c:raise()
                end,
                description = "(un)maximize vertically",
                group = "client",
            }),
            awful.key({
                modifiers = { modkey, "Shift" },
                key = "m",
                on_press = function(c)
                    c.maximized_horizontal = not c.maximized_horizontal
                    c:raise()
                end,
                description = "(un)maximize horizontally",
                group = "client",
            }),
        })
    end)
end

return M
