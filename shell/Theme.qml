pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland

// Colours of the whole shell: a named scheme (assets/schemes) or colours made from the wallpaper
// (scripts/palette.py). Use the properties below, e.g. Theme.text, never a fixed colour.
Singleton {
    id: root

    property var raw: ({})          // Material colour name -> "rrggbb"
    property var schemes: []        // [{ id, label, mode, colours }]
    readonly property bool light: Config.s.scheme === "dynamic" ? Config.s.mode === "light" : (schemeById(Config.s.scheme)?.mode === "light")

    function col(name: string, fallback: string): color {
        return raw[name] ? "#" + raw[name] : fallback;
    }

    // see-through panels while transparency is on; Hyprland blurs what is behind them (pushBlur)
    readonly property real alpha: Config.transparency ? Config.s.opacity : 1
    // Black island: black (or near white) panels, and containers mixed from the same two colours. They stay solid,
    // so a fainter copy of one, Qt.alpha(Theme.containerHigh, 0.6), is fainter in this look too.
    readonly property color panelBlack: light ? "#fafafa" : "#000000"
    readonly property color panelWhite: light ? "#000000" : "#ffffff"
    readonly property color island: glass(Config.s.blackIsland, alpha)
    function glass(black: bool, opacity: real): color {
        return Qt.alpha(black ? panelBlack : surface, opacity);
    }
    readonly property color surface: col("surface", "#141218")
    readonly property color container: Config.s.blackIsland ? mix(panelBlack, panelWhite, 0.07) : col("surfaceContainer", "#211f26")
    readonly property color containerHigh: raised(Config.s.blackIsland)
    function raised(black: bool): color {
        return black ? mix(panelBlack, panelWhite, 0.12) : col("surfaceContainerHigh", "#2b2930");
    }
    readonly property color text: Config.s.blackIsland ? (light ? "#111111" : "#f2f2f2") : col("onSurface", "#e6e0e9")
    readonly property color subtext: Config.s.blackIsland ? (light ? "#5c5c5c" : "#9a9a9a") : col("onSurfaceVariant", "#cac4d0")
    readonly property color outline: col("outlineVariant", "#49454f")
    // Monochrome's highlight is pure white (black in light mode). A quarter of the surface colour is mixed in,
    // so highlighted things are a soft grey.
    readonly property bool monoVariant: Config.s.scheme === "dynamic" && Config.s.variant === "monochrome"
    function mix(a: color, b: color, t: real): color {
        return Qt.rgba(a.r * (1 - t) + b.r * t, a.g * (1 - t) + b.g * t, a.b * (1 - t) + b.b * t, a.a);
    }
    readonly property color primary: monoVariant ? mix(col("primary", "#a6e3d0"), surface, 0.25) : col("primary", "#a6e3d0")
    // text and icons on primary. (A name like onPrimary can't be used: QML reads Theme.on... as a signal handler.)
    readonly property color primaryText: col("onPrimary", "#003731")
    readonly property color primaryContainer: col("primaryContainer", "#1f4d45")
    readonly property color primaryContainerText: col("onPrimaryContainer", "#c2f0e3")
    readonly property color secondary: col("secondary", "#b1ccc5")
    readonly property color tertiary: col("tertiary", "#acc9e6")
    readonly property color error: col("error", "#ffb4ab")

    // The source of an app's icon. Some .desktop files give a file path instead of an icon name; it must become
    // a file:// URL, or Qt looks for it inside the shell.
    function icon(name: string, fallback: string): string {
        if (!name)
            return fallback ? Quickshell.iconPath(fallback) : "";
        if (name.startsWith("/"))
            return "file://" + name;
        if (name.includes("://"))
            return name;
        return Quickshell.iconPath(name, fallback || "application-x-executable");
    }

    function schemeById(id: string): var {
        return schemes.find(s => s.id === id) ?? null;
    }

    function apply(): void {
        // a saved scheme that isn't there any more: colours from the wallpaper instead, still dark or light
        if (Config.s.scheme !== "dynamic" && schemes.length && !schemeById(Config.s.scheme)) {
            Config.s.mode = Config.s.scheme.endsWith("/light") ? "light" : "dark";
            Config.s.scheme = "dynamic";
        }
        if (Config.s.scheme === "dynamic") {
            if (!Config.s.wallpaper)
                return;
            dynamicProc.command = [Quickshell.shellPath("scripts/palette.py"), Config.s.wallpaper, Config.s.variant, Config.s.mode];
            dynamicProc.running = true;
        } else {
            const s = schemeById(Config.s.scheme);
            if (s)
                raw = s.colours;
        }
    }

    Connections {
        target: Config.s
        function onSchemeChanged() { applyTimer.restart(); }
        function onVariantChanged() { applyTimer.restart(); }
        function onModeChanged() { applyTimer.restart(); }
        function onWallpaperChanged() { applyTimer.restart(); }
    }

    // apps follow dark and light through the settings portal (kept apart from other desktops, see
    // bin/nakazora-session)
    onLightChanged: appsMode.restart()
    Timer {
        id: appsMode
        interval: 500
        running: true
        onTriggered: {
            if (Config.testMode)
                return;
            const set = (key, value) => Quickshell.execDetached(["gsettings", "set", "org.gnome.desktop.interface", key, value]);
            set("color-scheme", root.light ? "prefer-light" : "prefer-dark");
            set("gtk-theme", root.light ? "adw-gtk3" : "adw-gtk3-dark");
            set("icon-theme", root.light ? "Papirus-Light" : "Papirus-Dark");
        }
    }

    // Tabler Icons (components/Icon.qml knows the names)
    FontLoader { id: iconFontLoader; source: Qt.resolvedUrl("assets/fonts/tabler-icons.ttf") }
    readonly property string iconFont: iconFontLoader.name
    // 〇一二三四五六七八九十 for the workspace numbers, so no large Japanese font has to be installed
    FontLoader { id: numeralsLoader; source: Qt.resolvedUrl("assets/fonts/numerals-Medium.otf") }
    FontLoader { source: Qt.resolvedUrl("assets/fonts/numerals-Bold.otf") }
    readonly property string numeralFont: numeralsLoader.name

    // Hyprland blur behind the shell's own layers, only while transparency is on
    function pushBlur(): void {
        const on = Config.transparency && Config.blur;
        const ignore = Math.max(0, Config.s.opacity - 0.05).toFixed(2);
        blurProc.command = ["hyprctl", "eval", `hl.layer_rule({ name = "island-blur", match = { namespace = "^island(-center|-dock|-clip)?$" }, blur = ${on}, ignore_alpha = ${ignore} })`];
        blurProc.running = true;
    }
    Connections {
        target: Config
        function onTransparencyChanged() { root.pushBlur(); }
        function onBlurChanged() { root.pushBlur(); }
    }
    Connections {
        target: Config.s
        function onOpacityChanged() { blurTimer.restart(); }
    }
    Timer { id: blurTimer; interval: 200; onTriggered: root.pushBlur() }
    Process { id: blurProc }
    Component.onCompleted: pushBlur()
    // a Hyprland reload drops rules added at runtime
    Connections {
        target: Hyprland
        function onRawEvent(e) {
            if (e.name === "configreloaded") blurTimer.restart();
        }
    }

    Timer {
        id: applyTimer
        interval: 50
        onTriggered: root.apply()
    }

    Process {
        id: dynamicProc
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    root.raw = JSON.parse(text);
                } catch (e) {
                    console.warn("theme: bad dynamic colours", e);
                }
            }
        }
    }

    Process {
        running: true
        command: [Quickshell.shellPath("scripts/schemes.py")]
        stdout: StdioCollector {
            onStreamFinished: {
                root.schemes = JSON.parse(text);
                root.apply();
            }
        }
    }
}
