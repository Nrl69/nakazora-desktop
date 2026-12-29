import QtQuick
import QtQuick.Controls.Basic

// A Windows 11 style menu: rounded panel, 4 px inset rows, check marks and submenu arrows.
// Items are given as a JS list: { text, icon, enabled, checked, separator, submenu: [...], action: function }.
Popup {
    id: menu
    property var items: []
    property int minWidth: 220
    parent: Overlay.overlay
    padding: 4
    modal: false
    focus: true
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
    width: Math.max(minWidth, col.implicitWidth + 8)

    // opens at a point given in the coordinates of `item`, kept inside the window
    function openAt(item, x, y, list) {
        if (list !== undefined)
            items = list
        const p = item.mapToItem(parent, x, y)
        const w = Math.max(minWidth, col.implicitWidth + 8)
        const h = col.implicitHeight + 8
        menu.x = Math.min(p.x, parent.width - w - 4)
        menu.y = (p.y + h > parent.height - 4) ? Math.max(4, p.y - h) : p.y
        open()
    }

    background: Rectangle {
        color: Theme.menuBg
        radius: 8
        border.color: Theme.menuBorder
    }

    contentItem: Column {
        id: col
        Repeater {
            model: menu.items
            delegate: Item {
                id: row
                required property var modelData
                readonly property bool isSep: !!modelData.separator
                readonly property bool on: modelData.enabled === undefined || modelData.enabled
                width: Math.max(menu.minWidth - 8, label.implicitWidth + 100)
                implicitWidth: label.implicitWidth + 100
                height: isSep ? 9 : 32
                Rectangle {
                    visible: row.isSep
                    anchors.verticalCenter: parent.verticalCenter
                    x: -4; width: menu.width; height: 1
                    color: Theme.divider
                }
                Rectangle {
                    visible: !row.isSep
                    anchors.fill: parent
                    radius: 4
                    color: (area.containsMouse || (sub.opened)) && row.on ? Theme.hover : "transparent"
                }
                Image {
                    visible: !row.isSep && (!!row.modelData.icon || !!row.modelData.checked)
                    x: 12
                    anchors.verticalCenter: parent.verticalCenter
                    width: 16; height: 16
                    sourceSize: Qt.size(16, 16)
                    opacity: row.on ? 1 : 0.4
                    source: row.modelData.checked ? Theme.icon("checkmark_regular", Theme.text)
                          : row.modelData.icon ? Theme.icon(row.modelData.icon, Theme.text) : ""
                }
                Text {
                    id: label
                    visible: !row.isSep
                    x: 40
                    anchors.verticalCenter: parent.verticalCenter
                    text: row.modelData.text || ""
                    color: row.on ? Theme.text : Theme.disabledText
                    font.family: Theme.font
                    font.pixelSize: Theme.fontSize
                }
                Image {
                    visible: !!row.modelData.submenu
                    anchors.right: parent.right
                    anchors.rightMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    width: 12; height: 12
                    sourceSize: Qt.size(12, 12)
                    source: Theme.icon("chevron_right_regular", Theme.text2)
                }
                MouseArea {
                    id: area
                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: !row.isSep
                    onContainsMouseChanged: if (containsMouse && row.modelData.submenu && row.on) sub.openAt(row, row.width, -4, row.modelData.submenu)
                    onClicked: {
                        if (!row.on)
                            return
                        if (row.modelData.submenu) {
                            sub.openAt(row, row.width, -4, row.modelData.submenu)
                            return
                        }
                        menu.close()
                        if (row.modelData.action)
                            row.modelData.action()
                    }
                }
            }
        }
    }
    onClosed: sub.close()

    // one level of submenu ("Set priority", "Change graph to")
    Popup {
        id: sub
        property var items: []
        parent: menu.parent
        padding: 4
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutsideParent
        width: 200
        function openAt(item, x, y, list) {
            items = list
            const p = item.mapToItem(parent, x, y)
            sub.x = (p.x + width > parent.width - 4) ? item.mapToItem(parent, 0, 0).x - width : p.x
            sub.y = Math.min(p.y, parent.height - (subCol.implicitHeight + 12))
            open()
        }
        background: Rectangle { color: Theme.menuBg; radius: 8; border.color: Theme.menuBorder }
        contentItem: Column {
            id: subCol
            Repeater {
                model: sub.items
                delegate: Item {
                    id: srow
                    required property var modelData
                    readonly property bool on: modelData.enabled === undefined || modelData.enabled
                    width: 192
                    height: modelData.separator ? 9 : 32
                    Rectangle { anchors.fill: parent; radius: 4; visible: !srow.modelData.separator; color: sarea.containsMouse && srow.on ? Theme.hover : "transparent" }
                    Rectangle { visible: !!srow.modelData.separator; anchors.verticalCenter: parent.verticalCenter; x: -4; width: sub.width; height: 1; color: Theme.divider }
                    Image {
                        visible: !!srow.modelData.checked
                        x: 12
                        anchors.verticalCenter: parent.verticalCenter
                        width: 16; height: 16
                        sourceSize: Qt.size(16, 16)
                        source: Theme.icon("checkmark_regular", Theme.text)
                    }
                    Text {
                        visible: !srow.modelData.separator
                        x: 40
                        anchors.verticalCenter: parent.verticalCenter
                        text: srow.modelData.text || ""
                        color: srow.on ? Theme.text : Theme.disabledText
                        font.family: Theme.font
                        font.pixelSize: Theme.fontSize
                    }
                    MouseArea {
                        id: sarea
                        anchors.fill: parent
                        hoverEnabled: true
                        onClicked: {
                            if (!srow.on || srow.modelData.separator)
                                return
                            sub.close()
                            menu.close()
                            if (srow.modelData.action)
                                srow.modelData.action()
                        }
                    }
                }
            }
        }
    }
}
