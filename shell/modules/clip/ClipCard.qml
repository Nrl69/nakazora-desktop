pragma ComponentBehavior: Bound
import QtQuick
import qs
import qs.components
import qs.services

// One entry of the clipboard card (Clip.qml): a text (up to four lines) or a picture, with pin and
// delete buttons while hovered or selected.
Rectangle {
    id: root
    required property int index
    required property string key      // a pinned entry's file name ("" = from the history)
    required property string cid      // cliphist id
    required property string kind     // "text" or "image"
    required property string body
    required property int w
    required property int h
    required property bool pinned
    property bool current: false
    signal used(bool paste)
    signal removed()
    signal pinToggled()
    signal hovered()

    readonly property bool isImage: kind === "image"
    // a history picture is unpacked when its row first shows (Clipboard.need); a pinned one is a file already
    property bool ready: pinned || !isImage || Clipboard.have[cid] === true
    readonly property int picH: isImage && w > 0 ? Math.round(Math.max(40, Math.min(170, (width - 20) * h / w, h))) : 0

    height: (isImage ? picH : Math.min(label.implicitHeight, 4 * 18)) + 20
    radius: 10
    color: area.containsMouse || current ? Theme.containerHigh : Theme.container
    border.width: 1
    border.color: current ? Qt.alpha(Theme.primary, 0.8) : "transparent"
    Behavior on color { CAnim {} }

    Component.onCompleted: if (isImage && !ready) Clipboard.need(cid)
    Connections {
        enabled: root.isImage && !root.ready
        target: Clipboard
        function onDecoded(id) {
            if (id === root.cid)
                root.ready = true;
        }
    }

    MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        cursorShape: Qt.PointingHandCursor
        // the mouse moved onto it (not: the list scrolled under a resting mouse)
        onPositionChanged: root.hovered()
        // left click pastes, right click only copies
        onClicked: m => root.used(m.button === Qt.LeftButton)
    }

    Text {
        id: label
        visible: !root.isImage
        x: 12
        y: 10
        width: parent.width - 24
        height: parent.height - 20
        text: root.body
        textFormat: Text.PlainText
        color: Theme.text
        font.family: Config.s.font
        font.pixelSize: 13
        lineHeight: 18
        lineHeightMode: Text.FixedHeight
        wrapMode: Text.Wrap
        elide: Text.ElideRight
        maximumLineCount: 4
        renderType: Text.QtRendering
    }
    Image {
        visible: root.isImage
        x: 10
        y: 10
        width: parent.width - 20
        height: root.picH
        source: !root.isImage || !root.ready ? "" : "file://" + (root.pinned ? Clipboard.pinDir + "/" + root.key : Clipboard.dir + "/" + root.cid)
        // decoded at the size shown, off the main thread
        sourceSize.width: width * 2
        sourceSize.height: height * 2
        asynchronous: true
        cache: false
        fillMode: Image.PreserveAspectFit
        horizontalAlignment: Image.AlignLeft
    }
    Txt {
        visible: root.isImage
        x: 12
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 2
        text: root.w + " × " + root.h
        font.pixelSize: 10
        color: Theme.subtext
        opacity: area.containsMouse || root.current ? 1 : 0
    }

    Row {
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: 6
        spacing: 4
        visible: area.containsMouse || root.current || pinBtn.hover || delBtn.hover || root.pinned
        component Mini: Rectangle {
            id: mini
            property string icon
            property bool on: false
            readonly property bool hover: miniArea.containsMouse
            signal clicked()
            width: 24
            height: 24
            radius: 12
            color: hover ? Theme.primary : Qt.alpha(Theme.island, 0.85)
            Behavior on color { CAnim {} }
            Icon {
                anchors.centerIn: parent
                text: mini.icon
                size: 14
                color: mini.hover ? Theme.primaryText : mini.on ? Theme.primary : Theme.text
            }
            MouseArea {
                id: miniArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: mini.clicked()
            }
        }
        Mini {
            id: pinBtn
            icon: root.pinned ? "keep_off" : "keep"
            on: root.pinned
            onClicked: root.pinToggled()
        }
        Mini {
            id: delBtn
            visible: area.containsMouse || root.current || hover || pinBtn.hover
            icon: "close"
            onClicked: root.removed()
        }
    }
}
