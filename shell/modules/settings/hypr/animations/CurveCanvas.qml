pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Shapes
import qs
import qs.components
import qs.components.settings

// Square bezier editor: grid over [0,1], dashed linear diagonal, handle lines, the curve and two draggable
// control points (x clamped 0..1, y -1..2). The view grows to fit points outside [0,1]. Used by CurveEditor.
// Adapted from HyprMod (GPL-3.0).
Rectangle {
    id: cv
    property real x1
    property real y1
    property real x2
    property real y2
    signal pointMoved(int which, real bx, real by)
    signal dragEnded()
    property int dragging: 0          // 0 none, 1 = P1, 2 = P2
    property int hovered: 0
    readonly property real pad: 20
    readonly property real yLo: Math.min(0, y1, y2) - 0.1
    readonly property real yHi: Math.max(1, y1, y2) + 0.1
    readonly property real side: Math.min(width, height)
    readonly property real sc: Math.min(side - 2 * pad, (side - 2 * pad) / (yHi - yLo))
    readonly property real xOff: (width - sc) / 2
    readonly property real yOff: (height - (yHi - yLo) * sc) / 2
    function px(bx) { return xOff + bx * sc; }
    function py(by) { return yOff + (yHi - by) * sc; }
    implicitWidth: 240
    implicitHeight: 240
    radius: SLook.cardRadius
    color: SLook.card

    // 10×10 grid and the [0,1] box
    Repeater {
        model: 11
        Rectangle {
            required property int index
            x: cv.px(index / 10)
            y: cv.py(1)
            width: 1
            height: cv.sc
            color: Qt.alpha(Theme.text, 0.08)
        }
    }
    Repeater {
        model: 11
        Rectangle {
            required property int index
            x: cv.px(0)
            y: cv.py(index / 10)
            width: cv.sc
            height: 1
            color: Qt.alpha(Theme.text, 0.08)
        }
    }
    Rectangle {
        x: cv.px(0)
        y: cv.py(1)
        width: cv.sc + 1
        height: cv.sc + 1
        color: "transparent"
        border.width: 1
        border.color: Qt.alpha(Theme.text, 0.25)
    }

    Shape {
        anchors.fill: parent
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
            strokeColor: Qt.alpha(Theme.text, 0.15)
            strokeWidth: 1
            fillColor: "transparent"
            strokeStyle: ShapePath.DashLine
            dashPattern: [4, 4]
            startX: cv.px(0)
            startY: cv.py(0)
            PathLine { x: cv.px(1); y: cv.py(1) }
        }
        ShapePath {
            strokeColor: Qt.alpha(Theme.text, 0.35)
            strokeWidth: 1.5
            fillColor: "transparent"
            startX: cv.px(0)
            startY: cv.py(0)
            PathLine { x: cv.px(cv.x1); y: cv.py(cv.y1) }
            PathMove { x: cv.px(1); y: cv.py(1) }
            PathLine { x: cv.px(cv.x2); y: cv.py(cv.y2) }
        }
        ShapePath {
            strokeColor: Theme.primary
            strokeWidth: 2.5
            fillColor: "transparent"
            capStyle: ShapePath.RoundCap
            startX: cv.px(0)
            startY: cv.py(0)
            PathCubic {
                x: cv.px(1)
                y: cv.py(1)
                control1X: cv.px(cv.x1)
                control1Y: cv.py(cv.y1)
                control2X: cv.px(cv.x2)
                control2Y: cv.py(cv.y2)
            }
        }
    }

    Repeater {
        model: 2
        Rectangle {
            required property int index
            readonly property real bx: index === 0 ? cv.x1 : cv.x2
            readonly property real by: index === 0 ? cv.y1 : cv.y2
            x: cv.px(bx) - 8
            y: cv.py(by) - 8
            width: 16
            height: 16
            radius: 8
            color: Theme.primaryText
            border.width: 3
            border.color: Theme.primary
            scale: cv.dragging === index + 1 ? 1.15 : 1
            Behavior on scale { Anim {} }
        }
    }

    MouseArea {
        id: ma
        anchors.fill: parent
        hoverEnabled: true
        preventStealing: true      // the dialog body is a Flickable
        property real lockScale: 1
        property real ox: 0
        property real oy: 0
        property real pressX: 0
        property real pressY: 0
        cursorShape: cv.dragging ? Qt.BlankCursor : (cv.hovered ? Qt.OpenHandCursor : Qt.ArrowCursor)
        function hit(mx, my) {
            const d1 = Math.sqrt(Math.pow(mx - cv.px(cv.x1), 2) + Math.pow(my - cv.py(cv.y1), 2));
            const d2 = Math.sqrt(Math.pow(mx - cv.px(cv.x2), 2) + Math.pow(my - cv.py(cv.y2), 2));
            if (Math.min(d1, d2) > 12) return 0;
            return d2 < d1 ? 2 : 1;
        }
        function finish(mx, my) {
            if (!cv.dragging) return;
            cv.dragging = 0;
            cv.hovered = hit(mx, my);
            cv.dragEnded();
        }
        onPressed: m => {
            const h = hit(m.x, m.y);
            if (!h) return;
            lockScale = cv.sc;
            ox = h === 1 ? cv.x1 : cv.x2;
            oy = h === 1 ? cv.y1 : cv.y2;
            pressX = m.x;
            pressY = m.y;
            cv.dragging = h;
        }
        onPositionChanged: m => {
            if (!cv.dragging) {
                cv.hovered = hit(m.x, m.y);
                return;
            }
            const bx = Math.max(0, Math.min(1, ox + (m.x - pressX) / lockScale));
            const by = Math.max(-1, Math.min(2, oy - (m.y - pressY) / lockScale));
            cv.pointMoved(cv.dragging, Math.round(bx * 1000) / 1000, Math.round(by * 1000) / 1000);
        }
        onReleased: m => finish(m.x, m.y)
        onCanceled: finish(-100, -100)
        onExited: if (!cv.dragging) cv.hovered = 0
    }
}
