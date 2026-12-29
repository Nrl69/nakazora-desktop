import QtQuick
import QtQuick.Layouts
import qs
import qs.components
import qs.components.settings
import "rules.js" as Rules

// One rule in the list: summary, move up/down, enable, edit, delete. Clicking the text edits it.
// Used by WindowRulesPage.qml.
// Adapted from HyprMod (GPL-3.0).
Item {
    id: rr
    required property var modelData
    required property int index
    required property int count          // number of rules in the list
    signal editRequested()
    signal moveRequested(int delta)
    signal enableRequested(bool on)
    signal removeRequested()
    readonly property bool off: modelData.enabled === false
    Layout.fillWidth: true
    implicitHeight: sr.implicitHeight

    Rectangle {
        anchors.fill: parent
        anchors.margins: 2
        radius: 18
        color: hov.containsMouse ? Qt.alpha(Theme.containerHigh, 0.5) : "transparent"
        Behavior on color { CAnim {} }
    }
    MouseArea {
        id: hov
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: rr.editRequested()
    }
    SRow {
        id: sr
        width: parent.width
        label: Rules.summary(rr.modelData)
        sub: Rules.ruleSub(rr.modelData)
        opacity: rr.off ? 0.6 : 1
        Row {
            spacing: 2
            IconButton {
                anchors.verticalCenter: parent.verticalCenter
                icon: "arrow_upward"; size: 30; iconSize: 17
                enabled: rr.index > 0
                opacity: enabled ? 1 : 0.3
                onClicked: rr.moveRequested(-1)
            }
            IconButton {
                anchors.verticalCenter: parent.verticalCenter
                icon: "arrow_downward"; size: 30; iconSize: 17
                enabled: rr.index < rr.count - 1
                opacity: enabled ? 1 : 0.3
                onClicked: rr.moveRequested(1)
            }
            Item { width: 8; height: 1 }
            SSwitch { anchors.verticalCenter: parent.verticalCenter; on: !rr.off; onToggled: rr.enableRequested(rr.off) }
            Item { width: 8; height: 1 }
            IconButton { anchors.verticalCenter: parent.verticalCenter; icon: "edit"; size: 30; iconSize: 17; onClicked: rr.editRequested() }
            IconButton { anchors.verticalCenter: parent.verticalCenter; icon: "delete"; size: 30; iconSize: 17; onClicked: rr.removeRequested() }
        }
    }
}
