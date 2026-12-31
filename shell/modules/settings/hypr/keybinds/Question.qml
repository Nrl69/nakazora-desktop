// The line under a row that says why the pressed keys can't be used, or asks what to do when they are taken.
// Used by ShortcutRow.qml and ../KeybindsPage.qml.
import QtQuick
import QtQuick.Layouts
import qs
import qs.components
import qs.components.settings

Rectangle {
    id: root
    required property var page              // KeybindsPage
    required property var question          // { text, choices: [{ text, run }] } or null
    visible: question !== null
    Layout.fillWidth: true
    Layout.leftMargin: 10
    Layout.rightMargin: 10
    Layout.bottomMargin: 8
    implicitHeight: line.implicitHeight + 16
    radius: SLook.radius
    color: SLook.field
    RowLayout {
        id: line
        anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; leftMargin: 14; rightMargin: 8 }
        spacing: 6
        Txt {
            Layout.fillWidth: true
            text: root.question?.text ?? ""
            font.pixelSize: 13
            wrapMode: Text.WordWrap
            elide: Text.ElideNone
        }
        Repeater {
            model: root.question?.choices ?? []
            SButton {
                id: choice
                required property var modelData
                required property int index
                primary: index === 0
                text: choice.modelData.text
                onClicked: root.question.choices[choice.index].run()
            }
        }
        SButton {
            visible: (root.question?.choices.length ?? 0) > 0
            text: "Cancel"
            onClicked: root.page.stopRecording()
        }
    }
}
