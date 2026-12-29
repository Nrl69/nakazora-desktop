import QtQuick

// Inverse rounded corner that blends a notch into the screen edge.
// Drawn as a thick ring clipped to its box: plain antialiased Rectangles, so it renders correctly on
// the first frame (a Shape with CurveRenderer flashes square corners there).
// r  = width of the flare (how far it reaches along the screen edge)
// ry = its height (from the screen edge to where it meets the bar). ry != r stretches or squashes
//      the same curve, so the flare can follow the bar when it bounces.
Item {
    id: root
    property real r: 14
    property real ry: r
    property color color: "black"
    property bool atRight: true      // ear on the right side of the notch (else left)
    property bool atTop: true        // notch hangs from the top edge (else sits on the bottom)

    width: r
    height: Math.max(0, ry)
    clip: true
    visible: r > 0.5 && ry > 0.5

    // the r×r ring, scaled vertically to ry from the screen edge
    Item {
        id: unit
        width: root.r
        height: root.r
        y: root.atTop ? 0 : root.height - root.r
        transform: Scale {
            origin.x: 0
            origin.y: root.atTop ? 0 : root.r
            yScale: root.r > 0 ? root.ry / root.r : 1
        }

        // circle centre = the box corner away from the screen edge, on the notch's far side
        readonly property real cx: root.atRight ? root.r : 0
        readonly property real cy: root.atTop ? root.r : 0
        readonly property real outer: root.r * 1.5

        Rectangle {
            x: unit.cx - unit.outer
            y: unit.cy - unit.outer
            width: unit.outer * 2
            height: unit.outer * 2
            radius: unit.outer
            color: "transparent"
            border.width: unit.outer - root.r
            border.color: root.color
            antialiasing: true
        }
    }
}
