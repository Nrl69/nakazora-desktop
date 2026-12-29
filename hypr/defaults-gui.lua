-- The look a new installation starts with. Copied to ~/.config/nakazora/hyprland-gui.lua once; from then on
-- the Settings window owns that copy.

hl.env("XCURSOR_THEME", "capitaine-cursors")
hl.env("XCURSOR_SIZE", "28")

hl.config({
    ["animations.enabled"] = true,
    ["decoration.blur.enabled"] = true,
    ["decoration.blur.passes"] = 2,
    ["decoration.blur.size"] = 7,
    ["decoration.shadow.enabled"] = true,
    ["ecosystem.no_donation_nag"] = true,
    ["ecosystem.no_update_news"] = true,
    ["general.border_size"] = 0,
    ["general.extend_border_grab_area"] = 15,
    ["general.gaps_in"] = 2,
    ["general.gaps_out"] = 3,
    ["general.hover_icon_on_border"] = false,
    ["general.layout"] = "dwindle",
    ["general.resize_on_border"] = false,
    ["general.snap.enabled"] = true,
    ["misc.animate_manual_resizes"] = true,
    ["misc.disable_hyprland_logo"] = true,
    ["misc.disable_splash_rendering"] = true,
})

-- Curves
hl.curve("easeInBack", { points = { { 0.36, 0 }, { 0.66, -0.56 } }, type = "bezier" })
hl.curve("easeInOut", { points = { { 0.42, 0 }, { 0.58, 1 } }, type = "bezier" })
hl.curve("easeInOutBack", { points = { { 0.68, -0.6 }, { 0.32, 1.6 } }, type = "bezier" })
hl.curve("easeInSine", { points = { { 0.12, 0 }, { 0.39, 0 } }, type = "bezier" })
hl.curve("easeOutQuint", { points = { { 0.23, 1 }, { 0.32, 1 } }, type = "bezier" })
hl.curve("almostLinear", { points = { { 0.5, 0.5 }, { 0.75, 1 } }, type = "bezier" })
hl.curve("quick", { points = { { 0.15, 0 }, { 0.1, 1 } }, type = "bezier" })
hl.curve("easeOutCubic", { points = { { 0.33, 1 }, { 0.68, 1 } }, type = "bezier" })

-- Animations
hl.animation({ bezier = "easeOutQuint", enabled = true, leaf = "windows", speed = 3, style = "popin 87%" })
hl.animation({ bezier = "easeOutQuint", enabled = true, leaf = "layers", speed = 2.5, style = "fade" })
hl.animation({ bezier = "quick", enabled = true, leaf = "fade", speed = 3 })
hl.animation({ bezier = "easeOutQuint", enabled = true, leaf = "workspaces", speed = 3, style = "slidefade" })
hl.animation({ bezier = "default", enabled = true, leaf = "zoomFactor", speed = 6 })
hl.animation({ bezier = "default", enabled = true, leaf = "monitorAdded", speed = 6 })
hl.animation({ bezier = "default", enabled = false, leaf = "global", speed = 8 })
hl.animation({ bezier = "almostLinear", enabled = true, leaf = "fadeLayers", speed = 1.8 })
hl.animation({ bezier = "easeOutQuint", enabled = true, leaf = "windowsIn", speed = 3.5, style = "popin 90%" })
hl.animation({ bezier = "easeOutQuint", enabled = true, leaf = "windowsOut", speed = 2.5, style = "popin 90%" })
hl.animation({ bezier = "easeOutCubic", enabled = true, leaf = "windowsMove", speed = 4.5 })
hl.animation({ bezier = "easeOutQuint", enabled = true, leaf = "layersIn", speed = 2.5, style = "fade" })
hl.animation({ bezier = "linear", enabled = true, leaf = "layersOut", speed = 1.5, style = "fade" })
hl.animation({ bezier = "easeOutQuint", enabled = true, leaf = "fadeIn", speed = 2 })
hl.animation({ bezier = "easeOutQuint", enabled = true, leaf = "fadeOut", speed = 2.2 })
hl.animation({ bezier = "almostLinear", enabled = true, leaf = "fadeLayersOut", speed = 1.4 })

