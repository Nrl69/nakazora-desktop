pragma ComponentBehavior: Bound
import QtQuick

// Pinned files and folders, quick access, drives and the recycle bin. Drop files on an entry to copy/move them there (on the bin: delete them).
Rectangle {
    id: root
    color: Theme.sidebar
    signal contextRequested(int row, real x, real y)
    signal middleClicked(int row)
    property var asker: null       // the window part this sidebar belongs to: the shared places model answers only it
    property bool pcShown: false   // "This PC" is showing instead of a folder

    ListView {
        id: list
        anchors.fill: parent
        anchors.topMargin: 8
        anchors.bottomMargin: 8
        clip: true
        model: PlacesModel
        boundsBehavior: Flickable.StopAtBounds
        // a list that fits needs no flicking, and flicking would steal the clicks
        interactive: contentHeight > height
        section.property: "group"
        section.delegate: Item {
            required property string section
            width: list.width
            height: 30
            Text {
                x: 16
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 4
                text: parent.section
                color: Theme.textFaint
                font.family: Theme.font; font.pixelSize: 11; font.weight: Font.Medium
            }
        }
        delegate: Item {
            id: item
            required property int index
            required property string name
            required property string icon
            required property url url
            required property string kind
            required property bool mounted
            required property real used
            required property string freeText
            required property bool removable
            required property bool isDir
            readonly property bool current: kind === "pc" ? root.pcShown : !root.pcShown && (Dir.url.toString() === url.toString() || (kind === "trash" && Dir.isTrash))
            width: list.width
            height: used >= 0 ? 50 : 32

            Rectangle {
                anchors.fill: parent
                anchors.leftMargin: 8; anchors.rightMargin: 8
                anchors.topMargin: 1; anchors.bottomMargin: 1
                radius: 7
                color: drop.containsDrag ? Qt.rgba(1, 1, 1, 0.25) : (item.current ? Theme.press : (area.containsMouse ? Theme.hover : "transparent"))
                Behavior on color { ColorAnimation { duration: Theme.ms(90) } }
                Icon {
                    x: 10; y: 6
                    name: item.icon
                    px: 18
                    opacity: item.mounted ? 1 : 0.55
                }
                Text {
                    x: 38; y: 7
                    width: parent.width - 80
                    text: item.name
                    elide: Text.ElideRight
                    color: item.current ? "#ffffff" : Theme.text
                    font.family: Theme.font; font.pixelSize: 13
                }
                Rectangle {
                    visible: item.used >= 0
                    x: 38; y: 29
                    width: parent.width - 52; height: 4; radius: 2
                    color: Theme.field
                    Rectangle {
                        width: parent.width * Math.max(0, Math.min(1, item.used))
                        height: parent.height; radius: 2
                        color: item.used > 0.9 ? Theme.danger : Theme.accent
                    }
                }
                Rectangle {
                    visible: item.removable && item.mounted
                    anchors.right: parent.right; anchors.rightMargin: 6
                    y: 4; width: 24; height: 24; radius: 6
                    color: eject.containsMouse ? Theme.press : "transparent"
                    Icon { anchors.centerIn: parent; name: "media-eject"; px: 14 }
                    MouseArea { id: eject; anchors.fill: parent; hoverEnabled: true; onClicked: PlacesModel.eject(item.index, root.asker) }
                }
                MouseArea {
                    id: area
                    anchors.fill: parent
                    z: -1
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                    onClicked: m => {
                        if (m.button === Qt.MiddleButton) {
                            root.middleClicked(item.index)
                        } else if (m.button === Qt.RightButton) {
                            const p = mapToItem(null, m.x, m.y)
                            root.contextRequested(item.index, p.x, p.y)
                        } else {
                            PlacesModel.activate(item.index, root.asker)
                        }
                    }
                }
            }
            DropArea {
                id: drop
                anchors.fill: parent
                keys: ["text/uri-list"]
                enabled: item.mounted && item.isDir && item.kind !== "pc"
                onDropped: d => {
                    if (!d.hasUrls)
                        return
                    if (item.kind === "trash")
                        Ops.trash(d.urls)
                    else
                        Ops.drop(d.urls, item.url, Theme.dropModifiers(d))
                    d.accept(Qt.CopyAction)
                }
            }
        }
    }
    Rectangle { anchors.right: parent.right; width: 1; height: parent.height; color: Theme.line }
}
