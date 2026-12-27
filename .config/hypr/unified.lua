-- Unified desktop: every window is a tab, driven by the Dux plugin unifiedDesktop.
-- hyprland.lua loads this last, and only while `unified-desktop on` is in effect.

local function rebind(keys, dispatcher, options)
    hl.unbind(keys)
    hl.bind(keys, dispatcher, options)
end

local function shell(name)
    return hl.dsp.global("unified:" .. name)
end

local function is_browser(window)
    return window ~= nil and window.class:lower():match("^zen") ~= nil
end

-- Clicking the sidebar focuses windows; the pointer has to stay on the sidebar.
hl.config({ cursor = { no_warps = true } })

-- One window, one workspace. Splits are made on purpose, by sharing a workspace afterwards.
hl.on("window.open", function(window)
    if window.floating or not window.workspace or window.workspace.special then return end
    for _, other in ipairs(hl.get_windows({ workspace = window.workspace })) do
        if other.address ~= window.address and not other.floating then
            hl.dispatch(hl.dsp.window.move({ workspace = "empty", window = window, follow = true }))
            return
        end
    end
end)

-- Kitty and others ask to be maximised again when they start. Alone that changes nothing here, and in
-- a split it would cover the other half.
hl.window_rule({ match = { class = ".*" }, suppress_event = "maximize" })

rebind("SUPER + S", shell("sidebar"))
rebind("SUPER + B", shell("browser"))
rebind("SUPER + D", shell("desktop"))
-- Closing applications must keep working without the shell; only the shared Zen window needs it.
rebind("SUPER + Q", function()
    local window = hl.get_active_window()
    if is_browser(window) then
        hl.dispatch(shell("close-site"))
    elseif window then
        hl.dispatch(hl.dsp.window.close())
    end
end)
rebind("SUPER + SHIFT + T", shell("reopen"))
rebind("SUPER + Escape", shell("dismiss"))

for i = 1, 9 do rebind("SUPER + " .. i, shell("tab-" .. i)) end
rebind("SUPER + Tab", shell("next"))
rebind("SUPER + SHIFT + Tab", shell("previous"))
rebind("SUPER + CTRL + right", shell("next"))
rebind("SUPER + CTRL + left", shell("previous"))
rebind("SUPER + CTRL + down", shell("next-space"))
rebind("SUPER + CTRL + up", shell("previous-space"))
rebind("SUPER + mouse_down", shell("next"))
rebind("SUPER + mouse_up", shell("previous"))

-- Glance: a window over the current one, with the tab behind it still visible.
hl.workspace_rule({ workspace = "special:glance", gaps_out = { top = 48, right = 120, bottom = 48, left = 120 } })

-- Going from tab to tab slides in the shell, in the order of the sidebar. The compositor knows
-- another order, and its own slide would show from under that one.
hl.animation({ leaf = "workspaces", enabled = false })
-- How the bars go when a window in full screen comes up, and return after it. Carousel.qml waits for it.
hl.animation({ leaf = "fadeLayers", enabled = true, speed = 3, bezier = "default" })
hl.animation({ leaf = "specialWorkspace", enabled = true, speed = 5, bezier = "wind", style = "slidefadevert 20%" })
-- order: the higher, the sooner a panel gets its space at the edge, and the further down on its level it
-- is drawn. Without it the first to appear comes first, and Dux makes its bars anew when their settings
-- change. So those take the whole edge, the sidebar what they leave and the address bar what is beside it.
-- A slide goes under everything else there, and notifications and menus (0) stay on top.
hl.layer_rule({ match = { namespace = "^dms:unified-carousel$" }, order = 4 })
hl.layer_rule({ match = { namespace = "^dms:((bar|dock|frame)(-exclusion)?|dankisland|unified-topbar)$" }, order = 3 })
hl.layer_rule({ match = { namespace = "^dms:unified-sidebar$" }, order = 2 })
hl.layer_rule({ match = { namespace = "^dms:unified-reserve$" }, order = 1 })

-- Touchpad. The shell gets every movement and draws the slide, so it stays under the fingers.
local function follow(kind)
    local function send(...)
        hl.dispatch(hl.dsp.event("unified:" .. table.concat({ kind, ... }, " ")))
    end
    return {
        start = function(e) send("start", e.time_ms) end,
        update = function(e) send("move", ("%.3f"):format(e.delta.x), e.time_ms) end,
        finish = function(e) send("end", e.cancelled and 1 or 0, e.time_ms) end,
    }
end
hl.gesture({ fingers = 3, direction = "horizontal", action = "unset" })
hl.gesture({ fingers = 3, direction = "horizontal", action = follow("tabs") })
hl.gesture({ fingers = 4, direction = "horizontal", action = follow("spaces") })

-- Three fingers up and down keep changing the size of a window, except over a glance: there down
-- pulls it away and up opens it as a tab.
local usual = {
    { fingers = 3, direction = "up", action = "fullscreen" },
    { fingers = 3, direction = "down", action = "fullscreen", mode = "maximize" },
}
local glancing = {
    { fingers = 3, direction = "up", action = function() hl.dispatch(shell("expand")) end },
    { fingers = 3, direction = "down", action = "special", workspace_name = "glance" },
}
local current = usual
local function use(gestures)
    if gestures == current then return end
    for _, gesture in ipairs(current) do
        hl.gesture({ fingers = gesture.fingers, direction = gesture.direction, action = "unset" })
    end
    for _, gesture in ipairs(gestures) do hl.gesture(gesture) end
    current = gestures
end
hl.on("workspace.special_active", function()
    -- Not from within the gesture that causes this.
    hl.timer(function()
        local special = hl.get_active_special_workspace()
        use(special and special.name == "special:glance" and glancing or usual)
    end, { timeout = 30, type = "oneshot" })
end)

-- Wayland only tells a surface about modifiers while it has the keyboard, and the sidebar must
-- not take that from the application being typed in. So the compositor passes them along.
for _, mod in ipairs({ "CTRL", "SHIFT", "ALT" }) do
    hl.bind(mod .. " + mouse:272", shell("click-" .. mod:lower()), { non_consuming = true })
end
