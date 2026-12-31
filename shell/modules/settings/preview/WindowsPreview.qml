pragma ComponentBehavior: Bound
import QtQuick
import qs
import qs.components
import qs.services

// Two windows under the bar, in their real size: gaps, borders and corners. The Appearance page also shows a panel.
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
    readonly property real under: Config.s.barMode === "off" ? 0 : Config.s.barHeight + (Config.s.barMode === "island" ? Config.s.gap : 0)

    component Window: Rectangle {
        property string name
        property bool used
        y: pre.under + pre.outer
        width: (pre.width - 2 * pre.outer - 2 * pre.inner) / 2
        height: 400
        radius: pre.num("decoration:rounding")
        color: Theme.surface
        border.width: pre.num("general:border_size")
        border.color: pre.edge(used ? "general:col.active_border" : "general:col.inactive_border")
        Behavior on x { Anim { spring: false } }
        Behavior on y { Anim { spring: false } }
        Behavior on radius { Anim { spring: false } }
        // at the outer side: the panel covers the middle
        Txt {
            x: parent.used ? 16 + parent.border.width : parent.width - width - 16 - parent.border.width
            y: 14 + parent.border.width
            text: parent.name
            font.pixelSize: 12
            color: Theme.subtext
        }
    }
    Window { name: "Window in use"; used: true; x: pre.outer }
    Window { name: "Other window"; x: pre.outer + width + 2 * pre.inner }
    MiniIsland {
        open: pre.page === "Appearance"
        card: Qt.size(300, 124)
        Column {
            anchors.centerIn: parent
            spacing: 18
            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: 14
                Repeater {
                    model: ["wifi", "bluetooth", "dark_mode"]
                    Rectangle {
                        id: button
                        required property string modelData
                        required property int index
                        width: 44; height: 44; radius: 22
                        color: index === 0 ? Theme.primary : Theme.containerHigh
                        Icon { anchors.centerIn: parent; text: button.modelData; size: 20; color: button.index === 0 ? Theme.primaryText : Theme.text }
                    }
                }
            }
            Rectangle {
                width: 236; height: 6; radius: 3
                color: Theme.containerHigh
                Rectangle { width: 150; height: 6; radius: 3; color: Theme.primary }
            }
        }
    }
}
