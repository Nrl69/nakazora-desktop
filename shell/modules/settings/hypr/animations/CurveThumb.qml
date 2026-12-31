import QtQuick
import QtQuick.Shapes
import qs
import qs.components
import qs.components.settings

// 32×32 curve picture (a wave icon for springs). Used by CurveRow.
// Adapted from HyprMod (GPL-3.0).
Rectangle {
    id: th
    property var pts: null
    readonly property var q: pts ?? [0, 0, 1, 1]
    readonly property real lo: Math.min(0, q[1], q[3])
    readonly property real hi: Math.max(1, q[1], q[3])
    readonly property real inset: 5
    function px(bx) { return inset + bx * (width - 2 * inset); }
    function py(by) { return inset + (hi - by) / (hi - lo) * (height - 2 * inset); }
    implicitWidth: 32
    implicitHeight: 32
    radius: SLook.radius
    color: SLook.field
    Shape {
        visible: !!th.pts
        anchors.fill: parent
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
            strokeColor: Theme.primary
            strokeWidth: 1.6
            fillColor: "transparent"
            capStyle: ShapePath.RoundCap
            startX: th.px(0)
            startY: th.py(0)
            PathCubic {
                x: th.px(1)
                y: th.py(1)
                control1X: th.px(th.q[0])
                control1Y: th.py(th.q[1])
                control2X: th.px(th.q[2])
                control2Y: th.py(th.q[3])
            }
        }
    }
    Icon {
        visible: !th.pts
        anchors.centerIn: parent
        text: "waves"
        size: 18
        color: Theme.primary
    }
}
