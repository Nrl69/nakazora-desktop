pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Every setting of the shell with its default. Saved to
// ~/.local/state/quickshell/by-shell/nakazora/settings.json.
//
// Read and write a setting as Config.s.<name>. To add one: add its property below, use it, and give it a
// control on a page in modules/settings/pages.
Singleton {
    id: root

    readonly property alias s: adapter
    // true once settings.json was read, or found missing. Until then `s` holds the defaults, so anything
    // costly that a setting can switch off waits for this.
    property bool ready: false

    // NAKAZORA_TEST=1: for trying the shell in a nested session. Power actions only show what they would do.
    readonly property bool testMode: Quickshell.env("NAKAZORA_TEST") === "1"

    // Hyprland's settings: `hyprDir` holds the files that come with Nakazora, `configDir` the person's own
    readonly property string hyprDir: Quickshell.env("NAKAZORA_HYPR") || Quickshell.shellPath("../hypr")
    readonly property string configDir: Quickshell.env("NAKAZORA_CONFIG") || Quickshell.env("HOME") + "/.config/nakazora"

    // the screens that get bar and dock: the chosen one, or all while none is chosen or it isn't connected
    readonly property var barScreens: {
        if (!ready)
            return [];
        const chosen = Quickshell.screens.filter(screen => screen.name === s.barScreen);
        return chosen.length ? chosen : Quickshell.screens;
    }
    // with one bar, that bar shows every panel and pop-up, whichever screen is in use
    readonly property bool singleBar: barScreens.length === 1

    // Game mode (services/Game.qml) switches effects off without changing the settings: the shell reads
    // these effective values, the Settings window reads and writes `s`.
    property bool gameActive: false
    readonly property bool gameFx: gameActive && s.gameMode
    readonly property bool animations: s.animations && !(gameFx && s.gameAnimations)
    readonly property bool blur: !(gameFx && s.gameBlur)
    readonly property bool transparency: s.transparency && !(gameFx && s.gameTransparency)

    FileView {
        path: Quickshell.statePath("settings.json")
        watchChanges: true
        onFileChanged: reload()
        // settings changed together are written together: with a write for each, the file was read back in between and
        // undid the ones that weren't in it yet
        onAdapterUpdated: Qt.callLater(writeAdapter)
        onLoaded: root.ready = true
        onLoadFailed: err => {
            if (err === FileViewError.FileNotFound)
                writeAdapter();
            root.ready = true;
        }

        Settings { id: adapter }
    }

    // whether a setting has another value than its default
    property Settings defaults: null
    Component { id: untouched; Settings {} }
    function changed(name: string): bool {
        if (!defaults)
            defaults = untouched.createObject(root);
        return JSON.stringify(s[name]) !== JSON.stringify(defaults[name]);
    }

    component Settings: JsonAdapter {
        // ── look ──
        property string font: "Adwaita Sans"
        property string monoFont: "CaskaydiaCove Nerd Font"
        property bool blackIsland: false       // black panels instead of the theme's surface colour
        property bool transparency: true       // see-through panels with blur behind them
        property real opacity: 0.6             // of the panels while transparency is on
        property real rounding: 20
        property bool screenCorners: false     // 4 extra windows per screen, ~100 MB of memory on NVIDIA
        property bool animations: true
        property int animSpeed: 380            // ms

        // ── colours ──
        property string scheme: "dynamic"      // "dynamic" (from the wallpaper) or a scheme's id: "rosepine/main/dark"
        property string variant: "monochrome"  // how "dynamic" picks its colours, see scripts/palette.py
        property string mode: "dark"           // of "dynamic": dark or light

        // ── wallpaper ──
        property string wallpaperDir: Quickshell.env("HOME") + "/Pictures/Wallpapers"
        property string wallpaper: ""

        // ── top bar ──
        property string barMode: "notch"       // off (only pops out for events), notch (on the edge), island (floating)
        property string barScreen: ""          // the only screen with bar and dock, "" = every screen
        property int barHeight: 34
        property int collapsedWidth: 150       // of the resting bar
        property int barRadius: 8
        property int gap: 11                   // between the floating bar and the screen edge
        property bool showWorkspaces: true
        property string wsStyle: "japanese"    // dots, numbers, japanese
        property bool hideOnFullscreen: true   // bar and dock leave while a window is full screen

        // ── clock and calendar ──
        property bool use24h: true
        property bool showSeconds: false
        property bool leadingZero: true        // 09:05 or 9:05
        property string ampm: "lower"          // 12-hour clock: lower (am), upper (AM), hidden
        property string clockCustom: ""        // a Qt time format that replaces all of the above
        property bool showDate: false
        property string dateFormat: "ddd d MMM"
        property int clockSize: 15
        property int clockWeight: 500
        property string weekStart: "monday"    // monday or sunday
        property bool weekNumbers: false

        // ── desktop widgets ──
        property bool widgetCalendar: true
        property bool widgetTodo: true
        property bool widgetWeather: true

        // ── dock ──
        property string dockMode: "off"        // off, always, autohide (slides up at the bottom edge)
        property var pinned: ["kitty", "starfiles", "nakazora-monitor"]

        // ── launcher ──
        property var defaultApps: ({ terminal: "kitty", browser: "", files: "starfiles", music: "", editor: "" })
        property var launcherPinned: []        // favourites in order (desktop ids)
        property var launcherHidden: ["bssh", "bvnc", "avahi-discover", "qv4l2", "qvidcap", "lstopo", "jconsole-java-openjdk", "jshell-java-openjdk"]
        property var launcherShown: []         // system tools that are shown anyway
        property bool launcherFolders: true    // the search finds folders too (scripts/folder-index.sh)
        property var launcherPlaces: []        // folders searched besides the home folder
        property var launcherSkip: []          // folder names whose contents the search leaves out

        // ── notifications ──
        property bool dnd: false
        property var notifMutedApps: []        // no pop-ups from these; the list still gets them
        property int notifTimeout: 5000        // ms
        property bool notifHistory: true       // the list survives a restart
        property bool snipNotify: true         // "Snip copied" after a screenshot
        property bool hideNowPlayingNotifs: true

        // ── music ──
        property bool hoverMedia: true         // the media card opens when the pointer is on the bar
        property bool musicPeek: true          // a new song shows its card for a moment
        property real musicPeekSecs: 2
        property bool musicLyrics: true        // on the card, when the player sends them
        property bool musicBars: true          // level bars next to the song

        // ── lock screen ──
        property bool lockMedia: true
        property bool lockSystem: true
        property bool lockResources: true
        property bool lockNotifs: true
        property real lockBlur: 0.55

        // ── power (seconds without input, 0 = never) ──
        property int idleLock: 900
        property int idleScreenOff: 900
        property int idleSuspend: 0
        property int brightnessStep: 5         // of the brightness keys, in %
        property int batteryLow: 20            // warn below this %, 0 = never

        // ── game mode: what is switched off while a game is open ──
        property bool gameMode: true
        property bool gameAnimations: true
        property bool gameBlur: true           // blur and shadows
        property bool gameTransparency: true
        property bool gamePower: true          // Performance power profile while playing
        property bool gameDnd: false           // hold notification pop-ups
        property var gameClasses: ["steam_app_[0-9]+", "steam_app_default", "gamescope"]

        // ── system updates ──
        property int updateHours: 12           // between two checks
        property bool updateNotify: true       // notify about important ones
        property var updateWatch: []           // packages whose every update is notified

        // ── other ──
        property bool settingsAdvanced: false  // Settings shows the rarely needed pages too
        property var appOpacity: ({})          // window class -> opacity
    }
}
