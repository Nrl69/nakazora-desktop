import QtQuick
import Quickshell
import Quickshell.Widgets
import qs
import qs.components

// App icon (or image) for a notification entry, in a circle.
Rectangle {
    id: root
    property var entry
    readonly property string iconSrc: {
        const e = entry;
        if (!e) return "";
        if (e.image) return e.image;
        if (e.appIcon) return e.appIcon.startsWith("/") || e.appIcon.includes("://") ? Theme.icon(e.appIcon, "") : Quickshell.iconPath(e.appIcon, true);
        const d = DesktopEntries.heuristicLookup(e.appName);
        return d?.icon ? Quickshell.iconPath(d.icon, true) : "";
    }
    radius: width / 2
    color: Theme.containerHigh
    // photos get a round clip. ClippingRectangle draws through two offscreen textures (a layered mask + a
    // ShaderEffectSource), so it is only created for photos; app icons are square and need no clipping.
    Loader {
        anchors.fill: parent
        active: !!root.entry?.image
        sourceComponent: ClippingRectangle {
            radius: width / 2
            color: "transparent"
            Image {
                anchors.fill: parent
                source: root.iconSrc
                sourceSize: Qt.size(96, 96)
                fillMode: Image.PreserveAspectCrop
                asynchronous: !source.toString().startsWith("image:")
            }
        }
    }
    Image {
        anchors.centerIn: parent
        width: parent.width * 0.62
        height: width
        visible: !root.entry?.image && root.iconSrc !== ""
        source: root.entry?.image ? "" : root.iconSrc
        sourceSize: Qt.size(96, 96)
        fillMode: Image.PreserveAspectCrop
        asynchronous: !source.toString().startsWith("image:")
    }
    Icon {
        anchors.centerIn: parent
        visible: root.iconSrc === ""
        text: "notifications"
        fill: 1
        color: Theme.primary
    }
}
