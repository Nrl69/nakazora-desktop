import QtQuick
import qs
import qs.components
import qs.services

Column {
    id: l2
    property string label
    property string sub
    spacing: 1
    Txt { text: l2.label; width: l2.width; elide: Text.ElideRight }
    Txt { text: l2.sub; visible: text !== ""; font.pixelSize: 11; color: Theme.subtext; width: l2.width; wrapMode: Text.WordWrap; elide: Text.ElideNone }
}
