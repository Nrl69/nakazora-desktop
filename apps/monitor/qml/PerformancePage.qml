import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts
import NakazoraMonitor.Graph

// Left: one card per resource with a small live graph; right: the chosen resource in full (PerfDetail).
Item {
    id: page
    property bool active: false
    property string kind: "cpu"
    property int index: 0

    // which cards exist (kind + index) changes only when a disk or adapter comes or goes; the figures on each card are
    // looked up by the card itself, so the list isn't rebuilt (and its cards recreated) every second
    property var cards: []
    function cardKeys() {
        const list = [{ kind: "cpu", index: 0 }, { kind: "memory", index: 0 }]
        for (let i = 0; i < perf.disks.length; ++i) list.push({ kind: "disk", index: i })
        for (let i = 0; i < perf.nets.length; ++i) list.push({ kind: "net", index: i })
        if (perf.gpu.available) list.push({ kind: "gpu", index: 0 })
        return list
    }
    function refreshCards() {
        const k = cardKeys()
        if (JSON.stringify(k) !== JSON.stringify(cards))
            cards = k
    }
    Connections {
        target: perf
        function onUpdated() { page.refreshCards() }
    }
    Component.onCompleted: refreshCards()
    function cardData(kind, index) {
        if (kind === "cpu")
            return { title: "CPU", line: (perf.cpu.utilizationText || "") + "  " + (perf.cpu.speedText || ""), values: perf.cpu.history, color: Theme.cpuColor, max: 100 }
        if (kind === "memory")
            return { title: "Memory", line: (perf.memory.inUseText || "") + " (" + Math.round(perf.memory.percent || 0) + "%)", values: perf.memory.history, color: Theme.memColor, max: 100 }
        if (kind === "disk") {
            const d = perf.disks[index] || ({})
            return { title: d.title || "", line: (d.type || "") + "\n" + (d.activeText || ""), values: d.history, color: Theme.diskColor, max: 100 }
        }
        if (kind === "net") {
            const n = perf.nets[index] || ({})
            return { title: n.kind || "", line: (n.name || "") + "\nS: " + (n.sendText || "") + " R: " + (n.receiveText || ""), values: n.rxHistory, values2: n.txHistory, color: Theme.netColor, max: 0 }
        }
        return { title: "GPU 0", line: (perf.gpu.name || "") + "\n" + (perf.gpu.utilizationText || "") + "  " + (perf.gpu.memText || "") + (perf.gpu.temperature ? " (" + perf.gpu.temperature + ")" : ""), values: perf.gpu.history, color: Theme.gpuColor, max: 100 }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0
        CommandBar {
            id: cmd
            Layout.fillWidth: true
            title: "Performance"
            CmdButton { iconName: "add_circle_regular"; label: "Run new task"; onClicked: dialogs.runNewTask() }
            CmdButton {
                id: more
                iconName: "more_horizontal_regular"; label: ""
                onClicked: menu.openAt(more, 0, more.height, [
                    { text: "Copy", icon: "copy_regular", action: () => actions.copyText(perf.summaryText(page.kind, page.index)) }
                ])
            }
        }
        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 0
            ListView {
                id: cardList
                Layout.preferredWidth: 260
                Layout.fillHeight: true
                clip: true
                model: page.cards
                spacing: 2
                boundsBehavior: Flickable.StopAtBounds
                ScrollBar.vertical: ScrollBar {}
                delegate: Item {
                    id: card
                    required property var modelData
                    readonly property var d: page.cardData(modelData.kind, modelData.index)
                    readonly property bool cur: page.kind === modelData.kind && page.index === modelData.index
                    width: cardList.width - 12
                    x: 8
                    height: 72
                    Rectangle {
                        anchors.fill: parent
                        radius: 6
                        color: card.cur ? Theme.selected : carea.containsMouse ? Theme.hover : "transparent"
                    }
                    Rectangle { // selection pill
                        visible: card.cur
                        x: 0; anchors.verticalCenter: parent.verticalCenter
                        width: 3; height: 24; radius: 1.5
                        color: Theme.accent
                    }
                    LineGraph {
                        id: mini
                        x: 12
                        anchors.verticalCenter: parent.verticalCenter
                        width: 72; height: 48
                        values: card.d.values || []
                        values2: card.d.values2 || []
                        points: perf.points
                        maxValue: card.d.max
                        color: card.d.color
                        grid: false
                    }
                    Column {
                        anchors.left: mini.right
                        anchors.leftMargin: 12
                        anchors.right: parent.right
                        anchors.rightMargin: 6
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 2
                        Text {
                            width: parent.width
                            text: card.d.title
                            color: Theme.text
                            elide: Text.ElideRight
                            font.family: Theme.font
                            font.pixelSize: Theme.fontSize
                        }
                        Text {
                            width: parent.width
                            text: card.d.line
                            color: Theme.text2
                            elide: Text.ElideRight
                            maximumLineCount: 2
                            font.family: Theme.font
                            font.pixelSize: Theme.smallSize
                        }
                    }
                    MouseArea {
                        id: carea
                        anchors.fill: parent
                        hoverEnabled: true
                        onClicked: { page.kind = card.modelData.kind; page.index = card.modelData.index }
                    }
                }
            }
            PerfDetail {
                id: detail
                Layout.fillWidth: true
                Layout.fillHeight: true
                kind: page.kind
                index: page.index
                menu: menu
            }
        }
    }
    PopupMenu { id: menu }
}
