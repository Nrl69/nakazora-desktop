import QtQuick
import Quickshell
import qs
import qs.services
import "../controls"

Columns {
    // the samples of the date styles
    SystemClock { id: today; precision: SystemClock.Hours }
    Side {
        Group {
            Choice {
                label: "Clock"
                keywords: "24-hour 12-hour time format"
                key: "use24h"
                options: [{ label: "24-hour", value: true }, { label: "12-hour", value: false }]
            }
            Toggle { label: "Seconds"; keywords: "clock show seconds"; key: "showSeconds" }
            Choice {
                label: "am / pm"
                keywords: "clock hidden 12-hour"
                key: "ampm"
                enabled: !Config.s.use24h
                options: [{ label: "am", value: "lower" }, { label: "AM", value: "upper" }, { label: "Hidden", value: "hidden" }]
            }
            Range { label: "Size"; keywords: "clock size"; key: "clockSize"; from: 11; to: 22; unit: "px" }
            More {
                hint: "weight, 09:05 or 9:05, own format"
                keys: ["clockWeight", "leadingZero", "clockCustom"]
                Pick {
                    label: "Weight"
                    keywords: "clock weight bold regular medium semibold"
                    key: "clockWeight"
                    options: [{ label: "Regular", value: 400 }, { label: "Medium", value: 500 }, { label: "Semibold", value: 600 }, { label: "Bold", value: 700 }]
                }
                Choice {
                    label: "Morning hours"
                    keywords: "clock leading zero 09:05 9:05"
                    key: "leadingZero"
                    options: [{ label: "09:05", value: true }, { label: "9:05", value: false }]
                }
                TextSetting { label: "Own format"; sub: "Replaces the choices above."; keywords: "clock custom format"; key: "clockCustom"; placeholder: "HH:mm:ss" }
            }
        }
    }
    Side {
        Group {
            Toggle { label: "Date beside the clock"; keywords: "show the date on the bar"; key: "showDate" }
            Choice {
                label: "Date style"
                key: "dateFormat"
                enabled: Config.s.showDate
                options: ["ddd d MMM", "d/M", "dddd"].map(f => ({ label: Qt.formatDate(today.date, f), value: f }))
            }
        }
        Group {
            title: "Calendar"
            Choice {
                label: "Week starts on"
                keywords: "calendar monday sunday"
                key: "weekStart"
                options: [{ label: "Monday", value: "monday" }, { label: "Sunday", value: "sunday" }]
            }
            Toggle { label: "Week numbers"; keywords: "calendar iso"; key: "weekNumbers" }
        }
    }
}
