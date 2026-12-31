//@ pragma ShellId nakazora
//@ pragma DropExpensiveFonts
//@ pragma DefaultEnv QS_NO_RELOAD_POPUP=1
//@ pragma IconTheme Papirus-Dark
// "threaded" draws at the screen's own rate; "basic" saves ~46 MB of memory but animates at 60 steps a second
//@ pragma Env QSG_RENDER_LOOP=threaded
//@ pragma Env QSG_RHI_BACKEND=opengl
// smaller texture sheets: Qt sizes them to the window, 32 MiB of video memory for a full-screen one
//@ pragma Env QSG_ATLAS_WIDTH=1024
//@ pragma Env QSG_ATLAS_HEIGHT=1024
// flat windows need no depth buffer: 4 to 18 MB less video memory for each large one
//@ pragma Env QSG_NO_DEPTH_BUFFER=1

// The start of the shell: which windows exist, and when. Each folder in modules/ is one of them.
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import qs.services
import "modules"
import "modules/clip"
import "modules/desktop"
import "modules/island"
import "modules/lock"
import "modules/settings"
import "modules/snip"

ShellRoot {
    id: root

    // the dock's window exists only while the dock is on, and a moment longer for its closing animation
    property bool dockAlive: false
    function dockSync(): void {
        if (!Config.ready)
            return;
        if (Config.s.dockMode !== "off")
            root.dockAlive = true;
        else
            dockOff.restart();
    }
    Connections {
        target: Config.s
        function onDockModeChanged() { root.dockSync(); }
    }
    Connections {
        target: Config
        function onReadyChanged() { root.dockSync(); }
    }
    Timer {
        id: dockOff
        interval: Config.animations ? Math.round(Config.s.animSpeed * 1.6) + 80 : 0
        onTriggered: root.dockAlive = Config.s.dockMode !== "off"
    }

    Variants {
        model: Quickshell.screens
        Wallpaper {}
    }
    Variants {
        model: Config.barScreens
        Catcher {}
    }
    Variants {
        model: Config.barScreens
        Island {}
    }
    // the island over a full-screen window (Island.qml)
    Variants {
        model: Config.barScreens
        LazyLoader {
            id: over
            required property ShellScreen modelData
            active: Config.s.hideOnFullscreen && Clients.fullscreenOn(Hyprland.monitors.values.find(m => m.name === modelData.name)?.activeWorkspace?.id)
            Island {
                modelData: over.modelData
                front: true
            }
        }
    }
    Variants {
        model: root.dockAlive ? Config.barScreens : []
        Dock {}
    }
    Variants {
        model: Config.s.screenCorners ? Quickshell.screens : []
        Corners {}
    }
    // the desktop widgets are unloaded while a game is open
    LazyLoader {
        active: Config.ready && !Game.running && !root.widgetsPause && (Config.s.widgetCalendar || Config.s.widgetTodo || Config.s.widgetWeather)
        Widgets { screen: Config.barScreens[0] }
    }
    // A screen that drops out takes the widgets' window with it, and it isn't made again when the screen comes
    // back. So they are unloaded on every screen change and built again once the screens settle.
    property bool widgetsPause: false
    Connections {
        target: Quickshell
        function onScreensChanged() {
            root.widgetsPause = true;
            widgetsBack.restart();
        }
    }
    Timer {
        id: widgetsBack
        interval: 800
        onTriggered: root.widgetsPause = false
    }
    Center {}
    Lock {}
    Snip {}
    Clip {}
    // What a closed panel or window leaves behind is JavaScript memory, which is only freed when more of it is
    // needed. So it is freed a moment after something closed, when nothing moves any more.
    Connections {
        target: Panels
        function onOpenChanged() { root.tidyLater(); }
        function onSettingsAliveChanged() { root.tidyLater(); }
    }
    Connections {
        target: Game
        // the widgets are unloaded
        function onRunningChanged() { root.tidyLater(); }
    }
    readonly property bool showing: Panels.open !== "" || Panels.settingsAlive
    function tidyLater(): void {
        if (root.showing)
            tidy.stop();
        else
            tidy.restart();
    }
    Timer {
        id: tidy
        interval: 1500
        onTriggered: gc()
    }
    // the Settings window stays loaded for its closing animation
    LazyLoader {
        active: Panels.settingsAlive
        SettingsWindow {}
    }
    // `nakazora ipc debug collect` frees unused JavaScript memory now
    IpcHandler {
        target: "debug"
        function collect(): void { gc(); }
    }

    // a singleton is only created when something uses it: naming them here starts their work at once
    Component.onCompleted: [Hypr.openClasses, Theme.raw, Notifs.list, Wallpapers.list, Panels.open, Audio.volume, Idle.screenOff, AwakeAudio.awake, Game.active, Displays.ddc, Reminders.list, Updates.total, Batteries.any, Nakazora.version, SleepLock.wanted]
}
