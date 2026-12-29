import QtQuick
import qs
import qs.components
import qs.services
import "../controls"

Group {
    Toggle { label: "System info"; keywords: "lock screen"; key: "lockSystem" }
    Toggle { label: "Media player"; keywords: "lock screen"; key: "lockMedia" }
    Toggle { label: "CPU / RAM / disk"; keywords: "lock screen"; key: "lockResources" }
    Toggle { label: "Notifications"; keywords: "lock screen"; key: "lockNotifs" }
    Range { label: "Background blur"; keywords: "lock screen"; key: "lockBlur"; from: 0; to: 1; unit: "%"; scaleShown: 100 }
}
