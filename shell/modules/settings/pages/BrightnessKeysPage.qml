import QtQuick
import qs
import qs.components
import qs.services
import "../controls"

Group {
    title: "Brightness keys"
    Range { label: "Brightness key step"; key: "brightnessStep"; from: 1; to: 25; unit: "%" }
}
