import QtQuick
import QtQuick.Shapes
import "ink.js" as Ink

// One drawing on the snip: pen line, highlighter, line, arrow, rectangle, ellipse (ink.js has the shapes)
// or a text.
Item {
    id: root
    property var s: null
    property string textFont: ""
    readonly property bool hl: s?.tool === "highlighter"
    readonly property bool isText: s?.tool === "text"
    readonly property var box: Ink.bounds(s)

    x: box.x
    y: box.y
    width: box.width
    height: box.height
    // the highlighter is see-through: drawn solid, then faded as one picture, so where the line crosses
    // itself it stays even instead of getting darker
    opacity: hl ? 0.42 : 1
    layer.enabled: hl

    Shape {
        visible: !root.isText
        x: -root.box.x
        y: -root.box.y
        preferredRendererType: Shape.CurveRenderer   // smooth edges without multisampling
        ShapePath {
            strokeColor: root.s?.colour ?? "transparent"
            strokeWidth: root.isText ? 1 : (root.s?.width ?? 1)
            fillColor: "transparent"
            capStyle: root.hl ? ShapePath.SquareCap : ShapePath.RoundCap
            joinStyle: ShapePath.RoundJoin
            PathSvg { path: Ink.svg(root.s) }
        }
    }
    // same font settings as the box you type in (SnipSurface's editor), so the text doesn't shift when done
    Text {
        visible: root.isText
        text: root.isText ? root.s.text : ""
        color: root.isText ? root.s.colour : "transparent"
        font.family: root.textFont
        font.pixelSize: root.isText ? root.s.width : 16
        font.weight: 600
        renderType: Text.QtRendering
    }
}
