import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts

Item {
    id: page
    property bool active: false
    readonly property var s: win.appSettings

    // a WinUI-like drop-down: the current choice in a rounded box, the list in our menu
    component Choice: Item {
        id: ch
        property var options: []      // [{ text, value }]
        property var value
        signal picked(var value)
        implicitWidth: 220
        implicitHeight: 32
        readonly property string currentText: {
            for (const o of options) if (o.value === value) return o.text
            return ""
        }
        Rectangle {
            anchors.fill: parent
            radius: 4
            color: chArea.containsMouse ? (Theme.dark ? Qt.rgba(1, 1, 1, 0.09) : Qt.rgba(1, 1, 1, 0.9)) : Theme.inputBg
            border.color: Theme.inputBorder
        }
        Text {
            x: 12
            anchors.verticalCenter: parent.verticalCenter
            text: ch.currentText
            color: Theme.text
            font.family: Theme.font
            font.pixelSize: Theme.fontSize
        }
        Image {
            anchors.right: parent.right
            anchors.rightMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            width: 12; height: 12
            sourceSize: Qt.size(12, 12)
            source: Theme.icon("chevron_down_regular", Theme.text2)
        }
        MouseArea {
            id: chArea
            anchors.fill: parent
            hoverEnabled: true
            onClicked: {
                const items = ch.options.map(o => ({ text: o.text, checked: o.value === ch.value, action: () => ch.picked(o.value) }))
                menu.minWidth = ch.width
                menu.openAt(ch, 0, ch.height + 2, items)
            }
        }
    }
    // a WinUI toggle switch
    component Toggle: Item {
        id: tg
        property bool checked: false
        signal toggled(bool on)
        implicitWidth: 40
        implicitHeight: 20
        Rectangle {
            anchors.fill: parent
            radius: 10
            color: tg.checked ? Theme.accent : "transparent"
            border.color: tg.checked ? Theme.accent : Theme.text2
            border.width: 1
            Rectangle {
                width: 12; height: 12; radius: 6
                anchors.verticalCenter: parent.verticalCenter
                x: tg.checked ? parent.width - width - 4 : 4
                color: tg.checked ? Theme.accentText : Theme.text2
                Behavior on x { NumberAnimation { duration: 120 } }
            }
        }
        MouseArea { anchors.fill: parent; onClicked: tg.toggled(!tg.checked) }
    }
    component SettingRow: Rectangle {
        property string label
        property string hint
        default property alias control: holder.data
        Layout.fillWidth: true
        implicitHeight: Math.max(56, textCol.implicitHeight + 26)
        radius: 6
        color: Theme.card
        border.color: Theme.cardBorder
        Column {
            id: textCol
            x: 16
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - holder.width - 48
            spacing: 2
            Text { text: parent.parent.label; color: Theme.text; font.family: Theme.font; font.pixelSize: Theme.fontSize }
            Text { visible: text.length > 0; width: parent.width; text: parent.parent.hint; color: Theme.text2; wrapMode: Text.WordWrap; font.family: Theme.font; font.pixelSize: Theme.smallSize }
        }
        Item {
            id: holder
            anchors.right: parent.right
            anchors.rightMargin: 16
            anchors.verticalCenter: parent.verticalCenter
            width: childrenRect.width
            height: childrenRect.height
        }
    }
    component Section: Text {
        Layout.topMargin: 16
        color: Theme.text
        font.family: Theme.font
        font.pixelSize: Theme.fontSize
        font.weight: Font.DemiBold
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0
        CommandBar { Layout.fillWidth: true; title: "Settings" }
        Flickable {
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            contentHeight: col.implicitHeight + 40
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ScrollBar {}
            ColumnLayout {
                id: col
                x: 20
                width: Math.min(900, parent.width - 40)
                spacing: 4

                Section { text: "App theme"; Layout.topMargin: 0 }
                SettingRow {
                    label: "App theme"
                    Choice {
                        options: [{ text: "Use system setting", value: "system" }, { text: "Light", value: "light" }, { text: "Dark", value: "dark" }]
                        value: page.s.theme
                        onPicked: (v) => page.s.theme = v
                    }
                }

                Section { text: "Default start page" }
                SettingRow {
                    label: "Default start page"
                    hint: "Choose which page opens when Nakazora Monitor starts"
                    Choice {
                        options: [{ text: "Processes", value: "processes" }, { text: "Performance", value: "performance" }, { text: "App history", value: "history" },
                                  { text: "Startup apps", value: "startup" }, { text: "Users", value: "users" }, { text: "Details", value: "details" }, { text: "Services", value: "services" }]
                        value: page.s.startPage
                        onPicked: (v) => page.s.startPage = v
                    }
                }

                Section { text: "Real time update speed" }
                SettingRow {
                    label: "Real time update speed"
                    hint: "How often the numbers are read again. Paused freezes everything until you change it back."
                    Choice {
                        options: [{ text: "High (0.5 seconds)", value: 500 }, { text: "Normal (1 second)", value: 1000 }, { text: "Low (4 seconds)", value: 4000 }, { text: "Paused", value: 0 }]
                        value: page.s.updateSpeed
                        onPicked: (v) => { page.s.updateSpeed = v; controller.intervalMs = v }
                    }
                }

                Section { text: "Memory" }
                SettingRow {
                    label: "The Memory column shows"
                    hint: "Own memory is what only that app uses (like Task Manager's private working set). Fair share splits shared libraries between the apps that use them, so the rows add up to the RAM in use. Resident matches btop's RES and counts shared libraries in every app."
                    Choice {
                        options: [{ text: "Own memory", value: "private" }, { text: "Fair share (PSS)", value: "pss" }, { text: "Resident (like btop)", value: "rss" }]
                        value: page.s.memoryKind
                        onPicked: (v) => {
                            page.s.memoryKind = v
                            processModel.memoryKind = v
                            detailsModel.memoryKind = v
                            usersModel.memoryKind = v
                        }
                    }
                }

                Section { text: "Other options" }
                SettingRow {
                    label: "Ask me before applying Efficiency mode"
                    Toggle { checked: page.s.askEfficiency; onToggled: (on) => page.s.askEfficiency = on }
                }
                SettingRow {
                    label: "Group processes by type"
                    hint: "Apps, background processes and system processes in separate sections on the Processes page"
                    Toggle {
                        checked: processModel.groupByType
                        onToggled: (on) => { processModel.groupByType = on; page.s.groupByType = on }
                    }
                }

                Item { Layout.preferredHeight: 12 }
                Rectangle {
                    Layout.preferredWidth: resetText.implicitWidth + 32
                    Layout.preferredHeight: 32
                    radius: 4
                    color: resetArea.containsMouse ? Theme.hover : Theme.inputBg
                    border.color: Theme.inputBorder
                    Text { id: resetText; anchors.centerIn: parent; text: "Reset all settings to default"; color: Theme.text; font.family: Theme.font; font.pixelSize: Theme.fontSize }
                    MouseArea {
                        id: resetArea
                        anchors.fill: parent
                        hoverEnabled: true
                        onClicked: dialogs.confirm("Reset all settings to default?", "Every setting on this page goes back to how it was when Nakazora Monitor was first installed.", "Reset", () => {
                            page.s.theme = "system"; page.s.startPage = "processes"; page.s.updateSpeed = 1000; controller.intervalMs = 1000
                            page.s.memoryKind = "private"; processModel.memoryKind = "private"; detailsModel.memoryKind = "private"; usersModel.memoryKind = "private"
                            page.s.askEfficiency = true; page.s.groupByType = true; processModel.groupByType = true
                            page.s.processColumns = "status,cpu,mem,disk,net,gpu,gpuMem"; page.s.detailsColumns = "pid,status,user,cpu,mem,description"
                            page.s.startupColumns = "publisher,status,impact"; page.s.navExpanded = true
                        })
                    }
                }

                Section { text: "About" }
                Text {
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    color: Theme.text2
                    font.family: Theme.font
                    font.pixelSize: Theme.smallSize
                    text: "Nakazora Monitor " + Qt.application.version + ". Icons: Fluent UI System Icons (MIT licence). Font: Selawik (SIL Open Font Licence). "
                        + "Network per process counts TCP only: Linux has no per-process UDP counters a normal user can read."
                }
            }
        }
    }
    PopupMenu { id: menu }
}
