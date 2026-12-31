pragma ComponentBehavior: Bound
import QtQuick
import Quickshell.Widgets
import qs
import qs.components
import qs.services

// The whole desktop, small: the widgets at the top right and the dock at the bottom.
Preview {
    id: pre
    readonly property bool dockPage: page === "Dock"
    HoverHandler { id: over }

    component Card: Rectangle {
        property bool on
        radius: 8
        color: Theme.island
        opacity: on ? 1 : 0
        scale: on ? 1 : 0.92
        visible: opacity > 0
        Behavior on opacity { Anim { spring: false; ms: 260 } }
        Behavior on scale { Anim { spring: false; ms: 260 } }
    }
    component Line: Rectangle { height: 3; radius: 1.5; color: Qt.alpha(Theme.text, 0.35) }

    Item {
        id: widgets
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: 14
        height: parent.height - 28
        readonly property real cardH: (height - 8) / 2

        Card {
            id: calendar
            on: Config.s.widgetCalendar
            anchors.right: parent.right
            width: 118; height: widgets.cardH
            Line { x: 10; y: 10; width: 40; color: Theme.text }
            Grid {
                x: 10; y: 21
                columns: 7
                columnSpacing: (parent.width - 20 - 7 * 5) / 6
                rowSpacing: Math.max(3, (parent.height - 32 - 5 * 5) / 4)
                Repeater {
                    model: 35
                    Rectangle { required property int index; width: 5; height: 5; radius: 2.5; color: index === 17 ? Theme.primary : Qt.alpha(Theme.text, index < 3 || index > 32 ? 0.12 : 0.35) }
                }
            }
        }
        Card {
            on: Config.s.widgetTodo
            anchors.right: parent.right
            y: calendar.on ? widgets.cardH + 8 : 0
            Behavior on y { Anim { spring: false; ms: 260 } }
            width: 118; height: widgets.cardH
            Column {
                x: 10
                anchors.verticalCenter: parent.verticalCenter
                spacing: 9
                Repeater {
                    model: [62, 48, 70, 40]
                    Row {
                        required property int modelData
                        required property int index
                        spacing: 7
                        Rectangle { width: 8; height: 8; radius: 4; color: index === 0 ? Theme.primary : "transparent"; border.width: 1; border.color: index === 0 ? Theme.primary : Qt.alpha(Theme.text, 0.4) }
                        Line { anchors.verticalCenter: parent.verticalCenter; width: modelData; color: Qt.alpha(Theme.text, index === 0 ? 0.18 : 0.4) }
                    }
                }
            }
        }
        Card {
            on: Config.s.widgetWeather
            anchors.right: parent.right
            anchors.rightMargin: calendar.on || Config.s.widgetTodo ? 126 : 0
            Behavior on anchors.rightMargin { Anim { spring: false; ms: 260 } }
            width: 96; height: widgets.cardH
            Icon { x: 10; y: 9; text: "partly_cloudy_day"; size: 20 }
            Txt { anchors.right: parent.right; anchors.rightMargin: 10; y: 9; text: "21°"; font.pixelSize: 15; font.weight: Font.DemiBold }
            Column {
                x: 10
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 11
                spacing: 7
                Repeater { model: [76, 60, 68]; Line { required property int modelData; width: modelData } }
            }
        }
    }

    // the dock; with auto-hide it goes down after a moment, and the pointer brings it up
    Rectangle {
        id: dock
        readonly property string mode: Config.s.dockMode
        property bool up: true
        readonly property bool shown: mode === "always" || (mode === "autohide" && (up || over.hovered))
        onModeChanged: up = true
        Timer { running: dock.mode === "autohide" && dock.up; interval: 1400; onTriggered: dock.up = false }
        anchors.horizontalCenter: parent.horizontalCenter
        width: apps.width + 20
        height: 46
        radius: 14
        readonly property bool notch: Config.s.barMode === "notch"
        bottomLeftRadius: notch ? 0 : radius
        bottomRightRadius: notch ? 0 : radius
        y: shown ? pre.height - height - (notch ? 0 : 10) : pre.height + 4
        Behavior on y { Anim { spring: false } }
        color: Theme.island
        Row {
            id: apps
            anchors.centerIn: parent
            spacing: 9
            Repeater {
                model: DockApps.apps.slice(0, 7)
                IconImage {
                    required property var modelData
                    implicitSize: 28
                    source: Theme.icon(modelData.icon, "")
                }
            }
        }
    }
}
