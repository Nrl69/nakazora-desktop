.pragma library

// The pages of the Settings window, in the order they are shown. A line with `header` starts a section.
//
//   comp      a page of the shell's own settings: pages/<comp>.qml. Built while searching too, so every row
//             finds itself.
//   url       any other page file. It isn't built while searching, so `keywords` lists what the search finds it by.
//   groups    lists of Hyprland options (ids of data/hypr-options.json). On a page that has `comp` or `url` they
//             show only with "Advanced" on.
//   preview   what shows above the page: preview/<preview>.qml, which gets the page's label
//   last      `comp` comes under `url` instead of above it
//   adv       the page itself shows only with "Advanced" on (the search always finds it)
//
// A page may have any mix of the three. To add one, write its file and add a line here.
var LIST = [
    { header: "Desktop", icon: "dashboard" },
    { icon: "crop_16_9", label: "Island", desc: "Top bar mode, workspaces and size.", comp: "IslandPage", preview: "BarPreview" },
    { icon: "schedule", label: "Clock", desc: "Time, date and calendar.", comp: "ClockPage", preview: "BarPreview" },
    { icon: "widgets", label: "Widgets", desc: "Calendar, to-do list and weather on the desktop.", comp: "WidgetsPage", preview: "DesktopPreview" },
    { icon: "apps", label: "Dock", desc: "When the dock shows.", comp: "DockPage", preview: "DesktopPreview" },
    { icon: "search", label: "Launcher", desc: "Default apps, favourites, folder search and hidden apps.", comp: "LauncherPage" },
    { icon: "notifications", label: "Notifications", desc: "Pop-ups in the island.", comp: "NotificationsPage", preview: "PopupPreview" },
    { icon: "music_note", label: "Media", desc: "Now playing in the island.", comp: "MediaPage", preview: "PopupPreview" },
    { icon: "lock", label: "Lock screen", desc: "What the lock screen shows.", comp: "LockPage", preview: "LockPreview" },
    { header: "Display", icon: "desktop_windows" },
    { icon: "desktop_windows", label: "Monitors", desc: "Layout, resolution, refresh rate, scale and brightness.", comp: "BrightnessKeysPage", last: true, url: "hypr/MonitorsPage.qml", groups: ["monitor_globals"],
      keywords: ["Layout", "Resolution and refresh rate", "Scale", "Custom scale", "Position", "Rotation", "Flipped", "Mirror", "Main monitor", "Bit depth", "10-bit",
                 "Colour management", "HDR", "sRGB", "Adobe RGB", "Wide gamut (BT.2020)", "Variable refresh rate", "Brightness", "SDR brightness", "SDR saturation", "Monitor max luminance"] },
    { icon: "wallpaper", label: "Wallpaper", desc: "Where wallpapers are read from.", comp: "WallpaperPage", preview: "BarPreview" },
    { header: "Look", icon: "palette" },
    { icon: "palette", label: "Appearance", desc: "Transparency, colours, font, corners, blur and shadows.", comp: "AppearancePage", preview: "WindowsPreview", groups: ["decoration"] },
    { icon: "animation", label: "Animations", desc: "The shell's motion and Hyprland's window animations.", comp: "MotionPage", url: "hypr/AnimationsPage.qml",
      keywords: ["Curves", "Bezier", "Spring", "New curve", "Presets", "Speed", "Style", "Windows", "Layers", "Fade", "Fading", "Workspaces", "Special workspace", "Popups",
                 "Border angle", "Shadow angle", "Glow angle", "Zoom factor", "Monitor added", "Wrap-around slide", "DPMS"] },
    { icon: "arrow_selector_tool", label: "Cursor", desc: "Cursor theme, size and behaviour.", url: "hypr/CursorPage.qml",
      keywords: ["Cursor theme", "Cursor size", "XCURSOR_THEME", "XCURSOR_SIZE", "HYPRCURSOR_THEME", "HYPRCURSOR_SIZE", "Hyprcursor", "Hardware cursors", "Cursor warps",
                 "Inactive timeout", "Hide on key press"] },
    { header: "Windows", icon: "select_window" },
    { icon: "tune", label: "General", desc: "Gaps, borders, layout and snapping.", groups: ["general"], preview: "WindowsPreview" },
    { icon: "dashboard", label: "Layouts", adv: true, desc: "Dwindle, master and scrolling layouts.", groups: ["dwindle", "master", "scrolling"] },
    { icon: "select_window", label: "Window rules", desc: "Per-app window behaviour.", url: "hypr/WindowRulesPage.qml",
      keywords: ["Window class", "Window title", "Float window", "Tile window", "Floating", "Fullscreen", "Maximize", "Pin to all workspaces", "Open on workspace",
                 "Open on monitor", "Set opacity", "Set size", "Set position", "Center on monitor", "Border colour", "Border size", "Set corner rounding", "No blur",
                 "No shadow", "No animations", "Inhibit idle", "Allow tearing", "Keep aspect ratio", "Hide from screen sharing", "Tag", "XWayland window"] },
    { icon: "layers", label: "Layer rules", adv: true, desc: "Rules for bars, panels and overlays.", url: "hypr/LayerRulesPage.qml",
      keywords: ["Namespace", "Blur", "Blur popups", "Xray", "Ignore alpha", "Dim around", "No animations", "Animation style", "No screen share", "Order", "Above lock screen"] },
    { icon: "grid_view", label: "Workspaces", desc: "Workspace rules: monitor, gaps, persistence.", url: "hypr/WorkspacesPage.qml",
      keywords: ["Workspace rules", "Bind to monitor", "Default for monitor", "Persistent", "Gaps", "Inner gaps", "Outer gaps", "Floating gaps", "Border size", "Rounding",
                 "Decorations", "Shadow", "Layout", "Dwindle", "Master", "Monocle", "Scrolling", "Default name", "Special", "Slide"] },
    { header: "Input", icon: "keyboard" },
    { icon: "keyboard", label: "Keyboard & mouse", desc: "Keyboard, mouse and touchpad.", groups: ["input"] },
    { icon: "swipe", label: "Gestures", adv: true, desc: "Touchpad and touchscreen workspace swipes.", groups: ["gestures"] },
    { icon: "keyboard_command_key", label: "Keybinds", desc: "Click the keys of a shortcut, then press the new ones.", url: "hypr/KeybindsPage.qml",
      keywords: ["Shortcuts", "Your shortcuts", "Add shortcut", "Keys", "Action", "Mouse drag", "Mouse button", "Submap", "Repeat while held", "Run on key release",
                 "Run on long press", "Works on the lock screen", "Volume up", "Screen brightness up", "Print screen", "SUPER", "ALT", "CTRL", "SHIFT"] },
    { header: "System", icon: "settings" },
    { icon: "bolt", label: "Power & idle", desc: "Power profile, and what happens when you leave the computer.", comp: "PowerPage" },
    { icon: "sports_esports", label: "Game mode", desc: "Full performance while a game is open; everything comes back when it closes.", comp: "GameModePage" },
    { icon: "system_update_alt", label: "Updates", desc: "Nakazora, system, AUR and Flatpak updates: what's new, what's important.", url: "UpdatesPage.qml",
      keywords: ["Update now", "Check now", "pacman", "paru", "AUR", "Flatpak", "News", "Security", "Restart", "Reboot", "Watch list", "pacnew", "Upgrade"] },
    { icon: "delete", label: "Apps", desc: "What is installed, how big it is, and uninstall.", url: "AppsPage.qml",
      keywords: ["Uninstall", "Remove", "Programs", "Packages", "AUR", "Flatpak", "AppImage", "Installed", "Size"] },
    { icon: "rocket_launch", label: "Startup & environment", adv: true, desc: "Programs started at login and environment variables.", url: "hypr/StartupPage.qml",
      keywords: ["Autostart", "Programs started with Hyprland", "Command", "exec", "Environment variables", "Variables for every app"] },
    { icon: "bookmarks", label: "Profiles", adv: true, desc: "Save and restore whole Hyprland setups.", url: "hypr/ProfilesPage.qml",
      keywords: ["Saved profiles", "Save as profile", "Save current", "Load", "Import", "Import from file", "Rename profile"] },
    { icon: "more_horiz", label: "Other", adv: true, desc: "XWayland, ecosystem and miscellaneous.", groups: ["xwayland", "ecosystem", "misc"] }
];
