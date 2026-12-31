import QtQuick
import qs
import "../controls"

Group {
    title: "Island, panels and dock"
    Toggle { label: "Animations"; keywords: "shell motion"; key: "animations" }
    Range { label: "Duration"; keywords: "animation shell motion speed"; key: "animSpeed"; from: 150; to: 800; step: 10; unit: "ms"; enabled: Config.s.animations }
}
