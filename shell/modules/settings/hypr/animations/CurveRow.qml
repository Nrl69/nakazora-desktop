import QtQuick
import QtQuick.Layouts
import qs
import qs.components

// One curve in the Curves card: thumbnail, name, values, actions. Used by AnimationsPage.
// Adapted from HyprMod (GPL-3.0).
Item {
    id: cr
    property string name
    property var pts: null           // [x1, y1, x2, y2]; null for a spring
    property string sub
    property bool canEdit: false
    property bool canDelete: false
    signal editClicked()
    signal copyClicked()
    signal deleteClicked()
    Layout.fillWidth: true
    implicitHeight: Math.max(56, txtCol.implicitHeight + 20)

    CurveThumb {
        x: 14
        anchors.verticalCenter: parent.verticalCenter
        pts: cr.pts
    }
    Column {
        id: txtCol
        x: 14 + 32 + 12
        anchors.verticalCenter: parent.verticalCenter
        width: cr.width - x - btns.width - 28
        spacing: 1
        Txt { width: parent.width; text: cr.name }
        Txt {
            width: parent.width
            text: cr.sub
            color: Theme.subtext
            font.pixelSize: 11
            wrapMode: Text.WordWrap
            elide: Text.ElideNone
        }
    }
    Row {
        id: btns
        anchors.right: parent.right
        anchors.rightMargin: 14
        anchors.verticalCenter: parent.verticalCenter
        spacing: 2
        IconButton { visible: cr.canEdit; icon: "edit"; size: 30; iconSize: 18; onClicked: cr.editClicked() }
        IconButton { visible: !!cr.pts; icon: "content_copy"; size: 30; iconSize: 18; onClicked: cr.copyClicked() }
        IconButton { visible: cr.canDelete; icon: "delete"; size: 30; iconSize: 18; fg: Theme.error; onClicked: cr.deleteClicked() }
    }
}
