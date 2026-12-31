pragma ComponentBehavior: Bound
import QtQuick
import qs
import qs.components.settings
import qs.services
import "../controls"

Columns {
    Side {
        Group {
            Toggle { label: "Do not disturb"; sub: "No pop-ups. They still go to the list."; keywords: "dnd"; key: "dnd" }
            Range { label: "Pop-ups stay"; keywords: "notifications pop-up time timeout"; key: "notifTimeout"; from: 2000; to: 15000; step: 500; shown: 0.001; unit: "s" }
            Toggle { label: "Pop-up after a screenshot"; sub: "With a button to save it. Ctrl S saves too."; keywords: "snip snipping tool screenshot"; key: "snipNotify" }
        }
    }
    Side {
        Group {
            SettingRow {
                label: Notifs.list.length + " in the list"
                keywords: "Clear all notifications list"
                SButton { text: "Clear"; enabled: Notifs.list.length > 0; onClicked: Notifs.clear() }
            }
            Toggle { label: "Keep the list after a restart"; sub: "The last 50, without their buttons."; keywords: "notifications history"; key: "notifHistory" }
            // apps muted by dragging one of their notifications to the right
            SettingRow {
                id: muted
                readonly property var apps: Config.s.notifMutedApps ?? []
                label: "Muted apps"
                sub: apps.length ? "" : "Drag a notification to the right to mute its app."
                keywords: apps.join(" ")
                below: Flow {
                    width: parent.width
                    spacing: 6
                    Repeater {
                        model: muted.apps
                        Pill {
                            required property string modelData
                            text: modelData
                            onClicked: Notifs.toggleMute(modelData)
                        }
                    }
                }
            }
        }
    }
}
