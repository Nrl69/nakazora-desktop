import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts

// All dialogs, drawn inside the window over a dimmed backdrop (WinUI ContentDialog look): nothing behind is clickable
// while one is open, Escape or Cancel closes it.
Item {
    id: root
    visible: current !== ""
    property string current: ""
    property string title
    property string message
    property string primaryText: "OK"
    property bool danger: false
    property var onPrimary: null
    property var subject: ({})
    property var cpus: []
    property var props: ({})

    function close() { current = ""; onPrimary = null }
    function show(kind, t, m, primary, action) {
        title = t; message = m; primaryText = primary; onPrimary = action; current = kind
        if (kind === "run") Qt.callLater(() => { runField.forceActiveFocus(); runField.selectAll() })
        else Qt.callLater(() => box.forceActiveFocus())
    }
    function error(text) { danger = false; show("message", "Nakazora Monitor", text, "OK", null) }
    function confirm(t, m, primary, action) { danger = false; show("confirm", t, m, primary, action) }
    function runNewTask() { danger = false; show("run", "Create new task", "Type the name of a program, and Nakazora Monitor will start it for you.", "OK", null) }
    function confirmEnd(name, tree, action) {
        danger = true
        if (tree)
            show("confirm", "Do you want to end the process tree of \"" + name + "\"?",
                 "If open programs or processes are associated with this process tree, they will close and you will lose any unsaved data. If you end a system process, it might result in system instability.", "End process tree", action)
        else
            show("confirm", "Do you want to end \"" + name + "\"?",
                 "If an open program is associated with this process, it will close and you will lose any unsaved data. If you end a system process, it might result in system instability.", "End process", action)
    }
    function confirmPriority(name, level, action) {
        danger = level === 0
        const names = ["Realtime", "High", "Above normal", "Normal", "Below normal", "Low"]
        let m = "Changing the priority of certain processes could cause system instability."
        if (level === 0)
            m += " Realtime runs it ahead of almost everything else, including your desktop: a busy realtime program can freeze the whole PC."
        show("confirm", "Do you want to change the priority of \"" + name + "\" to " + names[level] + "?", m, "Change priority", action)
    }
    function confirmEfficiency(name, action) {
        danger = false
        show("efficiency", "Turn on Efficiency mode?",
             "Efficiency mode gives \"" + name + "\" the lowest CPU priority and lets it use the disk only when nothing else needs it. It may run more slowly.", "Turn on Efficiency mode", action)
    }
    function affinity(r) {
        subject = r
        const a = actions.affinity(r.pid)
        cpus = a
        danger = false
        show("affinity", "Processor affinity", "Which processors are allowed to run \"" + r.name + "\"?", "OK", () => {
            const e = actions.setAffinity(subject.pid, subject.start, cpus)
            if (e.length) Qt.callLater(() => error(e))
        })
    }
    function properties(r) {
        subject = r
        props = actions.properties(r.pid, r.start)
        danger = false
        show("properties", r.name + " Properties", "", "OK", null)
    }

    Rectangle { anchors.fill: parent; color: Qt.rgba(0, 0, 0, 0.45) }
    MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; onWheel: (w) => w.accepted = true }

    Rectangle {
        id: box
        anchors.centerIn: parent
        width: root.current === "properties" ? 560 : root.current === "affinity" ? 460 : 480
        height: content.implicitHeight + footer.height
        radius: 8
        color: Theme.dark ? "#2b2b2b" : "#ffffff"
        border.color: Theme.menuBorder
        focus: true
        Keys.onEscapePressed: root.close()
        Keys.onReturnPressed: primaryBtn.activate()

        ColumnLayout {
            id: content
            width: parent.width
            spacing: 12
            Item { Layout.preferredHeight: 12 }
            Text {
                Layout.fillWidth: true
                Layout.leftMargin: 24; Layout.rightMargin: 24
                text: root.title
                wrapMode: Text.WordWrap
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: 20
                font.weight: Font.DemiBold
            }
            Text {
                visible: root.message.length > 0
                Layout.fillWidth: true
                Layout.leftMargin: 24; Layout.rightMargin: 24
                text: root.message
                wrapMode: Text.WordWrap
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: Theme.fontSize
            }
            // run new task
            RowLayout {
                visible: root.current === "run"
                Layout.fillWidth: true
                Layout.leftMargin: 24; Layout.rightMargin: 24
                spacing: 10
                Text { text: "Open:"; color: Theme.text; font.family: Theme.font; font.pixelSize: Theme.fontSize }
                Rectangle {
                    Layout.fillWidth: true
                    height: 32
                    radius: 4
                    color: Theme.inputBg
                    border.color: runField.activeFocus ? Theme.accent : Theme.inputBorder
                    TextInput {
                        id: runField
                        anchors.fill: parent
                        anchors.leftMargin: 10; anchors.rightMargin: 10
                        verticalAlignment: TextInput.AlignVCenter
                        color: Theme.text
                        selectionColor: Theme.accentStrong
                        font.family: Theme.font
                        font.pixelSize: Theme.fontSize
                        clip: true
                        selectByMouse: true
                        Keys.onReturnPressed: primaryBtn.activate()
                        Keys.onEscapePressed: root.close()
                    }
                }
            }
            // efficiency: don't ask again
            Row {
                visible: root.current === "efficiency"
                Layout.leftMargin: 24
                spacing: 8
                Rectangle {
                    id: askBox
                    property bool checked: false
                    width: 18; height: 18; radius: 3
                    color: checked ? Theme.accent : "transparent"
                    border.color: checked ? Theme.accent : Theme.text2
                    Image { anchors.centerIn: parent; visible: askBox.checked; width: 12; height: 12; sourceSize: Qt.size(12, 12); source: Theme.icon("checkmark_regular", Theme.accentText) }
                    MouseArea { anchors.fill: parent; onClicked: askBox.checked = !askBox.checked }
                }
                Text { text: "Don't ask me again"; color: Theme.text; font.family: Theme.font; font.pixelSize: Theme.fontSize }
            }
            // affinity
            Flow {
                visible: root.current === "affinity"
                Layout.fillWidth: true
                Layout.leftMargin: 24; Layout.rightMargin: 24
                spacing: 6
                Repeater {
                    model: root.current === "affinity" ? root.cpus.length + 1 : 0
                    Row {
                        required property int index
                        readonly property bool all: index === 0
                        readonly property bool on: all ? root.cpus.every(x => x) : !!root.cpus[index - 1]
                        width: all ? 400 : 96
                        spacing: 8
                        Rectangle {
                            width: 18; height: 18; radius: 3
                            color: parent.on ? Theme.accent : "transparent"
                            border.color: parent.on ? Theme.accent : Theme.text2
                            Image { anchors.centerIn: parent; visible: parent.parent.on; width: 12; height: 12; sourceSize: Qt.size(12, 12); source: Theme.icon("checkmark_regular", Theme.accentText) }
                            MouseArea {
                                anchors.fill: parent
                                onClicked: {
                                    const c = root.cpus.slice()
                                    if (parent.parent.all) { const v = !parent.parent.on; for (let i = 0; i < c.length; ++i) c[i] = v }
                                    else c[parent.parent.index - 1] = !c[parent.parent.index - 1]
                                    root.cpus = c
                                }
                            }
                        }
                        Text { text: parent.all ? "<All Processors>" : "CPU " + (parent.index - 1); color: Theme.text; font.family: Theme.font; font.pixelSize: Theme.fontSize }
                    }
                }
            }
            // properties
            GridLayout {
                visible: root.current === "properties"
                Layout.fillWidth: true
                Layout.leftMargin: 24; Layout.rightMargin: 24
                columns: 2
                columnSpacing: 16
                rowSpacing: 6
                Repeater {
                    model: root.current === "properties" ? [
                        ["Name", root.subject.name], ["PID", String(root.subject.pid)], ["User", root.subject.user || root.subject.userName || ""],
                        ["Program", root.props.exe || ""], ["Command line", root.props.cmdline || ""], ["Working folder", root.props.cwd || ""],
                        ["Started", root.props.started || ""], ["Parent PID", String(root.props.parent || "")], ["Open files", String(root.props.handles || "")],
                        ["Control group", root.props.cgroup || ""]
                    ] : []
                    delegate: Item {
                        required property var modelData
                        Layout.columnSpan: 2
                        Layout.fillWidth: true
                        implicitHeight: Math.max(k.implicitHeight, v.implicitHeight)
                        Text { id: k; width: 120; text: modelData[0]; color: Theme.text2; font.family: Theme.font; font.pixelSize: Theme.smallSize }
                        TextEdit {
                            id: v
                            x: 130
                            width: parent.width - 130
                            text: modelData[1]
                            readOnly: true
                            selectByMouse: true
                            wrapMode: TextEdit.WrapAnywhere
                            color: Theme.text
                            font.family: Theme.font
                            font.pixelSize: Theme.smallSize
                        }
                    }
                }
            }
            Item { Layout.preferredHeight: 12 }
        }

        // footer band with the buttons, like a ContentDialog
        Rectangle {
            id: footer
            anchors.bottom: parent.bottom
            width: parent.width
            height: 80
            radius: 8
            color: Theme.dark ? "#202020" : "#f3f3f3"
            Rectangle { width: parent.width; height: 8; color: parent.color } // square top corners
            Rectangle { width: parent.width; height: 1; color: Theme.menuBorder }
            Row {
                anchors.right: parent.right
                anchors.rightMargin: 24
                anchors.verticalCenter: parent.verticalCenter
                spacing: 8
                Rectangle {
                    id: primaryBtn
                    function activate() {
                        const act = root.onPrimary
                        const kind = root.current
                        if (kind === "run") {
                            const e = actions.runCommand(runField.text)
                            if (e.length) { root.message = e; return }
                            runField.text = ""
                        }
                        if (kind === "efficiency" && askBox.checked)
                            win.appSettings.askEfficiency = false
                        root.close()
                        if (act) act()
                    }
                    width: Math.max(120, pt.implicitWidth + 32)
                    height: 32
                    radius: 4
                    color: root.danger ? (Theme.dark ? "#c42b1c" : "#c42b1c") : Theme.accent
                    opacity: pArea.pressed ? 0.85 : pArea.containsMouse ? 0.92 : 1
                    Text { id: pt; anchors.centerIn: parent; text: root.primaryText; color: root.danger ? "#ffffff" : Theme.accentText; font.family: Theme.font; font.pixelSize: Theme.fontSize }
                    MouseArea { id: pArea; anchors.fill: parent; hoverEnabled: true; onClicked: primaryBtn.activate() }
                }
                Rectangle {
                    visible: root.current !== "message" && root.current !== "properties"
                    width: Math.max(120, ct.implicitWidth + 32)
                    height: 32
                    radius: 4
                    color: cArea.containsMouse ? Theme.hover : Theme.inputBg
                    border.color: Theme.inputBorder
                    Text { id: ct; anchors.centerIn: parent; text: "Cancel"; color: Theme.text; font.family: Theme.font; font.pixelSize: Theme.fontSize }
                    MouseArea { id: cArea; anchors.fill: parent; hoverEnabled: true; onClicked: root.close() }
                }
            }
        }
    }
}
