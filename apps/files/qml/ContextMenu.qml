pragma ComponentBehavior: Bound
import QtQuick

// A menu that blocks everything behind it: a click anywhere else only closes it.
// items: [{text, icon, dot (a colour shown as a round mark instead of an icon), enabled, checked, separator, action, children: [...]}]
Item {
    id: root
    anchors.fill: parent
    visible: opened
    property bool opened: false
    property var items: []
    property real px: 0
    property real py: 0
    property int subIndex: -1
    property Item focusReturn
    z: 100
    // 0 -> 1 when the menu opens: it fades in and grows from the corner it was opened at
    property real appear: 0
    onOpenedChanged: { if (opened) { appear = 0; appearAnim.restart() } }
    NumberAnimation { id: appearAnim; target: root; property: "appear"; from: 0; to: 1; duration: Theme.ms(130); easing.type: Easing.OutCubic }

    function popup(list, x, y) {
        items = list
        px = x
        py = y
        subIndex = -1
        opened = true
        forceActiveFocus()
    }
    function close() {
        opened = false
        if (focusReturn)
            focusReturn.forceActiveFocus()
    }
    Keys.onEscapePressed: close()

    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.AllButtons
        onPressed: root.close()
        onWheel: w => w.accepted = true
    }

    readonly property real menuW: 250
    function heightOf(list) {
        let h = 10
        for (const it of list)
            h += it.separator ? 9 : 30
        return h
    }

    component Panel: Rectangle {
        id: panel
        property var list: []
        property bool isSub: false
        width: root.menuW
        height: root.heightOf(list)
        radius: 10
        color: Theme.menuBg
        border.color: Theme.line
        border.width: 1
        opacity: root.appear
        scale: 0.95 + 0.05 * root.appear
        transformOrigin: Item.TopLeft
        Column {
            x: 5; y: 5
            width: parent.width - 10
            Repeater {
                model: panel.list
                delegate: Item {
                    id: it
                    required property var modelData
                    required property int index
                    width: parent.width
                    height: modelData.separator ? 9 : 30
                    Rectangle {
                        visible: it.modelData.separator === true
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - 8; x: 4; height: 1
                        color: Theme.line
                    }
                    Rectangle {
                        visible: !it.modelData.separator
                        anchors.fill: parent
                        radius: 6
                        color: (area.containsMouse && it.modelData.enabled !== false) ? Theme.hover : "transparent"
                        opacity: it.modelData.enabled === false ? 0.4 : 1
                        Icon {
                            x: 8; anchors.verticalCenter: parent.verticalCenter
                            name: it.modelData.icon ?? ""
                            visible: (it.modelData.icon ?? "") !== ""
                            px: 16
                        }
                        Rectangle {
                            x: 11; anchors.verticalCenter: parent.verticalCenter
                            visible: !!it.modelData.dot
                            width: 11; height: 11; radius: 5.5
                            color: it.modelData.dot ?? "transparent"
                        }
                        Text {
                            x: 34
                            anchors.verticalCenter: parent.verticalCenter
                            width: parent.width - 70
                            elide: Text.ElideRight
                            text: it.modelData.text ?? ""
                            color: it.modelData.danger ? Theme.danger : Theme.text
                            font.family: Theme.font; font.pixelSize: 13
                        }
                        Text {
                            visible: it.modelData.checked === true
                            anchors.right: parent.right; anchors.rightMargin: 10
                            anchors.verticalCenter: parent.verticalCenter
                            text: "✓"; color: Theme.accent; font.pixelSize: 13
                        }
                        Text {
                            visible: !!it.modelData.children
                            anchors.right: parent.right; anchors.rightMargin: 10
                            anchors.verticalCenter: parent.verticalCenter
                            text: "›"; color: Theme.textDim; font.pixelSize: 16
                        }
                        MouseArea {
                            id: area
                            anchors.fill: parent
                            hoverEnabled: true
                            onEntered: {
                                if (!panel.isSub)
                                    root.subIndex = it.modelData.children ? it.index : -1
                            }
                            onClicked: {
                                if (it.modelData.enabled === false || it.modelData.children)
                                    return
                                root.close()
                                if (it.modelData.action)
                                    it.modelData.action()
                            }
                        }
                    }
                }
            }
        }
    }

    Panel {
        id: main
        list: root.items
        x: Math.max(6, Math.min(root.px, root.width - width - 6))
        y: Math.max(6, Math.min(root.py, root.height - height - 6))
    }
    Panel {
        id: sub
        isSub: true
        visible: root.subIndex >= 0 && root.subIndex < root.items.length && !!root.items[root.subIndex].children
        list: visible ? root.items[root.subIndex].children : []
        readonly property real rowY: {
            let y = 5
            for (let i = 0; i < root.subIndex; i++)
                y += root.items[i].separator ? 9 : 30
            return y
        }
        x: main.x + main.width + sub.width + 6 < root.width ? main.x + main.width - 2 : main.x - sub.width + 2
        y: Math.max(6, Math.min(main.y + rowY - 5, root.height - height - 6))
    }
}
