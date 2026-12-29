pragma ComponentBehavior: Bound
import QtQuick

// One quiet row of actions (Explorer's ribbon, boiled down). What it offers depends on what is selected.
Rectangle {
    id: root
    required property var main
    implicitHeight: 40
    color: Theme.chrome

    readonly property bool hasSel: Dir.selectedCount > 0
    readonly property bool oneSel: Dir.selectedCount === 1

    Row {
        anchors.verticalCenter: parent.verticalCenter
        x: 12
        spacing: 2

        // normal folders
        Btn { id: newBtn; visible: !Dir.isTrash; icon: "folder-new"; label: qsTr("New"); dropdown: true; onClicked: root.main.newMenu(newBtn) }
        Rectangle { visible: !Dir.isTrash; width: 1; height: 18; color: Theme.line; anchors.verticalCenter: parent.verticalCenter }
        Btn { visible: !Dir.isTrash; icon: "edit-cut"; enabled: root.hasSel; onClicked: root.main.doCut() }
        Btn { visible: !Dir.isTrash; icon: "edit-copy"; enabled: root.hasSel; onClicked: root.main.doCopy() }
        Btn { visible: !Dir.isTrash; icon: "edit-paste"; enabled: Ops.clipboardHasFiles; onClicked: root.main.doPaste() }
        Btn { visible: !Dir.isTrash; icon: "edit-rename"; enabled: root.oneSel; onClicked: root.main.doRename() }
        Btn { visible: !Dir.isTrash; icon: "edit-delete"; enabled: root.hasSel; onClicked: root.main.doDelete(false) }

        // the recycle bin
        Btn { visible: Dir.isTrash; icon: "edit-undo"; label: qsTr("Restore"); enabled: root.hasSel; onClicked: root.main.doRestore() }
        Btn { visible: Dir.isTrash; icon: "edit-delete"; label: qsTr("Delete forever"); enabled: root.hasSel; onClicked: root.main.doDelete(true) }
        Btn { visible: Dir.isTrash; icon: "user-trash-full"; label: qsTr("Empty the bin"); enabled: Dir.count > 0; onClicked: root.main.doEmptyBin() }

        Rectangle { width: 1; height: 18; color: Theme.line; anchors.verticalCenter: parent.verticalCenter }
        Btn { id: sortBtn; icon: "view-sort"; label: qsTr("Sort"); dropdown: true; onClicked: root.main.sortMenu(sortBtn) }
        Btn { id: viewBtn; icon: root.main.viewMode === "grid" ? "view-list-icons" : "view-list-details"; label: qsTr("View"); dropdown: true; onClicked: root.main.viewMenu(viewBtn) }
        Btn { id: moreBtn; icon: "view-more-horizontal"; onClicked: root.main.moreMenu(moreBtn) }
    }
    Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: Theme.line }
}
