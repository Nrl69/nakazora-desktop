import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Widgets
import qs
import qs.components
import qs.components.settings
import "rules.js" as Rules

// One open window in the window picker: app icon, title, class and workspace. Used by WindowPicker.qml.
// Adapted from HyprMod (GPL-3.0).
Rectangle {
    id: pr
    required property var modelData     // one window of hyprctl -j clients
    required property bool sel
    signal clicked()
    signal doubleClicked()
    Layout.fillWidth: true
    implicitHeight: 52
    radius: SLook.radius
    color: sel ? Theme.primaryContainer : (pm.containsMouse ? SLook.field : "transparent")
    Behavior on color { CAnim {} }

    // app icon: the .desktop entry for the class, else the class as an icon name, else a generic one
    function iconFor(cls) {
        const fallback = "application-x-executable";
        if (!cls)
            return Quickshell.iconPath(fallback);
        const e = DesktopEntries.byId(cls) ?? DesktopEntries.heuristicLookup(cls);
        return Theme.icon(e?.icon || cls, fallback);
    }

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: 12
        anchors.rightMargin: 12
        spacing: 12
        IconImage {
            Layout.preferredWidth: 28
            Layout.preferredHeight: 28
            implicitSize: 28
            source: pr.iconFor(pr.modelData["class"])
        }
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 1
            Txt { Layout.fillWidth: true; text: Rules.winTitle(pr.modelData); color: pr.sel ? Theme.primaryContainerText : Theme.text }
            Txt { Layout.fillWidth: true; text: Rules.winSub(pr.modelData); font.pixelSize: 11; color: pr.sel ? Theme.primaryContainerText : Theme.subtext }
        }
    }
    MouseArea {
        id: pm
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: pr.clicked()
        onDoubleClicked: pr.doubleClicked()
    }
}
