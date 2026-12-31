pragma ComponentBehavior: Bound
import QtQuick
import qs
import qs.components
import qs.services

// Two windows under the bar, in their real size: gaps, borders, corners and how see-through they are.
Preview {
    id: pre
    function num(key: string): real {
        // a gap comes as a number, or as its four sides: "5 5 5 5"
        return parseFloat(String(HyprConf.value(key))) || 0;
    }
    // the first colour of a border: "rgba(rrggbbaa) ... 45deg" or "0xaarrggbb"
    function edge(key: string): color {
        const m = String(HyprConf.value(key)).match(/rgba?\(([0-9a-fA-F]{6})([0-9a-fA-F]{2})?\)|0x([0-9a-fA-F]{8})/);
        return m ? "#" + (m[3] ?? (m[2] ?? "ff") + m[1]) : "transparent";
    }
    readonly property real inner: num("general:gaps_in")
    readonly property real outer: num("general:gaps_out")
    // the space the bar keeps free above the windows
    readonly property real under: Config.s.barMode === "off" ? 0 : Config.s.barHeight + (Config.s.barMode === "island" ? 2 * Config.s.gap : 0)

    component Window: Rectangle {
        property string name
        property bool used
        y: pre.under + pre.outer
        width: (pre.width - 2 * pre.outer - 2 * pre.inner) / 2
        height: 400
        radius: pre.num("decoration:rounding")
        color: Theme.surface
        opacity: Math.max(0.1, pre.num(used ? "decoration:active_opacity" : "decoration:inactive_opacity"))
        border.width: pre.num("general:border_size")
        border.color: pre.edge(used ? "general:col.active_border" : "general:col.inactive_border")
        Behavior on x { Anim { spring: false } }
        Behavior on y { Anim { spring: false } }
        Behavior on radius { Anim { spring: false } }
        Txt { x: 16 + parent.border.width; y: 14 + parent.border.width; text: parent.name; font.pixelSize: 12; color: Theme.subtext }
    }
    Window { name: "Window in use"; used: true; x: pre.outer }
    Window { name: "Other window"; x: pre.outer + width + 2 * pre.inner }
    MiniIsland {}
}
