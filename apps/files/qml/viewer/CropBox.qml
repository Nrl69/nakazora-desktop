import QtQuick

// The crop box over the picture. It covers exactly the picture as it is shown; `Editor.crop` is in the picture's own
// pixels. The sides and corners can be dragged, and the box as a whole; a wide margin around them makes them easy to grab.
Item {
    id: box
    required property color accent
    required property string font
    readonly property real sx: Editor.pictureSize.width > 0 ? width / Editor.pictureSize.width : 1
    readonly property real sy: Editor.pictureSize.height > 0 ? height / Editor.pictureSize.height : 1
    // on whole screen pixels, or a line shows where the shades meet
    readonly property int bx: Math.round(Editor.crop.x * sx)
    readonly property int by: Math.round(Editor.crop.y * sy)
    readonly property rect r: Qt.rect(bx, by, Math.round((Editor.crop.x + Editor.crop.width) * sx) - bx, Math.round((Editor.crop.y + Editor.crop.height) * sy) - by)
    readonly property bool dragging: mouse.pressed && mouse.side !== null

    component Shade: Rectangle { color: Qt.rgba(0.04, 0.04, 0.05, 0.66) }
    Shade { width: box.width; height: box.r.y }
    Shade { y: box.r.y + box.r.height; width: box.width; height: box.height - y }
    Shade { y: box.r.y; width: box.r.x; height: box.r.height }
    Shade { x: box.r.x + box.r.width; y: box.r.y; width: box.width - x; height: box.r.height }

    Item {
        x: box.r.x; y: box.r.y
        width: box.r.width; height: box.r.height
        Rectangle { anchors.fill: parent; color: "transparent"; border.width: 1; border.color: Qt.rgba(1, 1, 1, 0.85) }
        // thirds, while it is being moved
        Repeater {
            model: box.dragging ? 2 : 0
            Item {
                required property int index
                anchors.fill: parent
                Rectangle { x: Math.round(parent.width * (parent.index + 1) / 3); width: 1; height: parent.height; color: Qt.rgba(1, 1, 1, 0.35) }
                Rectangle { y: Math.round(parent.height * (parent.index + 1) / 3); height: 1; width: parent.width; color: Qt.rgba(1, 1, 1, 0.35) }
            }
        }
        // corners and the middles of the sides
        Repeater {
            model: [[-1, -1], [1, -1], [-1, 1], [1, 1], [0, -1], [0, 1], [-1, 0], [1, 0]]
            Item {
                id: grip
                required property var modelData
                readonly property int gx: modelData[0]
                readonly property int gy: modelData[1]
                readonly property bool lit: mouse.side !== null && mouse.side[0] === gx && mouse.side[1] === gy
                readonly property color tone: lit ? box.accent : "white"
                visible: gx !== 0 && gy !== 0 || (gx === 0 ? parent.width : parent.height) > 90
                x: gx < 0 ? -2 : gx > 0 ? parent.width - width + 2 : (parent.width - width) / 2
                y: gy < 0 ? -2 : gy > 0 ? parent.height - height + 2 : (parent.height - height) / 2
                width: gx === 0 ? 26 : gy === 0 ? 4 : 20
                height: gy === 0 ? 26 : gx === 0 ? 4 : 20
                Rectangle { visible: grip.gx === 0 || grip.gy === 0; anchors.fill: parent; radius: 2; color: grip.tone }
                Rectangle { visible: grip.gx !== 0 && grip.gy !== 0; width: parent.width; height: 4; radius: 2; y: grip.gy < 0 ? 0 : parent.height - 4; color: grip.tone }
                Rectangle { visible: grip.gx !== 0 && grip.gy !== 0; height: parent.height; width: 4; radius: 2; x: grip.gx < 0 ? 0 : parent.width - 4; color: grip.tone }
            }
        }
        Rectangle {
            visible: box.dragging
            anchors.horizontalCenter: parent.horizontalCenter
            y: Math.max(8, parent.height - height - 10)
            width: sizeText.implicitWidth + 16; height: 24; radius: 6
            color: Qt.rgba(0.05, 0.05, 0.06, 0.8)
            Text {
                id: sizeText
                anchors.centerIn: parent
                text: Editor.crop.width + " × " + Editor.crop.height
                color: "#e6e7ea"; font.family: box.font; font.pixelSize: 12
            }
        }
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        anchors.margins: -16
        hoverEnabled: true
        property var side: null // [x, y]: which side or corner; [0, 0] the whole box
        property point grab     // from the pointer to what it holds, so nothing jumps when it is taken
        function at(mx, my) {
            const px = mx - 16, py = my - 16, b = box.r, near = 16
            if (px < b.x - near || px > b.x + b.width + near || py < b.y - near || py > b.y + b.height + near) return null
            const reachX = Math.min(near, b.width / 4 + 4), reachY = Math.min(near, b.height / 4 + 4)
            const gx = px < b.x + reachX ? -1 : px > b.x + b.width - reachX ? 1 : 0
            const gy = py < b.y + reachY ? -1 : py > b.y + b.height - reachY ? 1 : 0
            return gx === 0 && gy === 0 && !Editor.cropped ? null : [gx, gy]
        }
        cursorShape: {
            const s = side
            if (s === null) return Qt.ArrowCursor
            if (s[0] === 0 && s[1] === 0) return pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
            return s[0] === 0 ? Qt.SizeVerCursor : s[1] === 0 ? Qt.SizeHorCursor : s[0] === s[1] ? Qt.SizeFDiagCursor : Qt.SizeBDiagCursor
        }
        onExited: if (!pressed) side = null
        onPressed: m => {
            side = at(m.x, m.y)
            if (side === null) return
            const b = box.r
            grab = Qt.point((side[0] > 0 ? b.x + b.width : b.x) - (m.x - 16), (side[1] > 0 ? b.y + b.height : b.y) - (m.y - 16))
            Editor.begin()
        }
        onPositionChanged: m => {
            if (!pressed) { side = at(m.x, m.y); return }
            if (side !== null) Editor.dragCrop(side[0], side[1], (m.x - 16 + grab.x) / box.sx, (m.y - 16 + grab.y) / box.sy)
        }
        function finish() { if (side !== null) Editor.end(); side = null }
        onReleased: finish()
        onCanceled: finish()
    }
}
