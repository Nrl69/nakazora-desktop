.pragma library

// The match keys and effects a window rule can have, used by WindowRulesPage.qml and its parts.
// The 0.56.2 stubs type only name / enabled / match of HL.WindowRuleSpec; the keys and effects below are
// the wiki's, checked against the 0.56.2 shipped config and binary.
// Adapted from HyprMod (GPL-3.0).

// keys of a rule that are not effects
var reserved = ["match", "name", "enabled", "id"];
// the conditions of a rule's match table
var matchKinds = [
    { key: "class", label: "Window class", kind: "regex", ph: "^(firefox)$", desc: "App class, e.g. firefox or kitty. Regex." },
    { key: "title", label: "Window title", kind: "regex", ph: "^(.*Mozilla Firefox)$", desc: "Window title text. Regex." },
    { key: "initial_class", label: "Initial class", kind: "regex", ph: "^(firefox)$", desc: "Class when the window opened, before the app changed it. Regex." },
    { key: "initial_title", label: "Initial title", kind: "regex", ph: "^(Loading…)$", desc: "Title when the window opened, before the app changed it. Regex." },
    { key: "xwayland", label: "XWayland window", kind: "bool", desc: "Window runs under XWayland." },
    { key: "float", label: "Floating", kind: "bool", desc: "Window is floating. Checked again when that changes." },
    { key: "fullscreen", label: "Fullscreen", kind: "bool", desc: "Window is fullscreen (covering or not). Checked again when that changes." },
    { key: "pin", label: "Pinned", kind: "bool", desc: "Window is pinned to all workspaces. Checked again when that changes." },
    { key: "focus", label: "Focused", kind: "bool", desc: "Window has keyboard focus. Checked again when that changes." },
    { key: "modal", label: "Modal", kind: "bool", desc: "Window is a modal dialog (e.g. \"Are you sure?\")." },
    { key: "group", label: "Grouped", kind: "bool", desc: "Window is in a group." },
    { key: "workspace", label: "On workspace", kind: "text", ph: "1", desc: "Workspace selector: 1, name:work, special:scratch, w[tv1]…" },
    { key: "tag", label: "Tag", kind: "text", ph: "my-tag", desc: "Window has this tag." },
    { key: "xdg_tag", label: "XDG tag", kind: "regex", ph: "^(my-tag)$", desc: "The window's xdgTag. Regex." },
    { key: "content", label: "Content type", kind: "choice", choices: ["none", "photo", "video", "game"], desc: "Content type the app reports." },
    { key: "fullscreen_state_internal", label: "Fullscreen state", kind: "fsstate", desc: "Hyprland's own fullscreen mode for the window." },
    { key: "fullscreen_state_client", label: "Client fullscreen state", kind: "fsstate", desc: "Fullscreen mode the app was told about." }
];
// what a rule can do, in the order the lists and summaries show it
var effectCatalog = [
    // static: evaluated once, when the window opens
    { key: "float", group: "static", type: "bool", label: "Float window", desc: "Open the window detached from the tiling layout." },
    { key: "tile", group: "static", type: "bool", label: "Tile window", desc: "Force the window into the tiling layout." },
    { key: "pin", group: "static", type: "bool", label: "Pin to all workspaces", desc: "Window stays visible on every workspace (floating only)." },
    { key: "center", group: "static", type: "bool", label: "Center on monitor", desc: "Center the window on its monitor (floating only)." },
    { key: "fullscreen", group: "static", type: "bool", label: "Fullscreen", desc: "Open the window fullscreen." },
    { key: "maximize", group: "static", type: "bool", label: "Maximize", desc: "Open the window maximized." },
    { key: "pseudo", group: "static", type: "bool", label: "Pseudotile", desc: "Open the window pseudotiled." },
    { key: "no_initial_focus", group: "static", type: "bool", label: "No initial focus", desc: "Don't focus the window when it opens." },
    { key: "workspace", group: "static", type: "ws", label: "Open on workspace", desc: "1, name:work, special:scratch or unset. Silent opens it without switching there.", def: "1" },
    { key: "monitor", group: "static", type: "mon", label: "Open on monitor", desc: "Monitor to open on. Silent opens it without focusing." },
    { key: "size", group: "static", type: "pair", label: "Set size", desc: "Size of a floating window: pixels or expressions such as monitor_w*0.5.", def: [1280, 720], ph: ["1280", "720"], sep: "×" },
    { key: "move", group: "static", type: "pair", label: "Set position", desc: "Monitor-local position of a floating window: pixels or expressions such as cursor_x-(window_w*0.5).", def: [100, 100], ph: ["100", "100"], sep: "," },
    { key: "suppress_event", group: "static", type: "events", label: "Suppress events", desc: "Ignore these requests from the window.", def: "maximize" },
    { key: "content", group: "static", type: "choice", label: "Content type", desc: "Tell Hyprland what the window shows.", choices: ["none", "photo", "video", "game"], def: "none" },
    { key: "fullscreen_state", group: "static", type: "fsstate", label: "Fullscreen state", desc: "Fullscreen mode Hyprland uses (internal) and the one it tells the app (client).", def: "0 0" },
    { key: "group", group: "static", type: "text", label: "Group", desc: "Space-separated: set [always], lock [always], new, barred, deny, invade, override, unset.", def: "set", ph: "set" },
    { key: "no_close_for", group: "static", type: "int", label: "Can't close for", desc: "killactive is ignored for this long after the window opens.", def: 1000, unit: "ms" },
    { key: "scrolling_width", group: "static", type: "slider", label: "Scrolling column width", desc: "Column width when the window opens on a scrolling-layout workspace.", def: 0.5, min: 0.1, max: 1, step: 0.05 },
    // dynamic: re-evaluated while the window is open
    { key: "opacity", group: "dynamic", type: "opacity", label: "Set opacity", desc: "Multiplies the window's opacity; Absolute replaces it. Per-app transparency from Appearance is added after these rules, so it wins for the same app.", def: "1.00" },
    { key: "rounding", group: "dynamic", type: "slider", label: "Set corner rounding", desc: "Corner rounding of this window.", def: 8, min: 0, max: 50, step: 1, unit: "px", int: true },
    { key: "rounding_power", group: "dynamic", type: "slider", label: "Rounding power", desc: "Corner shape of this window (2 is a circle).", def: 2, min: 2, max: 10, step: 0.1 },
    { key: "border_size", group: "dynamic", type: "slider", label: "Border size", desc: "Border width of this window.", def: 1, min: 0, max: 20, step: 1, unit: "px", int: true },
    { key: "border_color", group: "dynamic", type: "gradient", label: "Border colour", desc: "A colour or gradient for this window's border. Click a swatch to edit it, right-click to remove it.", def: { colors: ["rgba(33ccffee)", "rgba(00ff99ee)"], angle: 45 } },
    { key: "opaque", group: "dynamic", type: "bool", label: "Force opaque", desc: "Active, inactive and fullscreen opacity are 1 for this window." },
    { key: "no_blur", group: "dynamic", type: "bool", label: "No blur", desc: "No background blur behind this window." },
    { key: "no_shadow", group: "dynamic", type: "bool", label: "No shadow", desc: "No drop shadow for this window." },
    { key: "no_anim", group: "dynamic", type: "bool", label: "No animations", desc: "No animations for this window." },
    { key: "no_focus", group: "dynamic", type: "bool", label: "Never focusable", desc: "Hyprland never focuses this window." },
    { key: "stay_focused", group: "dynamic", type: "bool", label: "Stay focused", desc: "Keeps focus as long as the window is visible." },
    { key: "idle_inhibit", group: "dynamic", type: "choice", label: "Inhibit idle", desc: "Prevent idle while this window is around.", choices: ["none", "always", "focus", "fullscreen"], def: "focus" },
    { key: "animation", group: "dynamic", type: "text", label: "Animation style", desc: "Force an animation style, e.g. popin or popin 80%.", def: "popin", ph: "popin 80%" },
    { key: "tag", group: "dynamic", type: "text", label: "Tag", desc: "+name adds a dynamic tag, -name removes it, name toggles it.", def: "", ph: "+my-tag" },
    { key: "max_size", group: "dynamic", type: "pair", label: "Maximum size", desc: "Largest size of a floating window.", def: [800, 600], ph: ["800", "600"], sep: "×" },
    { key: "min_size", group: "dynamic", type: "pair", label: "Minimum size", desc: "Smallest size of a floating window.", def: [200, 150], ph: ["200", "150"], sep: "×" },
    { key: "scroll_mouse", group: "dynamic", type: "slider", label: "Mouse scroll factor", desc: "Overrides input:scroll_factor for this window.", def: 1, min: 0.1, max: 10, step: 0.1 },
    { key: "scroll_touchpad", group: "dynamic", type: "slider", label: "Touchpad scroll factor", desc: "Overrides input:touchpad:scroll_factor for this window.", def: 1, min: 0.1, max: 10, step: 0.1 },
    { key: "tonemap", group: "dynamic", type: "choice", label: "Tonemapping", desc: "on (default), off, clamp, or limited (only the top end).", choices: ["on", "off", "clamp", "limited"], def: "off" },
    { key: "allows_input", group: "dynamic", type: "bool", label: "Allow input", desc: "Force an XWayland window to take input even if it asks not to." },
    { key: "confine_pointer", group: "dynamic", type: "bool", label: "Confine pointer", desc: "Lock the cursor to this window (handy for games)." },
    { key: "dim_around", group: "dynamic", type: "bool", label: "Dim around", desc: "Dim everything around this window (meant for floating windows)." },
    { key: "decorate", group: "dynamic", type: "bool", label: "Decorations", desc: "Draw window decorations (on by default)." },
    { key: "focus_on_activate", group: "dynamic", type: "bool", label: "Focus on activate", desc: "Focus the window when it asks to be focused." },
    { key: "immediate", group: "dynamic", type: "bool", label: "Allow tearing", desc: "Let this window tear (immediate presentation)." },
    { key: "keep_aspect_ratio", group: "dynamic", type: "bool", label: "Keep aspect ratio", desc: "Keep the aspect ratio when resizing with the mouse." },
    { key: "nearest_neighbor", group: "dynamic", type: "bool", label: "Nearest-neighbour filtering", desc: "Scale this window with nearest-neighbour filtering." },
    { key: "no_auto_hdr", group: "dynamic", type: "bool", label: "No auto HDR", desc: "Don't let this window trigger AutoHDR." },
    { key: "no_dim", group: "dynamic", type: "bool", label: "No dim", desc: "Never dim this window." },
    { key: "no_follow_mouse", group: "dynamic", type: "bool", label: "No focus on hover", desc: "Hovering doesn't focus this window when input:follow_mouse is 1." },
    { key: "no_max_size", group: "dynamic", type: "bool", label: "No max size", desc: "Ignore the window's maximum size." },
    { key: "no_screen_share", group: "dynamic", type: "bool", label: "Hide from screen sharing", desc: "Black out this window and its popups in screen shares." },
    { key: "no_shortcuts_inhibit", group: "dynamic", type: "bool", label: "No shortcut inhibit", desc: "The app can't block your shortcuts." },
    { key: "no_vrr", group: "dynamic", type: "bool", label: "No VRR", desc: "Turn VRR off for this window (only with misc:vrr 2 or 3)." },
    { key: "force_rgbx", group: "dynamic", type: "bool", label: "Force RGBX", desc: "Ignore the window's own transparency." },
    { key: "persistent_size", group: "dynamic", type: "bool", label: "Remember size", desc: "A floating window with the same class and title reopens at the size it last had." },
    { key: "render_unfocused", group: "dynamic", type: "bool", label: "Render unfocused", desc: "The window keeps rendering when it isn't visible." },
    { key: "sync_fullscreen", group: "dynamic", type: "bool", label: "Sync fullscreen", desc: "Keep the fullscreen mode the same as the one sent to the window." },
    { key: "xray", group: "dynamic", type: "bool", label: "Blur x-ray", desc: "Blur x-ray mode for this window." }
];
var matchKindsByKey = (() => {
    const m = {};
    for (const k of matchKinds)
        m[k.key] = k;
    return m;
})();
var effectsByKey = (() => {
    const m = {};
    for (const e of effectCatalog)
        m[e.key] = e;
    return m;
})();
var eventNames = ["fullscreen", "maximize", "activate", "activatefocus", "fullscreenoutput", "x11configurerequest"];
var fsOptions = [
    { value: 0, label: "0 · none" },
    { value: 1, label: "1 · maximize" },
    { value: 2, label: "2 · fullscreen" },
    { value: 3, label: "3 · maximize + fullscreen" }
];
// short names for the rule summary
var sumNames = {
    "class": "class", initial_class: "initial class", title: "title", initial_title: "initial title",
    xwayland: "XWayland", float: "floating", fullscreen: "fullscreen", pin: "pinned", focus: "focused",
    modal: "modal", group: "grouped", workspace: "workspace", tag: "tag", xdg_tag: "xdg tag", content: "content",
    fullscreen_state_internal: "fullscreen state", fullscreen_state_client: "client fullscreen state"
};

function matchKind(key) {
    return matchKindsByKey[key] ?? null;
}
function effectSpec(key) {
    return effectsByKey[key] ?? null;
}
