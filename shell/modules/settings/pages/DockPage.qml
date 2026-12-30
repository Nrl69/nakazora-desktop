import QtQuick
import qs
import qs.components
import qs.services
import "../controls"

Group {
    Choice {
        label: "Dock"
        sub: "Auto-hide: comes up when the cursor touches the bottom edge or the workspace is empty. In Notch mode the dock is a notch too. Right-click an app in it to keep, remove or close it, drag to put it elsewhere, middle-click for a new window."
        key: "dockMode"
        options: [{ label: "Off", value: "off" }, { label: "Always", value: "always" }, { label: "Auto-hide", value: "autohide" }]
    }
}
