import QtQuick
import qs
import qs.components
import qs.services
import "../controls"

Group {
    Toggle { label: "Animations"; sub: "Off = everything changes instantly."; keywords: "shell motion"; key: "animations" }
    Range { label: "Animation duration"; keywords: "shell motion speed"; key: "animSpeed"; from: 150; to: 800; unit: "ms"; enabled: Config.s.animations }
}
