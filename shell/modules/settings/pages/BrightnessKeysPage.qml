import QtQuick
import "../controls"

Group {
    Range { label: "Step of the brightness keys"; sub: "They change the screen the mouse is on."; keywords: "brightness key"; key: "brightnessStep"; from: 1; to: 25; unit: "%" }
}
