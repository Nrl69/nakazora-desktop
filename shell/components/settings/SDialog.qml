import QtQuick
import QtQuick.Layouts
import qs
import qs.components

// Modal sheet for editors (add/edit a rule, bind, ...). Declare it anywhere inside a page; open()
// moves it onto the whole settings window so it is never clipped or laid out by the page.
// Without an `acceptText` there is only Cancel, for a dialog where picking something is the answer.
// `otherText` adds a third button between the two, other() is its answer.
// Usage: SDialog { id: dlg; title: "Edit"; SRow { ... } onAccepted: ... }   then dlg.open()
Item {
    id: dlg
    property string title
    property string acceptText: "Save"
    property string cancelText: "Cancel"
    property string otherText
    property bool canAccept: true
    default property alias content: body.data
    signal accepted()
    signal rejected()
    signal other()
    property Item host: null
    Component.onCompleted: host = parent
    function open() {
        const top = host?.Window.contentItem;
        if (top) parent = top;
        view.contentY = 0;
        visible = true;
    }
    function close() { visible = false; }
    visible: false
    z: 100
    width: parent ? parent.width : 0
    height: parent ? parent.height : 0

    // both take the wheel too: it would scroll the page behind the dialog
    Rectangle {
        anchors.fill: parent
        color: "black"
        opacity: 0.45
        MouseArea {
            anchors.fill: parent
            onClicked: {
                dlg.rejected();
                dlg.close();
            }
            onWheel: wheel => wheel.accepted = true
        }
    }
    Rectangle {
        anchors.centerIn: parent
        width: Math.min(parent.width - 40, 640)
        height: Math.min(parent.height - 40, col.implicitHeight + 32)
        radius: 18
        color: Theme.light ? "#f6f6f6" : "#111111"
        border.width: 1
        border.color: Theme.containerHigh
        MouseArea { anchors.fill: parent; onWheel: wheel => wheel.accepted = true }
        ColumnLayout {
            id: col
            anchors.fill: parent
            anchors.margins: 16
            spacing: 12
            Txt { text: dlg.title; font.pixelSize: 17; font.weight: Font.DemiBold }
            Flickable {
                id: view
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.preferredHeight: body.implicitHeight
                contentHeight: body.implicitHeight
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                ColumnLayout { id: body; width: parent.width; spacing: 10 }
            }
            RowLayout {
                Layout.alignment: Qt.AlignRight
                spacing: 8
                SButton { text: dlg.cancelText; onClicked: { dlg.rejected(); dlg.close(); } }
                SButton { visible: dlg.otherText !== ""; text: dlg.otherText; onClicked: { dlg.other(); dlg.close(); } }
                SButton { visible: dlg.acceptText !== ""; text: dlg.acceptText; primary: true; enabled: dlg.canAccept; onClicked: { dlg.accepted(); dlg.close(); } }
            }
        }
    }
}
