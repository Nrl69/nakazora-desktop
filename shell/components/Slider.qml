import QtQuick
import qs

// Pill slider: filled part in the accent colour, icon inside.
Rectangle {
    id: root
    property real value: 0          // 0..1
    property string icon
    signal moved(real v)

    implicitHeight: 44
    radius: height / 2
    color: Theme.containerHigh
    clip: true

    Rectangle {
        width: Math.max(parent.height, parent.width * Math.min(1, root.value))
        height: parent.height
        radius: parent.radius
        color: Theme.primary
        Behavior on width { enabled: !drag.pressed; Anim { spring: false; ms: 200 } }
    }
    Icon {
        x: (parent.height - width) / 2
        anchors.verticalCenter: parent.verticalCenter
        text: root.icon
        color: Theme.primaryText
        size: 20
        fill: 1
    }
    MouseArea {
        id: drag
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        function upd(mx) { root.moved(Math.max(0, Math.min(1, mx / width))); }
        onPressed: m => upd(m.x)
        onPositionChanged: m => { if (pressed) upd(m.x); }
        onWheel: w => root.moved(Math.max(0, Math.min(1, root.value + (w.angleDelta.y > 0 ? 0.05 : -0.05))))
    }
}
