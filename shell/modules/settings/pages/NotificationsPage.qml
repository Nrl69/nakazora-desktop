pragma ComponentBehavior: Bound
import QtQuick
import qs
import qs.components
import qs.services
import "../controls"

Group {
    Toggle { label: "Do not disturb"; sub: "No pop-ups; notifications still go to the list in the control centre."; keywords: "dnd"; key: "dnd" }
    Range { label: "Pop-up time"; keywords: "notifications timeout"; key: "notifTimeout"; from: 2000; to: 15000; unit: "ms" }
    Toggle { label: "Pop-up after a screenshot"; sub: "\"Snip copied\" with a Save button. Without it, save a snip with Ctrl+S while it is open."; keywords: "snip snipping tool screenshot"; key: "snipNotify" }
    Toggle { label: "Keep notifications after a restart"; sub: "The last 50 are saved. Their buttons only work until the shell restarts."; keywords: "history"; key: "notifHistory" }
    // apps muted by dragging one of their notifications to the right → Mute app
    SettingRow {
        id: mutedRow
        label: "Muted apps"
        sub: (Config.s.notifMutedApps ?? []).length ? "No pop-ups from these; their notifications still go to the list. Click one to unmute it." : "None. Drag a notification to the right and pick Mute app to stop an app's pop-ups."
        keywords: (Config.s.notifMutedApps ?? []).join(" ")
        implicitHeight: (Config.s.notifMutedApps ?? []).length ? mutedFlow.implicitHeight + mutedLabel.height + 30 : 64
        RowLabel {
            id: mutedLabel
            x: 14; y: 12; width: parent.width - 28
            label: mutedRow.label
            sub: mutedRow.sub
        }
        Flow {
            id: mutedFlow
            x: 14; y: mutedLabel.height + 20
            width: parent.width - 28
            spacing: 6
            Repeater {
                model: Config.s.notifMutedApps ?? []
                Pill {
                    required property string modelData
                    text: modelData + "  ✕"
                    onClicked: Notifs.toggleMute(modelData)
                }
            }
        }
    }
    SettingRow {
        keywords: "Clear all notifications list"
        implicitHeight: 52
        Txt { anchors.left: parent.left; anchors.leftMargin: 14; anchors.verticalCenter: parent.verticalCenter; text: Notifs.list.length + " in the list"; color: Theme.subtext }
        Pill { anchors.right: parent.right; anchors.rightMargin: 14; anchors.verticalCenter: parent.verticalCenter; text: "Clear all"; onClicked: Notifs.clear() }
    }
}
