import QtQuick
import QtQuick.Layouts
import qs
import qs.components
import qs.services

// every row has its text here, so the search can find it; while searching only matching rows show
// (and a Group with none left hides). Rows set label/sub/keywords; a row tied to another sets `hit`.
Item {
    property string label
    property string sub
    property string keywords
    property bool hit: SettingsSearch.matches([label, sub, keywords])
    visible: hit
    Layout.fillWidth: true
    implicitHeight: 56
}
