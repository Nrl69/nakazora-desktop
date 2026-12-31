pragma ComponentBehavior: Bound
import QtQuick

// "This PC": the usual folders, every drive with how full it is, and the network places. Shown in place of a
// folder (Browser.pcPage). A click selects, a double click (or Enter) opens, a right click shows the menu.
Rectangle {
    id: root
    color: Theme.bg
    property int selected: -1
    signal openRow(int row)
    signal contextRequested(int row, real x, real y)

    onVisibleChanged: if (visible) { selected = -1; PlacesModel.refresh() }

    component Heading: Item {
        property string title
        width: col.width
        height: 34
        Text {
            id: headText
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 8
            text: parent.title
            color: Theme.textDim
            font.family: Theme.font; font.pixelSize: 13; font.weight: Font.Medium
        }
        Rectangle {
            anchors.left: headText.right; anchors.leftMargin: 12
            anchors.right: parent.right
            anchors.verticalCenter: headText.verticalCenter
            height: 1
            color: Theme.line
        }
    }
    // what every tile shares: the background, the hover and the clicks
    component Tile: Item {
        id: tile
        required property int index
        readonly property bool chosen: root.selected === index
        default property alias content: inner.data
        Rectangle {
            id: inner
            anchors.fill: parent
            radius: 9
            color: tile.chosen ? Theme.selection : (tileArea.containsMouse ? Theme.hover : "transparent")
            border.width: tile.chosen ? 1 : 0
            border.color: Theme.selectionLine
            Behavior on color { ColorAnimation { duration: Theme.ms(80) } }
        }
        MouseArea {
            id: tileArea
            anchors.fill: parent
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            // the second press of a double click is timed here: Browser's click-watching layer on top refuses every
            // press, and Qt then never reports a double click to the areas underneath
            property real lastPress: 0
            onPressed: m => {
                root.selected = tile.index
                if (m.button === Qt.RightButton) {
                    const p = mapToItem(null, m.x, m.y)
                    root.contextRequested(tile.index, p.x, p.y)
                    return
                }
                const now = Date.now()
                if (now - lastPress <= Application.styleHints.mouseDoubleClickInterval) {
                    lastPress = 0
                    root.openRow(tile.index)
                } else {
                    lastPress = now
                }
            }
        }
    }

    Flickable {
        id: flick
        anchors.fill: parent
        contentHeight: col.height + 48
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        // a click on the empty part takes the selection away
        MouseArea { width: flick.width; height: Math.max(flick.height, flick.contentHeight); onPressed: root.selected = -1 }

        Column {
            id: col
            x: 28
            y: 14
            width: flick.width - 56

            Heading { title: qsTr("Folders") }
            Flow {
                width: parent.width
                spacing: 6
                Repeater {
                    model: PlacesModel
                    delegate: Tile {
                        id: f
                        required property string name
                        required property string icon
                        required property string group
                        required property string kind
                        visible: group === "Quick access"
                        width: 196
                        height: 48
                        Icon { x: 12; anchors.verticalCenter: parent.verticalCenter; name: f.icon + "@"; px: 32 }
                        Text {
                            x: 52
                            width: parent.width - 62
                            anchors.verticalCenter: parent.verticalCenter
                            text: f.name
                            elide: Text.ElideRight
                            color: Theme.text
                            font.family: Theme.font; font.pixelSize: 13
                        }
                    }
                }
            }

            Item { width: 1; height: 10 }
            Heading { title: qsTr("Devices and drives") }
            Flow {
                width: parent.width
                spacing: 6
                Repeater {
                    model: PlacesModel
                    delegate: Tile {
                        id: d
                        required property string name
                        required property string icon
                        required property string group
                        required property string kind
                        required property bool mounted
                        required property real used
                        required property string freeText
                        visible: group === "Your PC" && kind !== "pc"
                        width: 290
                        height: 78
                        Icon { x: 14; anchors.verticalCenter: parent.verticalCenter; name: d.icon + "@"; px: 48; opacity: d.mounted ? 1 : 0.5 }
                        Text {
                            x: 72; y: 11
                            width: parent.width - 86
                            text: d.name
                            elide: Text.ElideRight
                            color: Theme.text
                            font.family: Theme.font; font.pixelSize: 13
                        }
                        // how full it is: blue, red when nearly full (like Explorer)
                        Rectangle {
                            visible: d.used >= 0
                            x: 72; y: 34
                            width: parent.width - 88; height: 10; radius: 3
                            color: Theme.field
                            border.width: 1
                            border.color: Theme.line
                            Rectangle {
                                x: 1; y: 1
                                width: Math.max(0, (parent.width - 2) * Math.max(0, Math.min(1, d.used)))
                                height: parent.height - 2; radius: 2
                                color: d.used > 0.9 ? Theme.danger : Theme.accent
                            }
                        }
                        Text {
                            x: 72; y: d.used >= 0 ? 50 : 34
                            width: parent.width - 86
                            text: !d.mounted ? qsTr("Not connected — double-click to open") : d.freeText
                            elide: Text.ElideRight
                            color: Theme.textDim
                            font.family: Theme.font; font.pixelSize: 12
                        }
                    }
                }
            }

            Item { width: 1; height: 10 }
            Heading { title: qsTr("Network locations") }
            Flow {
                width: parent.width
                spacing: 6
                Repeater {
                    model: PlacesModel
                    delegate: Tile {
                        id: n
                        required property string name
                        required property string icon
                        required property string group
                        required property bool mounted
                        visible: group === "Remote"
                        width: 290
                        height: 56
                        Icon { x: 14; anchors.verticalCenter: parent.verticalCenter; name: n.icon + "@"; px: 36; opacity: n.mounted ? 1 : 0.5 }
                        Text {
                            x: 60
                            width: parent.width - 72
                            anchors.verticalCenter: parent.verticalCenter
                            text: n.name
                            elide: Text.ElideRight
                            color: Theme.text
                            font.family: Theme.font; font.pixelSize: 13
                        }
                    }
                }
            }
        }
    }
    Scroller { target: flick }
}
