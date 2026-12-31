import QtQuick
import QtQuick.Layouts
import qs.components
import qs.components.settings
import qs.services

// The bar at the bottom of the Settings window while changes wait for Save (services/Draft.qml).
Item {
    id: bar
    readonly property bool open: Draft.count > 0
    readonly property int full: 62
    // the text stays as it was while the bar goes away
    property string text
    readonly property string now: {
        const pages = Draft.changes.map(p => p.label);
        return (Draft.count === 1 ? "1 change" : Draft.count + " changes") + " in " + (pages.length > 2 ? pages.length + " pages" : pages.join(" and "));
    }
    onNowChanged: if (open) text = now
    Component.onCompleted: if (open) text = now

    implicitHeight: open ? full : 0
    Behavior on implicitHeight { Anim { spring: false; ms: 200 } }
    visible: implicitHeight > 0
    enabled: open
    clip: true

    Rectangle { width: parent.width; height: 1; color: SLook.edge }
    RowLayout {
        x: 28
        width: parent.width - 56
        height: bar.full
        spacing: 8
        Txt { Layout.fillWidth: true; text: bar.text }
        SButton { icon: "undo"; text: "Discard"; onClicked: Draft.discard() }
        SButton { icon: "check"; text: "Save"; primary: true; onClicked: Draft.save() }
    }
}
