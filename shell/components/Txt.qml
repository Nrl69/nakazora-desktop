import QtQuick
import qs

Text {
    color: Theme.text
    font.family: Config.s.font
    font.pixelSize: 13
    renderType: Text.QtRendering   // sub-pixel: moves smoothly with animations (NativeRendering snaps to whole pixels)
    elide: Text.ElideRight
    verticalAlignment: Text.AlignVCenter
    Behavior on color { CAnim {} }
}
