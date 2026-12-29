pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Widgets
import qs
import qs.components
import qs.services

// Hover state.
//  Something playing: now playing on the left, the clock on the right.
//  Nothing playing: day/date and the next reminders on the left; the clock in the middle; CPU / RAM / disk
//  bars on the right. The bars
//  are sampled every 5 s, only while this card is open, and don't animate (one redraw per sample).
Item {
    id: root
    readonly property var player: Media.active

    SystemClock {
        id: clock
        precision: SystemClock.Minutes
    }

    // ── something playing ────────────────────────────
    RowLayout {
        visible: root.player !== null
        anchors.fill: parent
        anchors.margins: 10
        anchors.rightMargin: 22
        spacing: 16

        MediaCard {
            Layout.fillWidth: true
            Layout.fillHeight: true
            player: root.player
        }
        Txt {
            text: Qt.formatDateTime(clock.date, Clock.shortFormat)
            font.pixelSize: Config.s.use24h ? 30 : 26
            font.weight: Font.DemiBold
            font.features: { "tnum": 1 }
        }
    }

    // ── nothing playing ──────────────────────────────
    Item {
        visible: root.player === null
        anchors.fill: parent
        anchors.margins: 14
        anchors.leftMargin: 22
        anchors.rightMargin: 22

        // left: day, date and what's coming up
        Item {
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            anchors.right: centre.left
            anchors.rightMargin: 16
            ColumnLayout {
                anchors.fill: parent
                spacing: 2
                Txt { text: Qt.formatDateTime(clock.date, "dddd"); font.pixelSize: 18; font.weight: Font.DemiBold }
                Txt { text: Qt.formatDateTime(clock.date, "MMMM d"); color: Theme.subtext }
                Item { Layout.fillHeight: true }
                Txt { text: "Up next"; font.pixelSize: 10; font.weight: Font.DemiBold; color: Theme.subtext; font.capitalization: Font.AllUppercase; font.letterSpacing: 0.6 }
                Repeater {
                    model: root.player === null ? Reminders.upcoming(3, 7) : []
                    RowLayout {
                        id: up
                        required property var modelData
                        Layout.fillWidth: true
                        spacing: 6
                        Icon { text: Reminders.repeats(up.modelData.r) ? "repeat" : "notifications"; size: 13; color: Theme.primary }
                        Txt {
                            text: (root.sameDay(up.modelData.due, clock.date) ? "" : Qt.formatDateTime(up.modelData.due, "ddd") + " ") + Qt.formatDateTime(up.modelData.due, Clock.shortFormat)
                            font.pixelSize: 11; color: Theme.subtext; font.features: { "tnum": 1 }
                        }
                        Txt { text: up.modelData.r.text; font.pixelSize: 12; Layout.fillWidth: true }
                    }
                }
                Txt {
                    visible: Reminders.upcoming(1, 7).length === 0
                    text: "No reminders this week"
                    font.pixelSize: 12
                    color: Theme.subtext
                }
            }
        }

        // middle: the clock
        Txt {
            id: centre
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.verticalCenter: parent.verticalCenter
            text: Qt.formatDateTime(clock.date, Clock.shortFormat)
            font.pixelSize: Config.s.use24h ? 34 : 30
            font.weight: Font.DemiBold
            font.features: { "tnum": 1 }
        }

        // right: the system at a glance
        ColumnLayout {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            width: 150
            spacing: 10
            Repeater {
                model: root.stats
                ColumnLayout {
                    id: st
                    required property var modelData
                    Layout.fillWidth: true
                    spacing: 3
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6
                        Icon { text: st.modelData.icon; size: 13; color: Theme.subtext }
                        Txt { text: st.modelData.label; font.pixelSize: 11; color: Theme.subtext; Layout.fillWidth: true }
                        Txt { text: Math.round(st.modelData.v * 100) + "%"; font.pixelSize: 11; font.features: { "tnum": 1 } }
                    }
                    Rectangle {
                        Layout.fillWidth: true
                        height: 4
                        radius: 2
                        color: Theme.containerHigh
                        Rectangle {
                            width: parent.width * Math.min(1, st.modelData.v)
                            height: parent.height
                            radius: 2
                            color: Theme.primary
                        }
                    }
                }
            }
        }
    }

    readonly property var stats: [
        { icon: "memory", label: "CPU", v: (Perf.s.cpu ?? 0) / 100 },
        { icon: "memory_alt", label: "RAM", v: Perf.s.memTotal ? Perf.s.memUsed / Perf.s.memTotal : 0 },
        { icon: "hard_drive", label: "Disk", v: (Perf.s.disks ?? []).length ? Perf.s.disks[0].used / Perf.s.disks[0].size : 0 }
    ]
    function sameDay(a: date, b: date): bool {
        return a.getFullYear() === b.getFullYear() && a.getMonth() === b.getMonth() && a.getDate() === b.getDate();
    }
    // the stats only run while nothing plays and this card is open
    readonly property bool wantsStats: root.player === null
    onWantsStatsChanged: wantsStats ? Perf.users++ : Perf.users--
    Component.onCompleted: if (wantsStats) Perf.users++
    Component.onDestruction: if (wantsStats) Perf.users--

    MouseArea {
        anchors.fill: parent
        z: -1
        onClicked: Panels.toggle("control")
    }
}
