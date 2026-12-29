import QtQuick
import qs
import "tabler.js" as Tabler

// An icon by its Material Symbols name, e.g. "volume_up", drawn with Tabler Icons (clean line icons,
// assets/fonts/tabler-icons.ttf); tabler.js lists which Tabler glyph each name gets. A name that
// isn't listed there is drawn with Material Symbols Rounded.
// A Tabler icon is a `size` × `size` square with the glyph's design box centred in it exactly (the font's
// line box is a pixel taller than the icon, which left icons a pixel off-centre).
Item {
    id: root
    property string text
    property color color: Theme.text
    property int size: 18
    // Material Symbols only (names without a Tabler glyph)
    property real fill: 1
    property int weight: 500
    // true: always the Material Symbols glyph (filled shapes, e.g. the music card's play/pause)
    property bool material: false
    // Text.NativeRendering for filled Material glyphs that stand still: Qt's own renderer draws specks
    // inside them (sun, moon, drop), because FILL=1 leaves collapsed inner outlines in the glyph
    property alias renderType: label.renderType
    readonly property string glyph: material ? "" : Tabler.glyph(text)

    implicitWidth: glyph ? size : label.implicitWidth
    implicitHeight: glyph ? size : label.implicitHeight

    Text {
        id: label
        // Tabler's design box spans 0.9 em above the baseline to 0.1 em below: its middle is 0.4 em up
        x: (root.width - implicitWidth) / 2
        y: root.glyph ? root.height / 2 + 0.4 * root.size - baselineOffset : (root.height - implicitHeight) / 2
        text: root.glyph || root.text
        color: root.color
        font.family: root.glyph ? Theme.iconFont : "Material Symbols Rounded"
        font.pixelSize: root.size
        font.variableAxes: root.glyph ? ({}) : ({ "FILL": root.fill, "wght": root.weight, "opsz": Math.max(20, Math.min(48, root.size)) })
        renderType: Text.QtRendering   // sub-pixel: moves smoothly with animations (NativeRendering snaps to whole pixels)
    }
    Behavior on color { CAnim {} }
}
