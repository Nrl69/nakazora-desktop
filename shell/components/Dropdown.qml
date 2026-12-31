pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Widgets
import qs
import qs.components.settings

// Dropdown: a field showing the current choice; click opens a list in a real popup window
// (so it is never clipped by the settings page). Options: [{ value, label, icon? }].
Rectangle {
    id: root
    property var options: []
    property var current
    property string placeholder: "Choose…"
    signal picked(var value)

    readonly property var cur: options.find(o => o.value === current) ?? null
    implicitWidth: 260
    implicitHeight: SLook.control
    radius: SLook.radius
    color: area.containsMouse || pop.visible ? SLook.hover : SLook.field
    border.width: pop.visible ? 1 : 0
    border.color: Theme.primary
    Behavior on color { CAnim {} }

    Row {
        anchors.left: parent.left
        anchors.leftMargin: 10
        anchors.verticalCenter: parent.verticalCenter
        spacing: 8
        IconImage {
            visible: !!root.cur?.icon
            anchors.verticalCenter: parent.verticalCenter
            implicitSize: 20
            source: root.cur?.icon ? Theme.icon(root.cur.icon, "application-x-executable") : ""
        }
        Txt {
            anchors.verticalCenter: parent.verticalCenter
            width: root.width - 64
            text: root.cur?.label ?? root.placeholder
            color: root.cur ? Theme.text : Theme.subtext
        }
    }
    Icon {
        anchors.right: parent.right
        anchors.rightMargin: 10
        anchors.verticalCenter: parent.verticalCenter
        text: "expand_more"
        size: 18
        color: Theme.subtext
        rotation: pop.visible ? 180 : 0
        Behavior on rotation { Anim { spring: false; ms: 200 } }
    }
    MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: pop.visible = !pop.visible
    }

    PopupWindow {
        id: pop
        anchor.item: root
        anchor.rect.y: root.height + 4
        anchor.rect.height: 1
        anchor.edges: Edges.Top | Edges.Left
        anchor.gravity: Edges.Bottom | Edges.Right
        grabFocus: true
        implicitWidth: root.width
        implicitHeight: Math.min(300, list.contentHeight + 12)
        color: "transparent"

        Rectangle {
            anchors.fill: parent
            radius: SLook.cardRadius
            color: Theme.light ? "#f4f4f4" : "#141414"
            border.width: 1
            border.color: Theme.containerHigh
            ListView {
                id: list
                anchors.fill: parent
                anchors.margins: 6
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                model: root.options
                spacing: 2
                delegate: Rectangle {
                    id: opt
                    required property var modelData
                    readonly property bool on: modelData.value === root.current
                    width: ListView.view.width
                    height: 32
                    radius: SLook.radius
                    color: on ? Theme.primary : (om.containsMouse ? Theme.containerHigh : "transparent")
                    Row {
                        anchors.left: parent.left
                        anchors.leftMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 8
                        IconImage {
                            visible: !!opt.modelData.icon
                            anchors.verticalCenter: parent.verticalCenter
                            implicitSize: 18
                            source: opt.modelData.icon ? Theme.icon(opt.modelData.icon, "application-x-executable") : ""
                        }
                        Txt {
                            anchors.verticalCenter: parent.verticalCenter
                            width: opt.width - 44
                            text: opt.modelData.label
                            color: opt.on ? Theme.primaryText : Theme.text
                        }
                    }
                    MouseArea {
                        id: om
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: { root.picked(opt.modelData.value); pop.visible = false; }
                    }
                }
            }
        }
    }
}
