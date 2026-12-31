import QtQuick
import "../controls"

Columns {
    Side {
        Group {
            Toggle { label: "System info"; keywords: "lock screen"; key: "lockSystem" }
            Toggle { label: "Processor, memory and disk"; keywords: "lock screen cpu ram"; key: "lockResources" }
            Range { label: "Background blur"; keywords: "lock screen"; key: "lockBlur"; from: 0; to: 1; unit: "%"; shown: 100 }
        }
    }
    Side {
        Group {
            Toggle { label: "Music"; keywords: "lock screen media player"; key: "lockMedia" }
            Toggle { label: "Notifications"; keywords: "lock screen"; key: "lockNotifs" }
        }
    }
}
