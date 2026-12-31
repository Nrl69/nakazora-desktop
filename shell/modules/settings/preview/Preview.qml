import QtQuick
import Quickshell.Widgets
import qs
import qs.components.settings
import qs.services

// The frame of a live preview: a small copy of the wallpaper in use, with the preview's own things on it. They read
// the settings from Draft, so the preview follows every change on the page below it before it is saved.
ClippingRectangle {
    id: frame
    property string page   // label of the open page (pages.js)
    property alias wallpaper: wall
    radius: SLook.cardRadius
    color: Theme.container
    contentUnderBorder: true
    border.width: 1
    border.color: Qt.alpha(Theme.text, 0.11)

    Image {
        id: wall
        anchors.fill: parent
        source: Wallpapers.shown
        onStatusChanged: if (status === Image.Error) Wallpapers.unreadable = Wallpapers.current
        sourceSize.width: 1100
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        retainWhileLoading: true
    }
}
