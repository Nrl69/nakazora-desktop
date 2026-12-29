local scheme = require("scheme.current")

hl.config({
    misc = {
        animate_manual_resizes       = false,
        animate_mouse_windowdragging = false,

        disable_hyprland_logo        = true,
        force_default_wallpaper      = 0,
        disable_xdg_env_checks       = true,   -- bin/nakazora-session sets XDG_CURRENT_DESKTOP on purpose

        on_focus_under_fullscreen    = 2,
        allow_session_lock_restore   = true,   -- the lock comes back if the shell restarts while locked
        middle_click_paste           = false,
        focus_on_activate            = true,
        session_lock_xray            = true,

        -- screens turned off by the idle timer come back with any input
        mouse_move_enables_dpms      = true,
        key_press_enables_dpms       = true,

        -- variable refresh rate only for full-screen windows
        vrr                          = 2,

        background_color             = "rgb(" .. scheme.surfaceContainer .. ")",
    },

    debug = {
        error_position = 1
    }
})
