import QtQuick
import QtQuick.Layouts
import Quickshell
import qs
import qs.components
import qs.services
import "../controls"

ColumnLayout {
    spacing: 12
    // seconds only when the clock shows them (a custom format can too, like the bar's own clock):
    // the preview and the date style labels follow it
    SystemClock { id: nowClock; precision: Config.s.showSeconds || /s/.test(Config.s.clockCustom) ? SystemClock.Seconds : SystemClock.Minutes }
    Group {
        Choice {
            label: "Top bar"
            sub: "Off = nothing at rest; it still pops out for notifications, volume and panels."
            key: "barMode"
            options: [{ label: "Off", value: "off" }, { label: "Notch", value: "notch" }, { label: "Island", value: "island" }]
        }
        Choice {
            label: "Workspaces"
            key: "wsStyle"
            options: [{ label: "Dots", value: "dots" }, { label: "1 2 3", value: "numbers" }, { label: "一 二 三", value: "japanese" }]
        }
        Toggle { label: "Show workspaces"; key: "showWorkspaces" }
        SettingRow {
            id: showOnRow
            label: "Show on"
            sub: "The island and dock appear on this monitor only. If it's unplugged they show on every screen."
            implicitHeight: Math.max(64, showOnLabel.implicitHeight + 20)   // room for its description, like the other rows
            RowLabel {
                id: showOnLabel
                anchors.left: parent.left; anchors.leftMargin: 14; anchors.verticalCenter: parent.verticalCenter
                width: parent.width - showOn.width - 46
                label: showOnRow.label
                sub: showOnRow.sub
            }
            Dropdown {
                id: showOn
                anchors.right: parent.right; anchors.rightMargin: 14; anchors.verticalCenter: parent.verticalCenter
                width: 220
                options: [{ value: "", label: "Every screen" }, ...Quickshell.screens.map(sc => ({ value: sc.name, label: sc.name + (sc.model ? "  ·  " + sc.model : "") }))]
                    .concat(Config.s.barScreen && !Quickshell.screens.some(sc => sc.name === Config.s.barScreen) ? [{ value: Config.s.barScreen, label: Config.s.barScreen + " (not connected)" }] : [])
                current: Config.s.barScreen
                onPicked: v => Config.s.barScreen = v
            }
        }
        Toggle { label: "Hide for full-screen windows"; sub: "Games and full-screen videos: the bar gets out of the way and comes back after; panels, volume and notifications still show over them. Off = the bar stays visible over full-screen apps. Maximized windows change nothing."; key: "hideOnFullscreen" }
    }
    Group {
        Range { label: "Bar height"; key: "barHeight"; from: 26; to: 48; unit: "px" }
        Range { label: "Minimum width"; key: "collapsedWidth"; from: 100; to: 900; unit: "px" }
        Range { label: "Corner roundness"; keywords: "radius rounding"; key: "barRadius"; from: 0; to: 24; unit: "px" }
        Range { label: "Gap from the screen edge (island)"; key: "gap"; from: 0; to: 30; unit: "px" }
    }
    Group {
        SettingRow {
            id: popupRow
            label: "Volume & brightness pop-up"
            sub: "The bar turns into a slider: drag or scroll on it. Brightness keys change the monitor the mouse is on (DDC/CI)."
            implicitHeight: Math.max(52, popupLabel.implicitHeight + 20)
            RowLabel { id: popupLabel; anchors.left: parent.left; anchors.leftMargin: 14; anchors.verticalCenter: parent.verticalCenter; width: parent.width - 28
                label: popupRow.label; sub: popupRow.sub }
        }
    }
    Group {
        title: "Clock & date"
        // live preview of the bar clock with the current settings (left out of search results)
        SettingRow {
            hit: !SettingsSearch.active
            implicitHeight: 52
            Rectangle {
                anchors.centerIn: parent
                width: prev.implicitWidth + 40
                height: 34
                radius: 17
                color: Theme.island
                Txt {
                    id: prev
                    anchors.centerIn: parent
                    text: Qt.formatDateTime(nowClock.date, Clock.barFormat) + (Config.s.showDate ? "  ·  " + Qt.formatDateTime(nowClock.date, Clock.dateFormat) : "")
                    font.pixelSize: Config.s.clockSize
                    font.weight: Config.s.clockWeight
                    font.features: { "tnum": 1 }
                }
            }
        }
        Toggle { label: "24-hour clock"; key: "use24h" }
        Toggle { label: "Show seconds"; sub: "Redraws the bar every second (slightly more CPU)."; key: "showSeconds" }
        Toggle { label: "Leading zero"; sub: "09:05 instead of 9:05"; key: "leadingZero" }
        Choice {
            label: "AM / PM"
            sub: "12-hour clock only"
            key: "ampm"
            enabled: !Config.s.use24h
            opacity: enabled ? 1 : 0.45
            options: [{ label: "am", value: "lower" }, { label: "AM", value: "upper" }, { label: "Hidden", value: "hidden" }]
        }
    }
    Group {
        Toggle { label: "Show the date on the bar"; key: "showDate" }
        Choice {
            label: "Date style"
            key: "dateFormat"
            enabled: Config.s.showDate
            opacity: enabled ? 1 : 0.45
            options: [
                { label: Qt.formatDate(nowClock.date, "ddd d MMM"), value: "ddd d MMM" },
                { label: Qt.formatDate(nowClock.date, "d/M"), value: "d/M" },
                { label: Qt.formatDate(nowClock.date, "dddd"), value: "dddd" }
            ]
        }
    }
    Group {
        Range { label: "Clock size"; key: "clockSize"; from: 11; to: 22; unit: "px" }
        Choice {
            label: "Clock weight"
            key: "clockWeight"
            options: [{ label: "Regular", value: 400 }, { label: "Medium", value: 500 }, { label: "Semibold", value: 600 }, { label: "Bold", value: 700 }]
        }
        TextSetting { label: "Custom format (overrides the above, e.g. HH:mm:ss)"; keywords: "clock"; key: "clockCustom" }
    }
    Group {
        Choice {
            label: "Week starts on"
            sub: "Calendar"
            key: "weekStart"
            options: [{ label: "Monday", value: "monday" }, { label: "Sunday", value: "sunday" }]
        }
        Toggle { label: "Week numbers"; sub: "Calendar, ISO numbering"; key: "weekNumbers" }
    }
}
