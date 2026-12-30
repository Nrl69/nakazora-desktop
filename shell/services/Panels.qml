pragma Singleton
import QtQuick
import qs
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Services.Polkit

// Which island state is showing. One panel at a time, like the video.
Singleton {
    id: root

    property string open: ""        // "", control, power, theme, wallpaper, launcher, …
    signal clicked()                // the island or the dock was clicked
    property string osd: ""         // "", volume, brightness
    property bool osdHold: false    // the pointer is on the pop-up: keep it open
    property int trayMenuH: 0       // height of the tray menu open in the island (modules/island/TrayContent.qml)
    // a panel that resizes itself (tray menus) can shrink away from under the pointer; for a moment that
    // doesn't count as the pointer leaving it
    property bool holdOpen: false
    function hold(): void {
        holdOpen = true;
        holdTimer.restart();
    }
    Timer { id: holdTimer; interval: 700; onTriggered: root.holdOpen = false }
    property bool locked: false
    // Super+Shift+S: the snipping tool (modules/snip/Snip.qml) opens, or closes if it's open
    signal snipRequested()
    // Super+V: the clipboard history card (modules/clip/Clip.qml)
    signal clipRequested()
    property bool peek: false
    property bool settings: false
    // the Settings window exists while open and while its closing animation runs (it clears this at the end)
    property bool settingsAlive: false
    onSettingsChanged: if (settings) settingsAlive = true
    property int settingsPage: 0
    // open Settings on a page by its name (the Settings window finds it): openSettings("Updates")
    property string settingsLabel: ""
    function openSettings(label: string): void {
        settingsLabel = label;
        settings = true;
    }
    property bool typing: false
    property bool caffeine: false    // "Keep awake": blocks idle/screen-off while on     // a text field in the island is being edited
    onOpenChanged: {
        typing = false;
    }
    // on-screen rectangles of the island and dock per screen, so the click catcher can leave them clickable
    property var rects: ({})
    function setRect(kind: string, screenName: string, r: rect): void {
        const all = Object.assign({}, rects);
        all[kind + ":" + screenName] = r;
        rects = all;
    }

    // a window getting focus (clicked, launched, switched to) also closes the open panel
    Connections {
        target: Hyprland
        property real fullscreenAt: 0
        function onRawEvent(e) {
            // an open panel moves to the other island when full screen starts or ends (Island.qml), and the app
            // has the focus for a moment in between
            if (e.name === "fullscreen")
                fullscreenAt = Date.now();
            // only a real window (an address): focus moving to "no window" (e.g. to the island itself when it
            // takes the keyboard) also sends this event with empty data, and closed panels right as they opened
            if (e.name === "activewindowv2" && Date.now() - fullscreenAt > 600 && e.data && e.data !== "," && root.open !== "" && root.open !== "launcher" && root.open !== "power")
                root.close();
        }
    }
    readonly property alias polkit: agent

    function toggle(name: string): void {
        open = open === name ? "" : name;
    }
    function close(): void {
        open = "";
    }
    function showOsd(kind: string): void {
        osd = kind;
        if (!osdHold)
            osdTimer.restart();
    }
    onOsdHoldChanged: {
        if (osdHold)
            osdTimer.stop();
        else if (osd !== "")
            osdTimer.restart();
    }

    // power actions; in test mode they only show a notification
    function power(action: string): void {
        close();
        const cmds = {
            lock: null,
            suspend: ["systemctl", "suspend"],
            // hyprshutdown closes the apps properly first
            logout: ["sh", "-c", "command -v hyprshutdown >/dev/null && exec hyprshutdown --vt 1 || hyprctl dispatch 'hl.dsp.exit()'"],
            reboot: ["systemctl", "reboot"],
            poweroff: ["systemctl", "poweroff"]
        };
        if (action === "lock") {
            locked = true;
            return;
        }
        if (Config.testMode) {
            root.say("Power: " + action, "Test mode: would run " + cmds[action].join(" "));
            return;
        }
        Quickshell.execDetached(cmds[action]);
    }

    function showPeek(): void {
        peek = true;
        peekTimer.restart();
    }

    // the music card for a moment on a new song (services/Media.qml musicPeek, shown by Island.qml); it
    // stays while the pointer is on it and closes shortly after the pointer leaves
    property bool musicPeek: false
    property bool musicHover: false
    function showMusic(): void {
        musicPeek = true;
        musicTimer.interval = Math.max(500, Config.s.musicPeekSecs * 1000);
        musicTimer.restart();
    }
    onMusicHoverChanged: {
        if (musicPeek && !musicHover && !musicTimer.running) {
            musicTimer.interval = 400;
            musicTimer.restart();
        }
    }
    Timer {
        id: musicTimer
        onTriggered: if (!root.musicHover) root.musicPeek = false
    }
    Timer {
        id: peekTimer
        interval: 4000
        onTriggered: root.peek = false
    }

    function say(title: string, text: string): void {
        Notifs.push({ appName: "Nakazora", appIcon: "", summary: title, body: text, image: "", n: null });
    }

    // start one of the default apps chosen in Settings → Launcher
    function launchDefault(kind: string): void {
        const id = Config.s.defaultApps?.[kind];
        const e = id ? DesktopEntries.byId(id) : null;
        if (!e) {
            // without a choice of its own the system's default browser is used
            if (kind === "browser")
                Quickshell.execDetached([Quickshell.shellPath("../bin/nakazora"), "browser"]);
            else
                root.say("No default " + kind + " app", "Pick one in Settings → Launcher.");
            return;
        }
        Launcher.start(e);
    }

    Timer {
        id: osdTimer
        interval: 1500
        onTriggered: root.osd = ""
    }

    Connections {
        target: Audio
        function onChanged() { root.showOsd("volume"); }
    }

    PolkitAgent {
        id: agent
    }

    IpcHandler {
        target: "island"
        function toggle(name: string): void { root.toggle(name); }
        function close(): void { root.close(); }
        function state(): string { return root.open + "|" + root.osd; }
        function lock(): void { root.locked = true; }
        function snip(): void { root.snipRequested(); }
        function osd(kind: string): void { root.showOsd(kind); }
        function peek(): void { root.showPeek(); }
        function settings(): void { root.settings = !root.settings; }
        function settingsPage(page: int): void { root.settingsPage = page; root.settings = true; }
        function brightness(dir: string): void { Displays.step(dir === "down" ? -1 : 1); }
        function keepAwake(on: bool): void { root.caffeine = on; }
        function fullscreen(): string { return JSON.stringify({ workspaces: Clients.fullscreenWs, active: Hyprland.focusedMonitor?.activeWorkspace?.id ?? null }); }
    }

    component Shortcut: GlobalShortcut {
        appid: "island"
    }
    // tap Super: the keybind fires on key RELEASE (so Super+key combos don't open it), and Hyprland reports
    // a release bind as "released"
    Shortcut { name: "launcher"; description: "App launcher"; onReleased: root.toggle("launcher") }
    Shortcut { name: "control"; description: "Control center"; onPressed: root.toggle("control") }
    Shortcut { name: "power"; description: "Power menu"; onPressed: root.toggle("power") }
    Shortcut { name: "theme"; description: "Theme picker"; onPressed: root.toggle("theme") }
    Shortcut { name: "wallpaper"; description: "Wallpaper picker"; onPressed: root.toggle("wallpaper") }
    Shortcut { name: "media"; description: "Show now playing"; onPressed: root.showPeek() }
    Shortcut { name: "player"; description: "Media centre"; onPressed: root.toggle("player") }
    Shortcut { name: "clearNotifs"; description: "Clear notifications"; onPressed: Notifs.clear() }
    Shortcut { name: "mediaToggle"; description: "Play/pause"; onPressed: Media.active?.togglePlaying() }
    Shortcut { name: "mediaNext"; description: "Next track"; onPressed: Media.active?.next() }
    Shortcut { name: "mediaPrev"; description: "Previous track"; onPressed: Media.active?.previous() }
    Shortcut { name: "mediaStop"; description: "Stop playback"; onPressed: Media.active?.stop() }
    Shortcut { name: "brightnessUp"; description: "Brightness up (focused monitor)"; onPressed: Displays.step(1) }
    Shortcut { name: "brightnessDown"; description: "Brightness down (focused monitor)"; onPressed: Displays.step(-1) }
    Shortcut { name: "terminal"; description: "Default terminal"; onPressed: root.launchDefault("terminal") }
    Shortcut { name: "browser"; description: "Default browser"; onPressed: root.launchDefault("browser") }
    Shortcut { name: "files"; description: "Default file manager"; onPressed: root.launchDefault("files") }
    Shortcut { name: "music"; description: "Default music app"; onPressed: root.launchDefault("music") }
    Shortcut { name: "editor"; description: "Default editor"; onPressed: root.launchDefault("editor") }
    Shortcut { name: "settings"; description: "Settings"; onPressed: root.settings = !root.settings }
    Shortcut { name: "lock"; description: "Lock screen"; onPressed: root.locked = true }
    Shortcut { name: "snip"; description: "Snipping tool"; onPressed: root.snipRequested() }
    Shortcut { name: "clipboard"; description: "Clipboard history"; onPressed: root.clipRequested() }
}
