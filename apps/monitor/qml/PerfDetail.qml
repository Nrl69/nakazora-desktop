import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts
import NakazoraMonitor.Graph

// The right side of the Performance page: title and model, the big graph(s), the stats grid.
Flickable {
    id: detail
    property string kind: "cpu"
    property int index: 0
    property var menu
    property bool logical: false        // CPU: one small graph per logical processor
    property bool kernelTimes: false
    clip: true
    contentHeight: body.implicitHeight + 24
    boundsBehavior: Flickable.StopAtBounds
    ScrollBar.vertical: ScrollBar {}

    readonly property var disk: perf.disks[index] || ({})
    readonly property var net: perf.nets[index] || ({})
    readonly property color tone: kind === "cpu" ? Theme.cpuColor : kind === "memory" ? Theme.memColor : kind === "disk" ? Theme.diskColor : kind === "net" ? Theme.netColor : Theme.gpuColor

    function netScaleText(kbps) {
        if (kbps >= 1000000) return (kbps / 1000000).toFixed(kbps % 1000000 ? 1 : 0) + " Gbps"
        if (kbps >= 1000) return (kbps / 1000).toFixed(kbps % 1000 ? 1 : 0) + " Mbps"
        return kbps.toFixed(0) + " Kbps"
    }
    function rateScaleText(kbs) {
        if (kbs >= 1048576) return (kbs / 1048576).toFixed(0) + " GB/s"
        if (kbs >= 1024) return (kbs / 1024).toFixed(kbs >= 10240 ? 0 : 1) + " MB/s"
        return kbs.toFixed(0) + " KB/s"
    }

    component Stat: Column {
        property string label
        property string value
        property bool big: true
        visible: value.length > 0
        spacing: 0
        Text { text: parent.label; color: Theme.text2; font.family: Theme.font; font.pixelSize: Theme.smallSize }
        Text { text: parent.value; color: Theme.text; font.family: Theme.font; font.pixelSize: parent.big ? 20 : Theme.fontSize; font.weight: parent.big ? Font.DemiBold : Font.Normal }
    }
    component KV: Row {
        property string label
        property string value
        visible: value.length > 0
        spacing: 12
        Text { width: 150; text: parent.label + ":"; color: Theme.text2; font.family: Theme.font; font.pixelSize: Theme.smallSize; elide: Text.ElideRight }
        Text { text: parent.value; color: Theme.text; font.family: Theme.font; font.pixelSize: Theme.smallSize }
    }
    component Caption: Item {
        property string leftText
        property string rightText
        width: parent ? parent.width : 0
        height: 18
        Text { text: parent.leftText; color: Theme.text2; font.family: Theme.font; font.pixelSize: Theme.smallSize }
        Text { anchors.right: parent.right; text: parent.rightText; color: Theme.text2; font.family: Theme.font; font.pixelSize: Theme.smallSize }
    }

    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.RightButton
        onClicked: (m) => {
            const items = []
            if (detail.kind === "cpu") {
                items.push({ text: "Change graph to", submenu: [
                    { text: "Overall utilization", checked: !detail.logical, action: () => detail.logical = false },
                    { text: "Logical processors", checked: detail.logical, action: () => detail.logical = true }
                ] })
                items.push({ text: "Show kernel times", checked: detail.kernelTimes, action: () => detail.kernelTimes = !detail.kernelTimes })
                items.push({ separator: true })
            }
            items.push({ text: "Copy", icon: "copy_regular", action: () => actions.copyText(perf.summaryText(detail.kind, detail.index)) })
            detail.menu.openAt(detail, m.x, m.y - detail.contentY, items)
        }
    }

    ColumnLayout {
        id: body
        x: 20
        y: 4
        width: detail.width - 40
        spacing: 8

        // title row: name left, model right
        Item {
            Layout.fillWidth: true
            implicitHeight: 40
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: detail.kind === "cpu" ? "CPU" : detail.kind === "memory" ? "Memory" : detail.kind === "disk" ? (detail.disk.title || "") : detail.kind === "net" ? (detail.net.kind || "") : "GPU"
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: 26
                font.weight: Font.DemiBold
            }
            Text {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                width: Math.min(implicitWidth, parent.width * 0.6)
                horizontalAlignment: Text.AlignRight
                elide: Text.ElideLeft
                text: detail.kind === "cpu" ? (perf.cpu.name || "") : detail.kind === "memory" ? (perf.memory.totalText || "") : detail.kind === "disk" ? (detail.disk.model || "") : detail.kind === "net" ? (detail.net.adapter || "") : (perf.gpu.name || "")
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: 16
            }
        }

        // ---------- CPU ----------
        Caption { visible: detail.kind === "cpu"; Layout.fillWidth: true; leftText: detail.logical ? "% Utilization over 60 seconds" : "% Utilization"; rightText: "100%" }
        LineGraph {
            visible: detail.kind === "cpu" && !detail.logical
            Layout.fillWidth: true
            Layout.preferredHeight: Math.max(220, detail.height * 0.45)
            values: perf.cpu.history || []
            values2: detail.kernelTimes ? (perf.cpu.kernelHistory || []) : []
            points: perf.points
            maxValue: 100
            color: Theme.cpuColor
        }
        GridLayout {
            visible: detail.kind === "cpu" && detail.logical
            Layout.fillWidth: true
            readonly property int n: (perf.cpu.coreHistories || []).length
            columns: Math.max(1, Math.ceil(Math.sqrt(n * 2)))
            columnSpacing: 4
            rowSpacing: 4
            Repeater {
                model: detail.kind === "cpu" && detail.logical ? perf.cpu.coreHistories : []
                LineGraph {
                    required property var modelData
                    Layout.fillWidth: true
                    Layout.preferredHeight: Math.max(60, detail.height * 0.45 / Math.ceil(parent.n / parent.columns))
                    values: modelData
                    points: perf.points
                    maxValue: 100
                    color: Theme.cpuColor
                }
            }
        }
        Caption { visible: detail.kind === "cpu"; Layout.fillWidth: true; leftText: "60 seconds"; rightText: "0" }
        RowLayout {
            visible: detail.kind === "cpu"
            Layout.fillWidth: true
            spacing: 40
            GridLayout {
                columns: 3
                columnSpacing: 28
                rowSpacing: 10
                Layout.alignment: Qt.AlignTop
                Stat { label: "Utilization"; value: perf.cpu.utilizationText || "" }
                Stat { label: "Speed"; value: perf.cpu.speedText || "" }
                Item { width: 1; height: 1 }
                Stat { label: "Processes"; value: String(perf.cpu.processes || 0) }
                Stat { label: "Threads"; value: String(perf.cpu.threads || 0) }
                Stat { label: "Handles"; value: String(perf.cpu.handles || 0) }
                Stat { label: "Up time"; value: perf.cpu.uptime || "" }
            }
            Column {
                Layout.alignment: Qt.AlignTop
                spacing: 4
                KV { label: "Base speed"; value: perf.cpu.baseSpeedText || "" }
                KV { label: "Sockets"; value: String(perf.cpu.sockets || "") }
                KV { label: "Cores"; value: String(perf.cpu.cores || "") }
                KV { label: "Logical processors"; value: String(perf.cpu.logical || "") }
                KV { label: "Virtualization"; value: perf.cpu.virtualization || "" }
                KV { label: "L1 cache"; value: perf.cpu.l1 || "" }
                KV { label: "L2 cache"; value: perf.cpu.l2 || "" }
                KV { label: "L3 cache"; value: perf.cpu.l3 || "" }
            }
        }

        // ---------- Memory ----------
        Caption { visible: detail.kind === "memory"; Layout.fillWidth: true; leftText: "Memory usage"; rightText: perf.memory.usableText || "" }
        LineGraph {
            visible: detail.kind === "memory"
            Layout.fillWidth: true
            Layout.preferredHeight: Math.max(200, detail.height * 0.36)
            values: perf.memory.history || []
            points: perf.points
            maxValue: 100
            color: Theme.memColor
        }
        Caption { visible: detail.kind === "memory"; Layout.fillWidth: true; leftText: "60 seconds"; rightText: "0" }
        Caption { visible: detail.kind === "memory"; Layout.fillWidth: true; leftText: "Memory composition"; rightText: "" }
        Rectangle { // In use | Modified | Standby | Free
            visible: detail.kind === "memory"
            Layout.fillWidth: true
            Layout.preferredHeight: 44
            color: "transparent"
            border.color: Theme.memColor
            Row {
                anchors.fill: parent
                anchors.margins: 1
                Repeater {
                    model: [
                        { f: perf.memory.compInUse || 0, a: 0.55, tip: "In use: " + (perf.memory.compInUseText || "") },
                        { f: perf.memory.compModified || 0, a: 0.38, tip: "Modified: " + (perf.memory.compModifiedText || "") },
                        { f: perf.memory.compStandby || 0, a: 0.16, tip: "Standby: " + (perf.memory.compStandbyText || "") },
                        { f: perf.memory.compFree || 0, a: 0.0, tip: "Free: " + (perf.memory.compFreeText || "") }
                    ]
                    Rectangle {
                        required property var modelData
                        height: parent.height
                        width: Math.max(0, (parent.width) * modelData.f)
                        color: Qt.rgba(Theme.memColor.r, Theme.memColor.g, Theme.memColor.b, modelData.a)
                        border.color: Qt.rgba(Theme.memColor.r, Theme.memColor.g, Theme.memColor.b, 0.6)
                        border.width: modelData.f > 0.005 ? 1 : 0
                        ToolTip.visible: tipArea.containsMouse
                        ToolTip.text: modelData.tip
                        MouseArea { id: tipArea; anchors.fill: parent; hoverEnabled: true }
                    }
                }
            }
        }
        RowLayout {
            visible: detail.kind === "memory"
            Layout.fillWidth: true
            spacing: 40
            GridLayout {
                columns: 2
                columnSpacing: 28
                rowSpacing: 10
                Layout.alignment: Qt.AlignTop
                Stat { label: "In use (Compressed)"; value: (perf.memory.inUseText || "") + " (" + (perf.memory.compressedText || "0") + ")" }
                Stat { label: "Available"; value: perf.memory.availableText || "" }
                Stat { label: "Committed"; value: perf.memory.committedText || "" }
                Stat { label: "Cached"; value: perf.memory.cachedText || "" }
                Stat { label: "Kernel (reclaimable)"; value: perf.memory.kernelReclaimText || ""; big: false }
                Stat { label: "Kernel (in use)"; value: perf.memory.kernelUsedText || ""; big: false }
            }
            Column {
                Layout.alignment: Qt.AlignTop
                spacing: 4
                KV { label: "Swap (zram)"; value: perf.memory.swapText || "" }
                KV { label: "Compressed data"; value: perf.memory.compressedOrigText || "" }
                KV { label: "Hardware reserved"; value: perf.memory.hardwareReservedText || "" }
            }
        }

        // ---------- Disk ----------
        Caption { visible: detail.kind === "disk"; Layout.fillWidth: true; leftText: "Active time"; rightText: "100%" }
        LineGraph {
            visible: detail.kind === "disk"
            Layout.fillWidth: true
            Layout.preferredHeight: Math.max(160, detail.height * 0.3)
            values: detail.disk.history || []
            points: perf.points
            maxValue: 100
            color: Theme.diskColor
        }
        Caption { visible: detail.kind === "disk"; Layout.fillWidth: true; leftText: "60 seconds"; rightText: "0" }
        Caption { visible: detail.kind === "disk"; Layout.fillWidth: true; leftText: "Disk transfer rate"; rightText: detail.rateScaleText(diskRate.scaleMax) }
        LineGraph {
            id: diskRate
            visible: detail.kind === "disk"
            Layout.fillWidth: true
            Layout.preferredHeight: Math.max(120, detail.height * 0.2)
            values: detail.disk.readHistory || []
            values2: detail.disk.writeHistory || []
            points: perf.points
            maxValue: 0
            color: Theme.diskColor
        }
        RowLayout {
            visible: detail.kind === "disk"
            Layout.fillWidth: true
            spacing: 40
            GridLayout {
                columns: 2
                columnSpacing: 28
                rowSpacing: 10
                Layout.alignment: Qt.AlignTop
                Stat { label: "Active time"; value: detail.disk.activeText || "" }
                Stat { label: "Average response time"; value: detail.disk.responseText || "" }
                Stat { label: "Read speed"; value: detail.disk.readText || "" }
                Stat { label: "Write speed"; value: detail.disk.writeText || "" }
            }
            Column {
                Layout.alignment: Qt.AlignTop
                spacing: 4
                KV { label: "Capacity"; value: detail.disk.capacityText || "" }
                KV { label: "Formatted"; value: detail.disk.formattedText || "" }
                KV { label: "System disk"; value: detail.disk.system || "" }
                KV { label: "Page file"; value: detail.disk.pageFile || "" }
                KV { label: "Type"; value: detail.disk.type || "" }
                KV { label: "Device"; value: detail.disk.dev ? "/dev/" + detail.disk.dev : "" }
            }
        }

        // ---------- Network ----------
        Caption { visible: detail.kind === "net"; Layout.fillWidth: true; leftText: "Throughput"; rightText: detail.netScaleText(netGraph.scaleMax) }
        LineGraph {
            id: netGraph
            visible: detail.kind === "net"
            Layout.fillWidth: true
            Layout.preferredHeight: Math.max(220, detail.height * 0.45)
            values: detail.net.rxHistory || []
            values2: detail.net.txHistory || []
            points: perf.points
            maxValue: 0
            color: Theme.netColor
        }
        Caption { visible: detail.kind === "net"; Layout.fillWidth: true; leftText: "60 seconds"; rightText: "0" }
        RowLayout {
            visible: detail.kind === "net"
            Layout.fillWidth: true
            spacing: 40
            Column {
                Layout.alignment: Qt.AlignTop
                spacing: 10
                Row {
                    spacing: 8
                    Rectangle { width: 2; height: 40; color: Theme.netColor; anchors.verticalCenter: parent.verticalCenter }
                    Stat { label: "Receive"; value: detail.net.receiveText || "" }
                }
                Row {
                    spacing: 8
                    Rectangle { // dashed marker for the dashed send line
                        width: 2; height: 40; color: "transparent"; anchors.verticalCenter: parent.verticalCenter
                        Column { spacing: 3; Repeater { model: 7; Rectangle { width: 2; height: 3; color: Theme.netColor } } }
                    }
                    Stat { label: "Send"; value: detail.net.sendText || "" }
                }
            }
            Column {
                Layout.alignment: Qt.AlignTop
                spacing: 4
                KV { label: "Adapter name"; value: detail.net.name || "" }
                KV { label: "DNS name"; value: detail.net.dnsName || "" }
                KV { label: "Connection type"; value: detail.net.kind || "" }
                KV { label: "Link speed"; value: detail.net.speedText || "" }
                KV { label: "IPv4 address"; value: detail.net.ipv4 || "" }
                KV { label: "IPv6 address"; value: detail.net.ipv6 || "" }
            }
        }

        // ---------- GPU ----------
        GridLayout {
            visible: detail.kind === "gpu"
            Layout.fillWidth: true
            columns: 2
            columnSpacing: 12
            rowSpacing: 4
            Repeater {
                model: [
                    { title: "3D / Compute", v: perf.gpu.history, t: perf.gpu.utilizationText },
                    { title: "Memory controller", v: perf.gpu.memCtlHistory, t: perf.gpu.memCtlText },
                    { title: "Video Encode", v: perf.gpu.encHistory, t: perf.gpu.encText },
                    { title: "Video Decode", v: perf.gpu.decHistory, t: perf.gpu.decText }
                ].filter(graph => graph.t)   // not every card tells all of them
                ColumnLayout {
                    required property var modelData
                    Layout.fillWidth: true
                    spacing: 2
                    Caption { Layout.fillWidth: true; leftText: modelData.title; rightText: modelData.t || "" }
                    LineGraph {
                        Layout.fillWidth: true
                        Layout.preferredHeight: Math.max(90, detail.height * 0.15)
                        values: modelData.v || []
                        points: perf.points
                        maxValue: 100
                        color: Theme.gpuColor
                    }
                }
            }
        }
        Caption { visible: detail.kind === "gpu"; Layout.fillWidth: true; leftText: "Dedicated GPU memory usage"; rightText: perf.gpu.memTotalText || "" }
        LineGraph {
            visible: detail.kind === "gpu"
            Layout.fillWidth: true
            Layout.preferredHeight: Math.max(80, detail.height * 0.12)
            values: perf.gpu.memHistory || []
            points: perf.points
            maxValue: 100
            color: Theme.gpuColor
        }
        RowLayout {
            visible: detail.kind === "gpu"
            Layout.fillWidth: true
            spacing: 40
            GridLayout {
                columns: 2
                columnSpacing: 28
                rowSpacing: 10
                Layout.alignment: Qt.AlignTop
                Stat { label: "Utilization"; value: perf.gpu.utilizationText || "" }
                Stat { label: "Dedicated GPU memory"; value: perf.gpu.memText || "" }
                Stat { label: "GPU Temperature"; value: perf.gpu.temperature || "" }
                Stat { label: "Power"; value: perf.gpu.power || ""; big: false }
            }
            Column {
                Layout.alignment: Qt.AlignTop
                spacing: 4
                KV { label: "Driver version"; value: perf.gpu.driver || "" }
                KV { label: "CUDA version"; value: perf.gpu.cuda || "" }
                KV { label: "Physical location"; value: perf.gpu.location || "" }
                KV { label: "Graphics clock"; value: perf.gpu.clock || "" }
                KV { label: "Memory clock"; value: perf.gpu.memClock || "" }
                KV { label: "Fan"; value: perf.gpu.fan || "" }
            }
        }
    }
}
