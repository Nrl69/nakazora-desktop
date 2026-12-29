pragma Singleton
import QtQuick

QtObject {
    readonly property color bg: "#1f2023"
    readonly property color chrome: "#26272b"
    readonly property color line: "#34353a"
    readonly property color sidebar: "#232427"
    readonly property color field: "#1b1c1f"
    readonly property color hover: Qt.rgba(1, 1, 1, 0.07)
    readonly property color press: Qt.rgba(1, 1, 1, 0.12)
    readonly property color text: "#e6e7ea"
    readonly property color textDim: "#9a9ca3"
    readonly property color textFaint: "#6f7178"
    readonly property color accent: "#ffffff"
    readonly property color accentHover: "#d6d7db"
    readonly property color accentText: "#0b0b0d" // text and ticks on the accent
    readonly property color selection: "#45464c"
    readonly property color selectionLine: "#66676e" // also behind selected text: light letters have to stay readable on it
    readonly property color danger: "#ee6a6e"
    readonly property color folderBack: "#c89531"
    readonly property color folderFront: "#e8b14a"
    readonly property color menuBg: "#2b2c31"
    readonly property color dim: Qt.rgba(0, 0, 0, 0.45)
    readonly property int radius: 8
    readonly property string font: "Adwaita Sans"
    readonly property int fontSize: 13
    // Animations: one switch and one speed for the whole app (Browser sets them from the saved settings).
    // ms() turns a base duration into the real one (0 when animations are off).
    property bool animOn: true
    property real animSpeed: 1.25
    // 3725 -> "1:02:05", 205 -> "3:25"
    function formatDuration(sec) {
        const t = Math.round(sec)
        const h = Math.floor(t / 3600), m = Math.floor((t % 3600) / 60), s = t % 60
        const two = n => (n < 10 ? "0" : "") + n
        return h > 0 ? h + ":" + two(m) + ":" + two(s) : m + ":" + two(s)
    }
    function ms(base) { return animOn ? Math.round(base * animSpeed) : 0 }
    // What a drop should do. The compositor, not the app, picks the proposed action on Wayland, so it is not relied on:
    // a source that only allows copying (a browser) gets a copy; otherwise FileOps looks at the Ctrl/Shift keys and
    // the drive (same drive moves, another copies), the way Explorer does.
    function dropModifiers(d) { return (d.supportedActions & Qt.MoveAction) ? 0 : Qt.ControlModifier }
}
