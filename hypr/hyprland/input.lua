-- Keyboard layout, mouse speed and scrolling are set by the Settings window (Input page).
hl.config({
    input = {
        numlock_by_default = false,
        repeat_delay       = 250,
        repeat_rate        = 35,
        focus_on_close     = 1,

        touchpad = {
            tap_to_click         = true,
            natural_scroll       = true,
            disable_while_typing = true,
        },
    },

    binds = {
        scroll_event_delay = 0,
    },

    cursor = {
        hotspot_padding = 1,
    },
})

-- three fingers sideways on a touchpad: previous / next workspace
hl.gesture({ fingers = 3, direction = "horizontal", action = "workspace" })
