import QtQuick
import Quickshell.Services.UPower
import qs
import qs.services
import "../controls"

Columns {
    Side {
        Group {
            Choice {
                label: "Power profile"
                sub: PowerProfiles.degradationReason !== 0 ? "Performance is limited: " + PerformanceDegradationReason.toString(PowerProfiles.degradationReason) : ""
                keywords: "Saver Balanced Performance"
                options: [
                    { label: "Saver", value: PowerProfile.PowerSaver },
                    { label: "Balanced", value: PowerProfile.Balanced },
                    { label: "Performance", value: PowerProfile.Performance }
                ]
                current: PowerProfiles.profile
                onPicked: v => PowerProfiles.profile = v
            }
        }
        Group {
            Pick {
                label: "Low battery warning"
                sub: "Again at 10 % and 5 %."
                keywords: "laptop charge"
                key: "batteryLow"
                options: [{ label: "Never", value: 0 }, { label: "At 15 %", value: 15 }, { label: "At 20 %", value: 20 }, { label: "At 30 %", value: 30 }]
            }
        }
    }
    Side {
        Group {
            title: "When you leave the computer"
            Pick {
                label: "Lock the screen"
                keywords: "idle away after"
                key: "idleLock"
                options: [{ label: "Never", value: 0 }, { label: "After 5 minutes", value: 300 }, { label: "After 10 minutes", value: 600 }, { label: "After 15 minutes", value: 900 }, { label: "After 30 minutes", value: 1800 }, { label: "After 1 hour", value: 3600 }]
            }
            Pick {
                label: "Turn the screens off"
                keywords: "idle away after"
                key: "idleScreenOff"
                options: [{ label: "Never", value: 0 }, { label: "After 5 minutes", value: 300 }, { label: "After 10 minutes", value: 600 }, { label: "After 15 minutes", value: 900 }, { label: "After 30 minutes", value: 1800 }, { label: "After 1 hour", value: 3600 }]
            }
            Pick {
                label: "Suspend"
                sub: "Videos, games and Keep awake hold all three back."
                keywords: "idle away after sleep"
                key: "idleSuspend"
                options: [{ label: "Never", value: 0 }, { label: "After 30 minutes", value: 1800 }, { label: "After 1 hour", value: 3600 }, { label: "After 2 hours", value: 7200 }]
            }
        }
    }
}
