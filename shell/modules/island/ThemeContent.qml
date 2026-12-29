pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs
import qs.components
import qs.services

// Theme picker: pick a scheme, or wallpaper colours with a variant (style).
// Two tabs in one panel: Schemes / Variants, plus Dark / Light for wallpaper colours.
Item {
    id: root
    focus: true
    Keys.onEscapePressed: Panels.close()
    property string tab: "schemes"
    property var previews: ({})   // variant -> colours (computed once per wallpaper/mode)
    readonly property bool dynamic: Config.s.scheme === "dynamic"
    readonly property var variants: [
        { id: "tonalspot", label: "Tonal Spot" }, { id: "vibrant", label: "Vibrant" }, { id: "expressive", label: "Expressive" },
        { id: "fidelity", label: "Fidelity" }, { id: "content", label: "Content" }, { id: "fruitsalad", label: "Fruit Salad" },
        { id: "rainbow", label: "Rainbow" }, { id: "neutral", label: "Neutral" }, { id: "monochrome", label: "Monochrome" }
    ]

    Process {
        id: prev
        running: root.tab === "variants" && Config.s.wallpaper !== ""
        command: [Quickshell.shellPath("scripts/palette.py"), Config.s.wallpaper, "all", Config.s.mode]
        stdout: StdioCollector {
            onStreamFinished: {
                try { root.previews = JSON.parse(text); } catch (e) {}
            }
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 16
        spacing: 12

        RowLayout {
            Layout.fillWidth: true
            spacing: 8
            Txt { text: "Theme"; font.pixelSize: 17; font.weight: Font.DemiBold; Layout.fillWidth: true }
            Chip { label: "Schemes"; on: root.tab === "schemes"; onClicked: root.tab = "schemes" }
            Chip { label: "Variants"; on: root.tab === "variants"; onClicked: root.tab = "variants" }
            Rectangle { width: 1; height: 20; color: Theme.containerHigh }
            Chip {
                label: Theme.light ? "Light" : "Dark"
                icon: Theme.light ? "light_mode" : "dark_mode"
                on: true
                opacity: root.dynamic ? 1 : 0.4
                onClicked: if (root.dynamic) Config.s.mode = Theme.light ? "dark" : "light"
            }
        }

        // ── schemes
        GridView {
            id: grid
            visible: root.tab === "schemes"
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            cellWidth: width / 3
            cellHeight: 72
            boundsBehavior: Flickable.StopAtBounds
            // first entry = wallpaper colours. Theme.raw is read in the delegate, not in the model: a new
            // model array on every theme change makes the GridView destroy all tiles and jump to the top
            model: [{ id: "dynamic", label: "Wallpaper" }, ...Theme.schemes]
            delegate: Item {
                id: cell
                required property var modelData
                readonly property bool on: Config.s.scheme === modelData.id
                readonly property var c: (modelData.id === "dynamic" ? Theme.raw : modelData.colours) ?? {}
                width: grid.cellWidth
                height: grid.cellHeight
                Rectangle {
                    anchors.fill: parent
                    anchors.margins: 4
                    radius: 18
                    color: "#" + (cell.c.surfaceContainer ?? cell.c.surface ?? "202020")
                    border.width: cell.on ? 2 : (area.containsMouse ? 1 : 0)
                    border.color: "#" + (cell.c.primary ?? "ffffff")
                    Column {
                        anchors.centerIn: parent
                        spacing: 6
                        Row {
                            anchors.horizontalCenter: parent.horizontalCenter
                            spacing: 3
                            Icon { visible: cell.modelData.id === "dynamic"; text: "wallpaper"; size: 12; color: "#" + (cell.c.primary ?? "ffffff") }
                            Repeater {
                                model: ["primary", "secondary", "tertiary"]
                                Rectangle {
                                    required property string modelData
                                    width: modelData === "primary" ? 22 : 10
                                    height: 6
                                    radius: 3
                                    color: "#" + (cell.c[modelData] ?? "888888")
                                }
                            }
                        }
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: cell.modelData.label
                            font.family: Config.s.font
                            font.pixelSize: 12
                            color: "#" + (cell.c.onSurface ?? "ffffff")
                        }
                    }
                    MouseArea {
                        id: area
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Config.s.scheme = cell.modelData.id
                    }
                }
            }
        }

        // ── variants (styles of wallpaper colours)
        ColumnLayout {
            visible: root.tab === "variants"
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 8
            Txt {
                Layout.fillWidth: true
                text: root.dynamic ? "Style of the colours taken from your wallpaper." : "Variants apply to wallpaper colours — picking one switches to them."
                color: Theme.subtext
                font.pixelSize: 12
                wrapMode: Text.WordWrap
            }
            GridLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                columns: 3
                rowSpacing: 8
                columnSpacing: 8
                Repeater {
                    model: root.variants
                    Rectangle {
                        id: vc
                        required property var modelData
                        readonly property var c: root.previews[modelData.id] ?? null
                        readonly property bool on: root.dynamic && Config.s.variant === modelData.id
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        radius: 18
                        color: vc.c ? "#" + vc.c.surfaceContainer : Theme.container
                        border.width: vc.on ? 2 : (va.containsMouse ? 1 : 0)
                        border.color: vc.c ? "#" + vc.c.primary : Theme.primary
                        Behavior on color { CAnim {} }
                        Column {
                            anchors.centerIn: parent
                            spacing: 6
                            Row {
                                anchors.horizontalCenter: parent.horizontalCenter
                                spacing: 3
                                Repeater {
                                    model: ["primary", "secondary", "tertiary"]
                                    Rectangle {
                                        required property string modelData
                                        width: modelData === "primary" ? 22 : 10
                                        height: 6
                                        radius: 3
                                        color: vc.c ? "#" + vc.c[modelData] : Theme.containerHigh
                                        Behavior on color { CAnim {} }
                                    }
                                }
                            }
                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: vc.modelData.label
                                font.family: Config.s.font
                                font.pixelSize: 12
                                color: vc.c ? "#" + vc.c.onSurface : Theme.text
                                Behavior on color { CAnim {} }
                            }
                        }
                        MouseArea {
                            id: va
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: { Config.s.variant = vc.modelData.id; Config.s.scheme = "dynamic"; }
                        }
                    }
                }
            }
        }
    }

    component Chip: Rectangle {
        id: chip
        property string label
        property string icon
        property bool on
        signal clicked()
        implicitWidth: row.implicitWidth + 26
        implicitHeight: 32
        radius: 16
        color: on ? Theme.primary : Theme.containerHigh
        Behavior on color { CAnim {} }
        Row {
            id: row
            anchors.centerIn: parent
            spacing: 5
            Icon { visible: chip.icon !== ""; text: chip.icon; size: 15; fill: 1; color: chip.on ? Theme.primaryText : Theme.text; anchors.verticalCenter: parent.verticalCenter }
            Txt { text: chip.label; font.pixelSize: 12; font.weight: Font.DemiBold; color: chip.on ? Theme.primaryText : Theme.text; anchors.verticalCenter: parent.verticalCenter }
        }
        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: chip.clicked() }
    }
}
