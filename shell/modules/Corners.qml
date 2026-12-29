pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Shapes
import Quickshell
import Quickshell.Wayland
import qs

// Rounded screen corners: four tiny click-through windows (not one full-screen overlay).
Scope {
    id: root
    required property ShellScreen modelData
    readonly property int r: 14

    Variants {
        model: [ { t: true, l: true }, { t: true, l: false }, { t: false, l: true }, { t: false, l: false } ]
        delegate: PanelWindow {
            id: w
            required property var modelData
            screen: root.modelData
            anchors.top: modelData.t
            anchors.bottom: !modelData.t
            anchors.left: modelData.l
            anchors.right: !modelData.l
            implicitWidth: root.r
            implicitHeight: root.r
            exclusionMode: ExclusionMode.Ignore
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.namespace: "island-corner"
            color: "transparent"
            mask: Region {}
            Shape {
                anchors.fill: parent
                preferredRendererType: Shape.CurveRenderer
                rotation: w.modelData.t ? (w.modelData.l ? 0 : 90) : (w.modelData.l ? 270 : 180)
                ShapePath {
                    strokeWidth: 0
                    fillColor: "black"
                    startX: 0; startY: 0
                    PathLine { x: root.r; y: 0 }
                    PathArc { x: 0; y: root.r; radiusX: root.r; radiusY: root.r; direction: PathArc.Counterclockwise }
                    PathLine { x: 0; y: 0 }
                }
            }
        }
    }
}
