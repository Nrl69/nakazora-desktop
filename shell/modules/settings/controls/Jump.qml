import QtQuick
import qs
import qs.components
import qs.components.settings

// search result that opens a page (the result lists are filtered already, so it always counts as a hit)
SettingRow {
    id: j
    property int target
    signal opened(int page)
    hit: true
    Icon { text: "chevron_right"; size: 18; color: Theme.subtext }
    // on the row itself, not among the controls on its right
    data: [
        Rectangle { z: -1; anchors.fill: parent; radius: SLook.cardRadius; color: area.containsMouse ? SLook.field : "transparent" },
        MouseArea { id: area; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: j.opened(j.target) }
    ]
}
