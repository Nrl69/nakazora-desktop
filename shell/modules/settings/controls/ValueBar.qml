import QtQuick
import qs
import qs.components
import qs.services

Rectangle {
    id: bar
    property real frac
    signal changedTo(real f)
    height: 6; radius: 3
    color: Theme.containerHigh
    Rectangle { width: parent.width * Math.max(0, Math.min(1, bar.frac)); height: parent.height; radius: 3; color: Theme.primary }
    Rectangle { x: parent.width * Math.max(0, Math.min(1, bar.frac)) - 9; y: -6; width: 18; height: 18; radius: 9; color: Theme.primary }
    MouseArea {
        anchors.fill: parent; anchors.margins: -10
        cursorShape: Qt.PointingHandCursor
        function upd(mx) { bar.changedTo(Math.max(0, Math.min(1, (mx - 10) / bar.width))); }
        onPressed: m => upd(m.x)
        onPositionChanged: m => { if (pressed) upd(m.x); }
    }
}
