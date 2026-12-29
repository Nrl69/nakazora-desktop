pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell.Services.UPower
import qs
import qs.components
import qs.services
import "../controls"

ColumnLayout {
    spacing: 12
    Group {
        SettingRow {
            id: profRow
            label: "Power profile"
            sub: "Applies to the whole system (power-profiles-daemon)."
            keywords: "Saver Balanced Performance"
            implicitHeight: 70
            Column {
                anchors.left: parent.left; anchors.leftMargin: 14; anchors.verticalCenter: parent.verticalCenter
                width: parent.width - profSeg.width - 42
                Txt { text: profRow.label }
                Txt { text: PowerProfiles.degradationReason !== 0 ? "Performance limited: " + PerformanceDegradationReason.toString(PowerProfiles.degradationReason) : profRow.sub; font.pixelSize: 11; color: Theme.subtext; width: parent.width; wrapMode: Text.WordWrap }
            }
            Segmented {
                id: profSeg
                anchors.right: parent.right; anchors.rightMargin: 14; anchors.verticalCenter: parent.verticalCenter
                options: [
                    { label: "Saver", value: PowerProfile.PowerSaver, icon: "nest_eco_leaf" },
                    { label: "Balanced", value: PowerProfile.Balanced, icon: "balance" },
                    { label: "Performance", value: PowerProfile.Performance, icon: "bolt" }
                ]
                current: PowerProfiles.profile
                onPicked: v => PowerProfiles.profile = v
            }
        }
    }
    Group {
        SettingRow {
            id: awayRow
            label: "When you're away"
            sub: "Counted from the last key press or mouse move. Videos, games and Keep awake (control centre) pause it."
            keywords: "idle"
            implicitHeight: Math.max(52, awayLabel.implicitHeight + 20)
            RowLabel { id: awayLabel; anchors.left: parent.left; anchors.leftMargin: 14; anchors.verticalCenter: parent.verticalCenter; width: parent.width - 28
                label: awayRow.label; sub: awayRow.sub }
        }
        Repeater {
            model: [
                { label: "Lock the screen after", key: "idleLock", sub: "",
                  options: [{ label: "Never", value: 0 }, { label: "5 minutes", value: 300 }, { label: "10 minutes", value: 600 }, { label: "15 minutes", value: 900 }, { label: "30 minutes", value: 1800 }, { label: "1 hour", value: 3600 }] },
                { label: "Turn the screens off after", key: "idleScreenOff", sub: "",
                  options: [{ label: "Never", value: 0 }, { label: "5 minutes", value: 300 }, { label: "10 minutes", value: 600 }, { label: "15 minutes", value: 900 }, { label: "30 minutes", value: 1800 }, { label: "1 hour", value: 3600 }] },
                { label: "Suspend after", key: "idleSuspend", sub: "Locks first if locking is on.",
                  options: [{ label: "Never", value: 0 }, { label: "30 minutes", value: 1800 }, { label: "1 hour", value: 3600 }, { label: "2 hours", value: 7200 }] }
            ]
            SettingRow {
                id: ir
                required property var modelData
                label: ir.modelData.label
                sub: ir.modelData.sub
                keywords: "idle"
                hit: SettingsSearch.matches([ir.label, ir.sub, ir.keywords]) || awayRow.hit
                implicitHeight: ir.modelData.sub ? 64 : 56
                RowLabel { anchors.left: parent.left; anchors.leftMargin: 14; anchors.verticalCenter: parent.verticalCenter; width: parent.width - 240; label: ir.label; sub: ir.sub }
                Dropdown {
                    anchors.right: parent.right; anchors.rightMargin: 14; anchors.verticalCenter: parent.verticalCenter
                    width: 180
                    options: ir.modelData.options
                    current: Config.s[ir.modelData.key]
                    onPicked: v => Config.s[ir.modelData.key] = v
                }
            }
        }
    }
    Group {
        SettingRow {
            id: lowRow
            label: "Low battery warning"
            sub: "For a laptop's own battery. Warns again at 10 % and 5 %."
            keywords: "laptop charge"
            implicitHeight: 64
            RowLabel { anchors.left: parent.left; anchors.leftMargin: 14; anchors.verticalCenter: parent.verticalCenter; width: parent.width - 240; label: lowRow.label; sub: lowRow.sub }
            Dropdown {
                anchors.right: parent.right; anchors.rightMargin: 14; anchors.verticalCenter: parent.verticalCenter
                width: 180
                options: [{ label: "Never", value: 0 }, { label: "At 15 %", value: 15 }, { label: "At 20 %", value: 20 }, { label: "At 30 %", value: 30 }]
                current: Config.s.batteryLow
                onPicked: v => Config.s.batteryLow = v
            }
        }
    }
}
