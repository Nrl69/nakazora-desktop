import QtQuick
import Quickshell.Widgets
import qs
import qs.components.settings

// The frame of a live preview: a small copy of the wallpaper in use, with the preview's own things on it. They read
// the settings themselves, so the preview follows every change on the page below it.
ClippingRectangle {
    id: frame
    property string page               // label of the open page (pages.js)
    property alias dim: shade.color    // laid over the wallpaper
    property alias wallpaper: wall
    radius: SLook.cardRadius
    color: Theme.container
    contentUnderBorder: true
    border.width: 1
    border.color: Qt.alpha(Theme.text, 0.11)

    Image {
        id: wall
        anchors.fill: parent
        source: Config.s.wallpaper ? "file://" + Config.s.wallpaper : ""
        sourceSize.width: 1100
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        retainWhileLoading: true
    }
    Rectangle { id: shade; anchors.fill: parent; color: "transparent" }
}
