import QtQuick
import QtQuick.Layouts
import qs
import qs.components
import qs.components.settings

// "Keep these display settings?" with the countdown, shown by MonitorsPage after Apply. The page runs the
// timer and handles accepted() (keep) and rejected() (revert). Adapted from HyprMod (GPL-3.0).
SDialog {
    id: dlg
    required property int countdown
    required property string changeText
    readonly property color cdColor: countdown <= 5 ? Theme.error : (countdown <= 10 ? Qt.alpha(Theme.error, 0.7) : Theme.primary)
    title: "Keep these display settings?"
    acceptText: "Keep"
    Txt {
        Layout.fillWidth: true
        text: "Reverting in " + Math.max(0, dlg.countdown) + " s"
        font.pixelSize: 15
        font.weight: Font.DemiBold
        color: dlg.countdown <= 10 ? dlg.cdColor : Theme.text
    }
    Rectangle {
        Layout.fillWidth: true
        implicitHeight: 8
        radius: 4
        color: Theme.containerHigh
        Rectangle {
            width: parent.width * Math.max(0, Math.min(15, dlg.countdown)) / 15
            height: parent.height
            radius: 4
            color: dlg.cdColor
            Behavior on width { Anim { spring: false; ms: 900 } }
            Behavior on color { CAnim {} }
        }
    }
    Txt {
        visible: dlg.changeText !== ""
        Layout.fillWidth: true
        text: dlg.changeText
        textFormat: Text.PlainText
        font.pixelSize: 12
        wrapMode: Text.WordWrap
        elide: Text.ElideNone
    }
    RowLayout {
        Layout.fillWidth: true
        spacing: 10
        Txt {
            Layout.fillWidth: true
            text: "Keep saves them. Revert, Cancel or a click outside puts the previous monitor settings back now."
            font.pixelSize: 11
            color: Theme.subtext
            wrapMode: Text.WordWrap
            elide: Text.ElideNone
        }
        SButton {
            icon: "undo"
            text: "Revert now"
            danger: true
            onClicked: {
                dlg.rejected();
                dlg.close();
            }
        }
    }
}
