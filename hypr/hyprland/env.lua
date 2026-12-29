-- Environment for everything started from Hyprland.
-- The cursor theme and size are set by the Settings window (Cursor page).

local function exists(path)
    local file = io.open(path)
    if file then file:close() end
    return file ~= nil
end

-- Qt apps: KDE's own look where it is installed, otherwise the portal's (file dialogs, dark mode)
if exists("/usr/lib/qt6/plugins/platformthemes/KDEPlasmaPlatformTheme6.so") then
    hl.env("QT_QPA_PLATFORMTHEME", "kde")
    hl.env("PLASMA_INTEGRATION_USE_PORTAL", "1")
else
    hl.env("QT_QPA_PLATFORMTHEME", "xdgdesktopportal")
end
hl.env("QT_WAYLAND_DISABLE_WINDOWDECORATION", "1")
hl.env("QT_AUTO_SCREEN_SCALE_FACTOR", "1")

-- Toolkit backends: Wayland first, X11 as the fallback
hl.env("GDK_BACKEND", "wayland,x11")
hl.env("QT_QPA_PLATFORM", "wayland;xcb")
hl.env("SDL_VIDEODRIVER", "wayland,x11,windows")
hl.env("CLUTTER_BACKEND", "wayland")
hl.env("ELECTRON_OZONE_PLATFORM_HINT", "auto")

-- "Nakazora" first: default apps and portals can be set for this desktop alone
hl.env("XDG_CURRENT_DESKTOP", "Nakazora:Hyprland")
hl.env("XDG_SESSION_TYPE", "wayland")
hl.env("XDG_SESSION_DESKTOP", "Hyprland")

hl.env("_JAVA_AWT_WM_NONREPARENTING", "1")

-- Only where NVIDIA is the only graphics card (bin/nakazora-session finds out). With a second card these
-- lines would push every app onto the NVIDIA one.
if os.getenv("NAKAZORA_GPU") == "nvidia" then
    hl.env("LIBVA_DRIVER_NAME", "nvidia")
    hl.env("NVD_BACKEND", "direct")
    hl.env("__GLX_VENDOR_LIBRARY_NAME", "nvidia")
    hl.env("MOZ_DISABLE_RDD_SANDBOX", "1")
    -- The driver keeps a timing record of every frame for nvidia-powerd and never frees it, so Hyprland's
    -- memory grows all day. This undocumented switch turns the record off.
    hl.env("__GL_4718a5", "0")
end

-- bin/nakazora-hyprland starts Hyprland with jemalloc. Cleared here, so apps keep their normal allocator.
hl.env("LD_PRELOAD", "")
hl.env("MALLOC_CONF", "")
