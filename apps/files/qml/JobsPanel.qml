pragma ComponentBehavior: Bound
import QtQuick

// Progress cards for the copies, moves and deletes that take a while (bottom right, like Windows' transfer window):
// what is being done, the file it is on, how far it is, how fast, and how long is left.
Column {
    id: root
    spacing: 8
    visible: Ops.jobs.length > 0
    // The cards are kept per job: every progress change makes a new list, and a Repeater fed with that list would throw
    // the cards away and build them again each time (they would slide in again and the bar would restart).
    // So the Repeater gets only the job ids, and each card looks its own numbers up.
    readonly property var jobs: Ops.jobs
    property var ids: []
    onJobsChanged: {
        const now = jobs.map(j => j.id)
        if (now.join() !== ids.join())
            ids = now
    }
    Repeater {
        model: root.ids
        delegate: Rectangle {
            id: card
            required property int modelData
            readonly property var job: root.jobs.find(x => x.id === modelData) ?? ({})
            width: 380
            height: col.implicitHeight + 26
            radius: 12
            color: Theme.menuBg
            border.color: Theme.line
            property real appear: 0
            Component.onCompleted: appear = 1
            Behavior on appear { NumberAnimation { duration: Theme.ms(220); easing.type: Easing.OutCubic } }
            opacity: appear
            transform: Translate { y: (1 - card.appear) * 24 }
            Column {
                id: col
                x: 14; y: 13
                width: parent.width - 28
                spacing: 8
                Text {
                    width: parent.width
                    elide: Text.ElideRight
                    text: card.job.title
                    color: Theme.text
                    font.family: Theme.font; font.pixelSize: 14; font.weight: Font.Medium
                }
                Text {
                    visible: (card.job.current ?? "") !== ""
                    width: parent.width
                    elide: Text.ElideMiddle
                    text: card.job.current ?? ""
                    color: Theme.textDim
                    font.family: Theme.font; font.pixelSize: 12
                }
                Rectangle {
                    width: parent.width; height: 8; radius: 4
                    color: Theme.field
                    Rectangle {
                        width: parent.width * Math.max(0.02, (card.job.percent ?? 0) / 100)
                        height: parent.height; radius: 4
                        color: Theme.accent
                        Behavior on width { NumberAnimation { duration: Theme.ms(250); easing.type: Easing.OutCubic } }
                    }
                }
                Item {
                    width: parent.width
                    height: l1.implicitHeight
                    Text {
                        id: l1
                        text: card.job.percent + "%" + ((card.job.bytes ?? "") !== "" ? "   ·   " + card.job.bytes : "")
                        color: Theme.text
                        font.family: Theme.font; font.pixelSize: 12
                    }
                    Text {
                        anchors.right: parent.right
                        visible: (card.job.files ?? "") !== ""
                        text: card.job.files ?? ""
                        color: Theme.textDim
                        font.family: Theme.font; font.pixelSize: 12
                    }
                }
                Item {
                    width: parent.width
                    height: 32
                    Text {
                        anchors.left: parent.left
                        anchors.right: cancelBtn.left
                        anchors.rightMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        elide: Text.ElideRight
                        text: [card.job.speed ?? "", card.job.eta ?? ""].filter(t => t !== "").join("   ·   ")
                        color: Theme.textDim
                        font.family: Theme.font; font.pixelSize: 12
                    }
                    Rectangle {
                        id: cancelBtn
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        width: cancelText.implicitWidth + 28
                        height: 30
                        radius: 8
                        color: cancel.pressed ? Theme.press : (cancel.containsMouse ? Theme.press : Theme.hover)
                        Text {
                            id: cancelText
                            anchors.centerIn: parent
                            text: qsTr("Cancel")
                            color: Theme.text
                            font.family: Theme.font; font.pixelSize: 13
                        }
                        MouseArea { id: cancel; anchors.fill: parent; hoverEnabled: true; onClicked: Ops.cancelJob(card.modelData) }
                    }
                }
            }
        }
    }
}
