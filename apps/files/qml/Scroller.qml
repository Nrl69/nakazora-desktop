import QtQuick

// A slim scroll bar for a Flickable: shows while scrolling or hovering, drag the thumb to scroll.
Item {
    id: root
    // a Flickable, or anything else with contentY, originY, contentHeight, height and moving (the painted file views)
    required property Item target
    property int topInset: 0
    width: 12
    anchors.right: parent.right
    anchors.top: parent.top
    anchors.bottom: parent.bottom
    anchors.topMargin: topInset
    visible: target.contentHeight > target.height + 1
    opacity: (area.containsMouse || area.pressed || target.moving) ? 1 : 0
    Behavior on opacity { NumberAnimation { duration: Theme.ms(200) } }

    readonly property real trackH: height
    readonly property real range: Math.max(1, target.contentHeight - target.height)
    readonly property real thumbH: Math.max(36, trackH * Math.min(1, target.height / Math.max(1, target.contentHeight)))
    readonly property real thumbY: (trackH - thumbH) * Math.max(0, Math.min(1, (target.contentY - target.originY) / range))

    Rectangle {
        x: 3
        width: 6
        y: root.thumbY
        height: root.thumbH
        radius: 3
        color: area.pressed ? "#8a8c93" : "#5b5d64"
    }
    MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        onPositionChanged: m => { if (pressed) root.drag(m.y) }
        onPressed: m => root.drag(m.y)
    }
    function drag(y) {
        const ratio = Math.max(0, Math.min(1, (y - thumbH / 2) / Math.max(1, trackH - thumbH)))
        target.contentY = target.originY + ratio * (target.contentHeight - target.height)
    }
}
