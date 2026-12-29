pragma Singleton
import QtQuick

// Colours and sizes of the Windows 11 look (dark and light). Hex values are taken to match WinUI's dark/light
// palettes as closely as known; Task Manager's own exact values are not published.
QtObject {
    id: theme
    // "system", "dark" or "light"; system follows the desktop's colour scheme
    property string mode: "system"
    readonly property bool dark: mode === "dark" || (mode === "system" && Qt.styleHints.colorScheme !== Qt.ColorScheme.Light)

    readonly property color bg: dark ? "#202020" : "#f3f3f3"
    readonly property color layer: dark ? "#272727" : "#f9f9f9"
    readonly property color layerBorder: dark ? "#1c1c1c" : "#e5e5e5"
    readonly property color card: dark ? "#2b2b2b" : "#ffffff"
    readonly property color cardBorder: dark ? "#1d1d1d" : "#e5e5e5"
    readonly property color text: dark ? "#ffffff" : "#1b1b1b"
    readonly property color text2: dark ? "#c8c8c8" : "#5d5d5d"
    readonly property color text3: dark ? "#9a9a9a" : "#8a8a8a"
    readonly property color disabledText: dark ? "#6e6e6e" : "#a0a0a0"
    readonly property color accent: dark ? "#ffffff" : "#1b1b1b"
    readonly property color accentStrong: dark ? "#5c5c62" : "#b9b9bf"
    readonly property color accentText: dark ? "#0b0b0d" : "#ffffff"
    readonly property color hover: dark ? Qt.rgba(1, 1, 1, 0.06) : Qt.rgba(0, 0, 0, 0.04)
    readonly property color pressed: dark ? Qt.rgba(1, 1, 1, 0.04) : Qt.rgba(0, 0, 0, 0.03)
    readonly property color selected: dark ? Qt.rgba(1, 1, 1, 0.09) : Qt.rgba(0, 0, 0, 0.06)
    readonly property color divider: dark ? Qt.rgba(1, 1, 1, 0.08) : Qt.rgba(0, 0, 0, 0.08)
    readonly property color inputBg: dark ? Qt.rgba(1, 1, 1, 0.06) : Qt.rgba(1, 1, 1, 0.7)
    readonly property color inputBorder: dark ? Qt.rgba(1, 1, 1, 0.09) : Qt.rgba(0, 0, 0, 0.1)
    readonly property color menuBg: dark ? "#2c2c2c" : "#f9f9f9"
    readonly property color menuBorder: dark ? "#3d3d3d" : "#dcdcdc"
    readonly property color danger: dark ? "#ff99a4" : "#c42b1c"
    readonly property color leaf: dark ? "#6ccb5f" : "#0f7b0f"

    // heat map: a neutral grey laid over the row at growing strength (level 0 = faint, 5 = strong)
    readonly property var heatAlpha: dark ? [0.10, 0.17, 0.26, 0.38, 0.52, 0.68] : [0.06, 0.12, 0.20, 0.30, 0.42, 0.56]
    readonly property color heatBase: "#8c8c92"
    function heat(level) {
        return Qt.rgba(heatBase.r, heatBase.g, heatBase.b, heatAlpha[Math.max(0, Math.min(5, level))])
    }

    // graph colours per resource
    readonly property color cpuColor: dark ? "#4cc2ff" : "#117dbb"
    readonly property color memColor: dark ? "#c387f5" : "#8b12ae"
    readonly property color diskColor: dark ? "#74c95f" : "#4da60c"
    readonly property color netColor: dark ? "#e8a75a" : "#a74f01"
    readonly property color gpuColor: dark ? "#4cc2ff" : "#117dbb"

    readonly property string font: "Selawik"
    readonly property int fontSize: 14
    readonly property int smallSize: 12
    readonly property int titleSize: 20
    readonly property int rowHeight: 32
    readonly property int navWidth: 48
    readonly property int navWideWidth: 228

    function icon(name, color) {
        return "image://icon/fluent/" + name + "?" + String(color).replace("#", "")
    }
}
