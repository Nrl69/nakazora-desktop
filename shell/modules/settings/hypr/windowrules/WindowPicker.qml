pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import qs
import qs.components
import qs.components.settings

// Dialog to pick one of the open windows, with a search field. Used by WindowRulesPage.qml.
// Adapted from HyprMod (GPL-3.0).
SDialog {
    id: picker
    required property var matches        // open windows that match the query
    required property int total          // all open windows
    required property var selected       // the highlighted window, or null
    required property string query
    signal queryEdited(string text)
    signal selectRequested(var win)
    signal refreshRequested()
    signal chosen(var win)               // double-clicked: the picker closes itself
    z: 110                           // above the rule editor when opened from it
    title: "Pick an open window"
    acceptText: "Use window"
    canAccept: picker.selected !== null

    RowLayout {
        Layout.fillWidth: true
        spacing: 8
        LiveField { Layout.fillWidth: true; placeholder: "Search class or title…"; text: picker.query; onEdited: t => picker.queryEdited(t) }
        IconButton { icon: "refresh"; size: 34; iconSize: 18; onClicked: picker.refreshRequested() }
    }
    Txt {
        visible: picker.matches.length === 0
        Layout.fillWidth: true
        Layout.topMargin: 18
        Layout.bottomMargin: 18
        horizontalAlignment: Text.AlignHCenter
        text: picker.total ? "No matches" : "No open windows"
        color: Theme.subtext
    }
    ColumnLayout {
        Layout.fillWidth: true
        spacing: 2
        Repeater {
            model: picker.matches
            WindowRow {
                id: winRow
                sel: picker.selected?.address === winRow.modelData.address
                onClicked: picker.selectRequested(winRow.modelData)
                onDoubleClicked: {
                    picker.chosen(winRow.modelData);
                    picker.close();
                }
            }
        }
    }
    Txt {
        visible: picker.matches.length > 0
        Layout.fillWidth: true
        text: "Select a window and press Use window, or double-click it."
        color: Theme.subtext
        font.pixelSize: 11
    }
}
