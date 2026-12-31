import QtQuick
import qs
import "../controls"

Group {
    Choice {
        label: "Dock"
        sub: Config.s.dockMode === "autohide" ? "Comes up at the bottom edge, and on an empty workspace." : "Right-click an app in it to pin it, drag to change the order."
        keywords: "off always auto-hide autohide pin"
        key: "dockMode"
        options: [{ label: "Off", value: "off" }, { label: "Always", value: "always" }, { label: "Auto-hide", value: "autohide" }]
    }
}
