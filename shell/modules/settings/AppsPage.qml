pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Widgets
import qs
import qs.components
import qs.components.settings
import qs.services

// Settings → Apps: what is installed and how big it is, with Uninstall. Two lists (scripts/apps-list.py):
// "Apps" are programs with a launcher entry, "Packages" what was installed by hand without one. AUR,
// Flatpak and AppImage items are marked. Uninstall runs scripts/apps-remove.sh in the Updates terminal,
// where pacman or flatpak shows what goes and asks before removing anything.
ColumnLayout {
    id: page
    spacing: 12

    property var found: null            // { apps, packages } from apps-list.py
    property string error: ""
    property string tab: "apps"
    property string query: ""
    property string order: "size"
    property int limit: 40              // rows built; "Show more" raises it

    readonly property var all: (page.tab === "apps" ? page.found?.apps : page.found?.packages) ?? []
    readonly property var list: {
        const q = page.query.trim().toLowerCase();
        const hits = q ? page.all.filter(a => (a.name + "\n" + a.id + "\n" + a.desc).toLowerCase().includes(q)) : page.all.slice();
        if (page.order === "name")
            return hits.sort((a, b) => a.name.localeCompare(b.name));
        if (page.order === "new")
            return hits.sort((a, b) => b.installed - a.installed || a.name.localeCompare(b.name));
        return hits.sort((a, b) => b.size - a.size || a.name.localeCompare(b.name));
    }
    function size(bytes: real): string {
        return bytes >= 1e9 ? (bytes / 1e9).toFixed(1) + " GB" : bytes >= 1e6 ? Math.round(bytes / 1e6) + " MB" : "under 1 MB";
    }
    function total(items: var): real {
        return (items ?? []).reduce((sum, a) => sum + a.size, 0);
    }
    function load(): void {
        lister.running = true;
    }
    function remove(a: var): void {
        Updates.startRemoval(a.source === "flatpak" || a.source === "appimage" ? a.source : "pacman", a.id);
    }
    onTabChanged: page.limit = 40
    onQueryChanged: page.limit = 40

    Component.onCompleted: {
        Updates.findRun();
        page.load();
    }
    // a removal (or an update) just ended: what is installed has changed
    Connections {
        target: Updates
        function onRunActiveChanged() {
            if (!Updates.runActive)
                page.load();
        }
    }
    Process {
        id: lister
        command: ["python3", "-I", Quickshell.shellPath("scripts/apps-list.py")]
        stderr: StdioCollector { id: listerErr }
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    page.found = JSON.parse(text);
                    page.error = "";
                } catch (e) {
                    page.error = "The list of installed programs couldn't be read: " + (listerErr.text.trim() || e);
                    console.warn("AppsPage:", page.error);
                }
            }
        }
    }

    // ── which list, search, order ──
    SGroup {
        RowLayout {
            Layout.fillWidth: true
            Layout.margins: 12
            spacing: 10
            Segmented {
                small: true
                options: [
                    { label: "Apps" + (page.found ? "  " + page.found.apps.length : ""), value: "apps" },
                    { label: "Packages" + (page.found ? "  " + page.found.packages.length : ""), value: "packages" }
                ]
                current: page.tab
                onPicked: v => page.tab = v
            }
            SField {
                Layout.fillWidth: true
                placeholder: page.tab === "apps" ? "Search apps…" : "Search packages…"
                live: true
                text: page.query
                onEdited: t => page.query = t
                onEscaped: {
                    page.query = "";
                    clear();
                }
            }
            Segmented {
                small: true
                options: [{ label: "Largest", value: "size" }, { label: "Name", value: "name" }, { label: "Newest", value: "new" }]
                current: page.order
                onPicked: v => page.order = v
            }
        }
        Txt {
            Layout.fillWidth: true
            Layout.leftMargin: 18
            Layout.rightMargin: 18
            Layout.bottomMargin: 10
            font.pixelSize: 11
            color: page.error || Updates.runError ? Theme.error : Theme.subtext
            wrapMode: Text.WordWrap
            text: page.error ? page.error
                : Updates.runError ? "The removal couldn't start: " + Updates.runError
                : !page.found ? "Reading what is installed…"
                : page.tab === "apps" ? "Programs with a launcher entry: " + page.size(page.total(page.found.apps)) + " in all."
                : "Installed by hand, without a launcher entry (command-line tools and the like): " + page.size(page.total(page.found.packages)) + " in all."
        }
    }

    // ── the removal running (or just finished); the list comes back when it is closed ──
    UpdateTerminal {
        visible: Updates.runDir !== ""
        Layout.fillWidth: true
        dir: Updates.runDir
    }

    SGroup {
        visible: Updates.runDir === "" && page.list.length > 0
        Repeater {
            model: page.list.slice(0, page.limit)
            RowLayout {
                id: row
                required property var modelData
                readonly property bool kept: row.modelData.protected || row.modelData.neededBy.length > 0
                Layout.fillWidth: true
                Layout.leftMargin: 14
                Layout.rightMargin: 14
                Layout.preferredHeight: 54
                spacing: 12
                IconImage {
                    visible: page.tab === "apps"
                    implicitSize: 32
                    source: page.tab === "apps" ? Theme.icon(row.modelData.icon, "application-x-executable") : ""
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 1
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        Txt { text: row.modelData.name; font.weight: Font.DemiBold; elide: Text.ElideRight; Layout.maximumWidth: 320 }
                        Tag { visible: row.modelData.source === "aur"; text: "AUR" }
                        Tag { visible: row.modelData.source === "flatpak"; text: "Flatpak" }
                        Tag { visible: row.modelData.source === "appimage"; text: "AppImage" }
                        Tag { visible: row.modelData.hidden; text: "not in launcher"; quiet: true }
                        Tag { visible: row.modelData.protected; text: "system"; quiet: true }
                        Item { Layout.fillWidth: true }
                    }
                    Txt {
                        Layout.fillWidth: true
                        // why there is no Uninstall button says more than the description
                        text: row.modelData.neededBy.length ? "Needed by " + row.modelData.neededBy.slice(0, 4).join(", ") + (row.modelData.neededBy.length > 4 ? "…" : "")
                            : (row.modelData.name !== row.modelData.id && row.modelData.source !== "appimage" ? row.modelData.id + "  ·  " : "") + row.modelData.desc
                        font.pixelSize: 11
                        color: Theme.subtext
                        elide: Text.ElideRight
                    }
                }
                ColumnLayout {
                    spacing: 1
                    Txt { Layout.alignment: Qt.AlignRight; text: page.size(row.modelData.size); font.pixelSize: 12; font.features: { "tnum": 1 } }
                    Txt {
                        Layout.alignment: Qt.AlignRight
                        visible: row.modelData.installed > 0
                        text: Qt.formatDate(new Date(row.modelData.installed * 1000), "d MMM yyyy")
                        font.pixelSize: 10
                        color: Theme.subtext
                    }
                }
                SButton {
                    // kept its place when hidden, so the sizes stay in one column
                    opacity: row.kept ? 0 : 1
                    enabled: !row.kept
                    text: "Uninstall"
                    danger: true
                    onClicked: page.remove(row.modelData)
                }
            }
        }
        SButton {
            visible: page.list.length > page.limit
            Layout.alignment: Qt.AlignHCenter
            Layout.margins: 6
            text: "Show more (" + (page.list.length - page.limit) + " left)"
            onClicked: page.limit += 80
        }
        Item { implicitHeight: 4 }
    }
    Txt {
        visible: Updates.runDir === "" && page.found !== null && page.list.length === 0
        Layout.alignment: Qt.AlignHCenter
        Layout.margins: 20
        text: "Nothing found"
        color: Theme.subtext
    }

    component Tag: Rectangle {
        property alias text: tt.text
        property bool quiet: false
        implicitWidth: tt.implicitWidth + 12
        implicitHeight: 18
        radius: 6
        color: Qt.alpha(quiet ? Theme.text : Theme.primary, quiet ? 0.08 : 0.18)
        Txt { id: tt; anchors.centerIn: parent; font.pixelSize: 10; font.weight: Font.DemiBold; color: parent.quiet ? Theme.subtext : Theme.primary }
    }
}
