pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs
import qs.components
import qs.components.settings
import qs.services

// Settings → Updates: Nakazora's own version (services/Nakazora.qml), then the system's updates
// (services/Updates.qml): what is waiting, what of it is important and why, and the update itself in a
// terminal right here.
ColumnLayout {
    id: page
    spacing: 12

    Component.onCompleted: {
        Updates.findRun();
        Nakazora.refresh();
    }

    function ago(ms: real): string {
        if (!ms)
            return "never";
        const m = Math.round((Date.now() - ms) / 60000);
        return m < 1 ? "just now" : m < 60 ? m + " min ago" : m < 1440 ? Math.round(m / 60) + " h ago" : Math.round(m / 1440) + " d ago";
    }
    function open(link: string): void {
        Quickshell.execDetached(["xdg-open", link]);
    }

    // ── Nakazora itself ──
    SGroup {
        title: "Nakazora"
        RowLayout {
            Layout.fillWidth: true
            Layout.margins: 14
            Layout.topMargin: 4
            spacing: 14
            Image { source: Qt.resolvedUrl("../../assets/nakazora.png"); sourceSize: Qt.size(68, 68); Layout.preferredWidth: 34; Layout.preferredHeight: 34 }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 2
                Txt { text: Nakazora.version ? "Version " + Nakazora.version : "Not installed as a release"; font.weight: Font.DemiBold }
                Txt {
                    Layout.fillWidth: true
                    text: Nakazora.busy ? "Working…" : Nakazora.message
                        || (Nakazora.status.needs?.length ? "An update needs new packages. Open a terminal and run: nakazora update"
                            : Nakazora.status.waiting ? "Version " + Nakazora.status.waiting + " is ready. It is used when you leave the computer for 5 minutes, or at the next login."
                            : "Updates install themselves. Last look: " + page.ago((Nakazora.status.checked ?? 0) * 1000))
                    font.pixelSize: 12
                    color: Theme.subtext
                    wrapMode: Text.WordWrap
                }
            }
            SButton { text: "Update"; icon: "refresh"; visible: Nakazora.version !== ""; enabled: !Nakazora.busy; onClicked: Nakazora.act("update") }
            SButton { text: "Go back to " + Nakazora.status.previous; visible: !!Nakazora.status.previous; enabled: !Nakazora.busy; onClicked: Nakazora.act("rollback") }
        }
    }

    // ── the system: summary and buttons ──
    SGroup {
        RowLayout {
            Layout.fillWidth: true
            Layout.margins: 14
            spacing: 14
            Icon { text: Updates.total ? "system_update_alt" : "check_circle"; size: 30; color: Updates.total ? Theme.primary : Theme.subtext }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 2
                Txt {
                    text: Updates.checking && !Updates.data ? "Checking…" : (Updates.total ? Updates.total + (Updates.total === 1 ? " update" : " updates") : "Up to date")
                    font.pixelSize: 18
                    font.weight: Font.DemiBold
                }
                Txt {
                    Layout.fillWidth: true
                    text: (Updates.checking ? "Checking now" : "Checked " + page.ago(Updates.checkedAt))
                        + (Updates.data?.lastUpgrade ? "  ·  last full update " + page.ago(Date.parse(Updates.data.lastUpgrade)) : "")
                        + "  ·  every " + Config.s.updateHours + " h"
                    font.pixelSize: 12
                    color: Theme.subtext
                    wrapMode: Text.WordWrap
                }
            }
            SButton { text: "Check now"; icon: "refresh"; enabled: !Updates.checking && !Updates.runActive; onClicked: Updates.check() }
            SButton { text: "Update now"; primary: true; enabled: Updates.runDir === "" && Updates.total > 0; onClicked: Updates.startUpdate() }
        }
        Txt {
            visible: Updates.runError !== ""
            Layout.fillWidth: true
            Layout.leftMargin: 18
            Layout.rightMargin: 18
            Layout.bottomMargin: 8
            text: "The update couldn't start: " + Updates.runError
            wrapMode: Text.WordWrap
            font.pixelSize: 11
            color: Theme.error
        }
        // a part of the check that failed (no network, a repo down…): said here, not hidden
        Repeater {
            model: Object.keys(Updates.errors)
            Txt {
                required property string modelData
                Layout.fillWidth: true
                Layout.leftMargin: 18
                Layout.rightMargin: 18
                Layout.bottomMargin: 8
                text: "Couldn't check " + modelData + ": " + Updates.errors[modelData]
                wrapMode: Text.WordWrap
                font.pixelSize: 11
                color: Theme.error
            }
        }
    }

    // ── the update running (or just finished) ──
    UpdateTerminal {
        visible: Updates.runDir !== ""
        Layout.fillWidth: true
        dir: Updates.runDir
    }

    // ── why it matters ──
    SGroup {
        title: "Important"
        visible: Updates.important.length > 0
        Repeater {
            model: Updates.important
            Rectangle {
                id: imp
                required property var modelData
                Layout.fillWidth: true
                implicitHeight: Math.max(44, it.implicitHeight + 18)
                radius: 16
                color: im.containsMouse && imp.modelData.link ? Theme.containerHigh : "transparent"
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 14
                    anchors.rightMargin: 14
                    spacing: 12
                    Icon { text: imp.modelData.icon; size: 18; color: Theme.primary }
                    Txt { id: it; Layout.fillWidth: true; text: imp.modelData.text; wrapMode: Text.WordWrap }
                    Icon { visible: !!imp.modelData.link; text: "open_in_new"; size: 15; color: Theme.subtext }
                }
                MouseArea { id: im; anchors.fill: parent; hoverEnabled: true; enabled: !!imp.modelData.link; cursorShape: Qt.PointingHandCursor; onClicked: page.open(imp.modelData.link) }
            }
        }
    }

    // ── what is waiting ──
    Pkgs { name: "System packages"; list: Updates.repo }
    Pkgs { name: "AUR"; list: Updates.aur }
    Pkgs { name: "Flatpak"; list: Updates.flatpak }

    // ── after the last update ──
    SGroup {
        title: "Config files to merge"
        visible: Updates.pacnew.length > 0
        Txt {
            Layout.fillWidth: true
            Layout.margins: 14
            Layout.topMargin: 4
            text: "An update brought a new version of these (.pacnew). Compare and merge them with: sudo pacdiff"
            wrapMode: Text.WordWrap
            font.pixelSize: 12
            color: Theme.subtext
        }
        Repeater {
            model: Updates.pacnew
            Txt { required property string modelData; Layout.leftMargin: 18; Layout.bottomMargin: 4; text: modelData; font.family: Config.s.monoFont; font.pixelSize: 12 }
        }
        Item { implicitHeight: 6 }
    }

    // ── your watch list ──
    SGroup {
        title: "Always tell me about"
        Txt {
            Layout.fillWidth: true
            Layout.margins: 14
            Layout.topMargin: 4
            text: "Any update of these gets a notification, important or not."
            wrapMode: Text.WordWrap
            font.pixelSize: 12
            color: Theme.subtext
        }
        Flow {
            Layout.fillWidth: true
            Layout.leftMargin: 14
            Layout.rightMargin: 14
            spacing: 6
            Repeater {
                model: Config.s.updateWatch ?? []
                Rectangle {
                    id: chip
                    required property string modelData
                    implicitWidth: cr.implicitWidth + 20
                    implicitHeight: 30
                    radius: 15
                    color: Theme.containerHigh
                    Row {
                        id: cr
                        anchors.centerIn: parent
                        spacing: 6
                        Txt { text: chip.modelData; font.pixelSize: 12; anchors.verticalCenter: parent.verticalCenter }
                        Icon {
                            text: "close"; size: 14; color: Theme.subtext; anchors.verticalCenter: parent.verticalCenter
                            MouseArea { anchors.fill: parent; anchors.margins: -4; cursorShape: Qt.PointingHandCursor; onClicked: Config.s.updateWatch = (Config.s.updateWatch ?? []).filter(x => x !== chip.modelData) }
                        }
                    }
                }
            }
        }
        RowLayout {
            Layout.fillWidth: true
            Layout.margins: 14
            spacing: 8
            SField {
                id: add
                Layout.fillWidth: true
                placeholder: "Package or Flatpak app"
                mono: true
                live: true
                onEdited: t => page.query = t.trim().toLowerCase()
            }
            SButton { text: "Add"; enabled: page.query !== ""; onClicked: page.addWatch(page.query) }
        }
        // installed names that match what you type
        Flow {
            Layout.fillWidth: true
            Layout.leftMargin: 14
            Layout.rightMargin: 14
            Layout.bottomMargin: 10
            spacing: 6
            Repeater {
                model: page.query.length < 2 ? [] : page.installed.filter(n => n.includes(page.query) && !(Config.s.updateWatch ?? []).includes(n)).slice(0, 12)
                SButton { required property string modelData; text: modelData; icon: "add"; onClicked: page.addWatch(modelData) }
            }
        }
    }
    property string query: ""
    function addWatch(name: string): void {
        const n = name.trim();
        if (!n || (Config.s.updateWatch ?? []).includes(n))
            return;
        Config.s.updateWatch = [...(Config.s.updateWatch ?? []), n];
        page.query = "";
        add.clear();
    }
    // installed package and Flatpak app names, for the suggestions (read once when the page opens)
    property var installed: []
    Process {
        running: true
        command: ["sh", "-c", "pacman -Qq; flatpak list --columns=application 2>/dev/null"]
        stdout: StdioCollector { onStreamFinished: page.installed = text.split("\n").filter(x => x) }
    }

    // one source's updates; the ones that want a restart, fix a security issue or are on the watch list
    // are marked
    component Pkgs: SGroup {
        id: pk
        property string name
        property var list: []
        property bool expanded: false
        visible: list.length > 0
        title: pk.name + "  ·  " + list.length
        Repeater {
            model: pk.expanded ? pk.list : pk.list.slice(0, 8)
            RowLayout {
                id: pr
                required property var modelData
                Layout.fillWidth: true
                Layout.leftMargin: 18
                Layout.rightMargin: 18
                Layout.preferredHeight: 28
                spacing: 8
                Txt { text: pr.modelData.name; font.family: Config.s.monoFont; font.pixelSize: 12; Layout.preferredWidth: 260; elide: Text.ElideRight }
                Txt {
                    Layout.fillWidth: true
                    text: (pr.modelData.old ? pr.modelData.old + "  →  " : "") + (pr.modelData.new || pr.modelData.branch || "")
                    font.family: Config.s.monoFont
                    font.pixelSize: 12
                    color: Theme.subtext
                    elide: Text.ElideMiddle
                }
                Tag { visible: Updates.reboot.includes(pr.modelData.name); text: "restart" }
                Tag { visible: Updates.security.some(s => s.name === pr.modelData.name); text: "security" }
                Tag { visible: (Config.s.updateWatch ?? []).includes(pr.modelData.name); text: "watching" }
            }
        }
        SButton {
            visible: pk.list.length > 8
            Layout.alignment: Qt.AlignHCenter
            Layout.margins: 6
            text: pk.expanded ? "Show less" : "Show all " + pk.list.length
            onClicked: pk.expanded = !pk.expanded
        }
        Item { implicitHeight: 6 }
    }
    component Tag: Rectangle {
        property alias text: tt.text
        implicitWidth: tt.implicitWidth + 12
        implicitHeight: 20
        radius: 6
        color: Qt.alpha(Theme.primary, 0.18)
        Txt { id: tt; anchors.centerIn: parent; font.pixelSize: 10; font.weight: Font.DemiBold; color: Theme.primary }
    }
}
