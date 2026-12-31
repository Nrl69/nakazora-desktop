import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Widgets
import qs
import qs.components
import qs.services
import "../../island"

// The island of a preview: the real bar (IdleContent) in the shape Island.qml gives it. With `open` it grows into a
// card of the size `card`, and what is put inside shows instead of the bar.
Item {
    id: mini
    property bool open: false
    property bool always: false   // shows the bar even when it is set to Off
    property size card: Qt.size(460, 76)
    default property alias content: inside.data
    readonly property bool notch: Draft.s.barMode !== "island"
    readonly property bool away: Draft.s.barMode === "off" && !open && !always
    property real shown: away ? 0 : 1
    Behavior on shown { Anim { spring: false } }

    anchors.horizontalCenter: parent.horizontalCenter
    transformOrigin: Item.Top
    y: (notch ? 0 : Draft.s.gap) - (1 - shown) * (height + 40)
    width: open ? card.width : Math.max(Draft.s.collapsedWidth, bar.implicitWidth + 1.2 * Draft.s.barHeight)
    height: open ? card.height : Draft.s.barHeight
    Behavior on y { Anim { spring: false } }
    Behavior on width { Anim {} }
    Behavior on height { Anim {} }

    Ear { r: mini.notch ? 14 : 0; color: shape.color; atRight: false; x: -r; y: 0 }
    Ear { r: mini.notch ? 14 : 0; color: shape.color; atRight: true; x: mini.width; y: 0 }
    // what the glass blurs: the wallpaper behind it from a tiny copy, which is soft when it is drawn this large
    ClippingRectangle {
        visible: Draft.s.transparency && Config.blur
        anchors.fill: parent
        radius: shape.radius
        topLeftRadius: shape.topLeftRadius
        topRightRadius: shape.topRightRadius
        color: "transparent"
        Image {
            readonly property Item desk: mini.parent
            // over the whole preview, whatever the island's place and scale
            x: mini.width / 2 - (mini.x + mini.width / 2) / mini.scale
            y: -mini.y / mini.scale
            width: (desk?.width ?? 0) / mini.scale
            height: (desk?.height ?? 0) / mini.scale
            source: Wallpapers.shown
            onStatusChanged: if (status === Image.Error) Wallpapers.unreadable = Wallpapers.current
            sourceSize.width: 40
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
        }
    }
    Rectangle {
        id: shape
        anchors.fill: parent
        radius: Math.min(mini.open ? Draft.s.rounding * 1.4 : Draft.s.barRadius, height / 2)
        topLeftRadius: mini.notch ? 0 : radius
        topRightRadius: mini.notch ? 0 : radius
        color: Draft.island
        Behavior on radius { Anim { spring: false } }
        Behavior on color { CAnim {} }
    }
    Item {
        anchors.fill: parent
        clip: true
        IdleContent {
            id: bar
            anchors.horizontalCenter: parent.horizontalCenter
            height: Draft.s.barHeight
            enabled: false
            live: false
            conf: Draft.s
            monitor: Hyprland.focusedMonitor
            opacity: mini.open ? 0 : 1
            Behavior on opacity { Anim { spring: false; ms: 200 } }
        }
        Item {
            id: inside
            anchors.horizontalCenter: parent.horizontalCenter
            width: mini.card.width
            height: mini.card.height
            opacity: mini.open ? 1 : 0
            visible: opacity > 0
            Behavior on opacity { Anim { spring: false; ms: 260 } }
        }
    }
}
