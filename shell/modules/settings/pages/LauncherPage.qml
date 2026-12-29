pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import qs
import qs.components
import qs.services
import qs.components.settings
import "../controls"

ColumnLayout {
    id: lp
    spacing: 12
    // The apps for the five "Default apps" lists and "Add a favourite", sorted out in ONE pass over the installed
    // apps and one frame after the page is up: each row filtering the whole list for itself held the page back ~165 ms.
    property var appOptions: ({})
    property var allApps: []
    readonly property var pinnable: lp.allApps.filter(o => !Config.s.launcherPinned.includes(o.value) && !Config.s.launcherHidden.includes(o.value))
    property bool appsReady: false
    readonly property var apps: DesktopEntries.applications.values
    onAppsChanged: fillApps.restart()
    readonly property var appKinds: ({ terminal: ["TerminalEmulator"], browser: ["WebBrowser"], files: ["FileManager"],
                                       music: ["Audio", "Music", "Player"], editor: ["TextEditor", "IDE"] })
    Timer {
        id: fillApps
        interval: 1
        running: true
        onTriggered: {
            const out = {};
            const all = [];
            for (const k in lp.appKinds)
                out[k] = [];
            for (const a of lp.apps) {
                if (a.noDisplay)
                    continue;
                const cats = a.categories ?? [];
                const item = { value: a.id, label: a.name, icon: a.icon };
                all.push(item);
                for (const k in lp.appKinds) {
                    if (cats.some(c => lp.appKinds[k].includes(c)))
                        out[k].push(item);
                }
            }
            for (const k in out)
                out[k].sort((x, y) => x.label.localeCompare(y.label));
            lp.appOptions = out;
            lp.allApps = all.sort((x, y) => x.label.localeCompare(y.label));
            lp.appsReady = true;
        }
    }
    Group {
        SettingRow {
            id: defaultAppsRow
            label: "Default apps"
            sub: "Opened by the keyboard shortcuts (terminal, browser, files…). System tools never appear in the launcher."
            implicitHeight: Math.max(52, defaultAppsLabel.implicitHeight + 20)
            RowLabel { id: defaultAppsLabel; anchors.left: parent.left; anchors.leftMargin: 14; anchors.verticalCenter: parent.verticalCenter; width: parent.width - 28
                label: defaultAppsRow.label; sub: defaultAppsRow.sub }
        }
        Repeater {
            model: [
                { kind: "terminal", label: "Terminal", cats: ["TerminalEmulator"] },
                { kind: "browser", label: "Browser", cats: ["WebBrowser"] },
                { kind: "files", label: "Files", cats: ["FileManager"] },
                { kind: "music", label: "Music", cats: ["Audio", "Music", "Player"] },
                { kind: "editor", label: "Editor", cats: ["TextEditor", "IDE"] }
            ]
            SettingRow {
                id: da
                required property var modelData
                readonly property var options: lp.appOptions[da.modelData.kind] ?? []
                readonly property string current: (Config.s.defaultApps ?? {})[da.modelData.kind] ?? ""
                label: da.modelData.label
                // the chosen app's name too, so searching "kitty" finds the Terminal row
                keywords: "default app " + (da.options.find(o => o.value === da.current)?.label ?? "")
                hit: SettingsSearch.matches([da.label, da.keywords]) || defaultAppsRow.hit
                implicitHeight: 52
                Txt { anchors.left: parent.left; anchors.leftMargin: 14; anchors.verticalCenter: parent.verticalCenter; text: da.label }
                Dropdown {
                    anchors.right: parent.right; anchors.rightMargin: 14; anchors.verticalCenter: parent.verticalCenter
                    width: Math.min(300, parent.width - 140)
                    options: da.options
                    current: da.current
                    placeholder: da.options.length ? "Choose…" : (lp.appsReady ? "None installed" : "")
                    onPicked: v => {
                        const m = Object.assign({}, Config.s.defaultApps ?? {});
                        m[da.modelData.kind] = v;
                        Config.s.defaultApps = m;
                    }
                }
            }
        }
    }
    Group {
        SettingRow {
            id: favRow
            label: "Favourites"
            sub: "The icon row at the top of the launcher. Click one here to unpin it; drag them in the launcher to reorder."
            keywords: "pinned pin " + Config.s.launcherPinned.map(x => DesktopEntries.byId(x)?.name ?? x).join(" ")
            implicitHeight: favFlow.implicitHeight + favLabel.height + 34
            RowLabel {
                id: favLabel
                x: 14; y: 12
                width: parent.width - 28
                label: favRow.label
                sub: favRow.sub
            }
            Flow {
                id: favFlow
                x: 14; y: favLabel.height + 22
                width: parent.width - 28
                spacing: 6
                Repeater {
                    model: Config.s.launcherPinned
                    Pill {
                        required property string modelData
                        text: (DesktopEntries.byId(modelData)?.name ?? modelData) + "  ✕"
                        onClicked: Launcher.unpin(modelData)
                    }
                }
            }
        }
        SettingRow {
            id: favAdd
            label: "Add a favourite"
            keywords: "pin app"
            hit: SettingsSearch.matches([favAdd.label, favAdd.keywords]) || favRow.hit
            implicitHeight: 52
            Txt { anchors.left: parent.left; anchors.leftMargin: 14; anchors.verticalCenter: parent.verticalCenter; text: favAdd.label }
            Dropdown {
                anchors.right: parent.right; anchors.rightMargin: 14; anchors.verticalCenter: parent.verticalCenter
                width: Math.min(300, parent.width - 160)
                options: lp.pinnable
                current: ""
                placeholder: lp.appsReady ? "Choose an app…" : ""
                onPicked: v => Launcher.pin(v)
            }
        }
    }
    Group {
        title: "Folder search"
        Toggle {
            label: "Find folders in the launcher"
            sub: "Type at least two letters of a folder's name. The folder list is rebuilt once a day, at low priority."
            keywords: "folder search index"
            key: "launcherFolders"
        }
        // the two lists the folder list is built from; a change rebuilds it a moment later
        Repeater {
            model: [
                { key: "launcherPlaces", path: true, label: "Places", placeholder: "/path/to/folder",
                  sub: "Searched besides your home folder: other drives or big folders. Click one to remove it." },
                { key: "launcherSkip", path: false, label: "Skipped folders", placeholder: "Folder name",
                  sub: "Folder names whose contents are left out, e.g. Music (the folder itself is still found). Click one to remove it." }
            ]
            SettingRow {
                id: fl
                required property var modelData
                readonly property var items: Config.s[fl.modelData.key] ?? []
                // a place is a full path (a bare name is taken as a folder in home); a skipped folder is a name only
                function add(typed: string): void {
                    let v = typed.trim().replace(/\/+$/, "");
                    if (fl.modelData.path) {
                        if (v && !v.startsWith("/") && v !== "~" && !v.startsWith("~/"))
                            v = "~/" + v;
                    } else {
                        v = v.slice(v.lastIndexOf("/") + 1);
                    }
                    if (v && !fl.items.includes(v))
                        Config.s[fl.modelData.key] = [...fl.items, v];
                }
                label: fl.modelData.label
                sub: fl.modelData.sub
                keywords: "folder search " + fl.items.join(" ")
                enabled: Config.s.launcherFolders
                opacity: enabled ? 1 : 0.45
                implicitHeight: flFlow.implicitHeight + flLabel.height + 34
                RowLabel {
                    id: flLabel
                    x: 14; y: 12
                    width: parent.width - 28
                    label: fl.label
                    sub: fl.sub
                }
                Flow {
                    id: flFlow
                    x: 14; y: flLabel.height + 22
                    width: parent.width - 28
                    spacing: 6
                    Repeater {
                        model: fl.items
                        Pill {
                            required property string modelData
                            text: modelData + "  ✕"
                            onClicked: Config.s[fl.modelData.key] = fl.items.filter(x => x !== modelData)
                        }
                    }
                    SField {
                        id: flField
                        width: 220
                        height: 30
                        radius: 15
                        placeholder: fl.modelData.placeholder
                        onEdited: t => {
                            fl.add(t);
                            flField.clear();
                        }
                    }
                }
            }
        }
        SettingRow {
            id: flBuild
            label: "Folder list"
            sub: Launcher.indexing ? "Being built…"
                : Launcher.indexedAt > 0 ? "Built " + Qt.formatDateTime(new Date(Launcher.indexedAt), Config.s.use24h ? "ddd HH:mm" : "ddd h:mm ap")
                : "Not built yet: it is built when the launcher is first opened."
            keywords: "folder search index rebuild rescan"
            enabled: Config.s.launcherFolders && !Launcher.indexing
            opacity: Config.s.launcherFolders ? 1 : 0.45
            RowLabel { anchors.left: parent.left; anchors.leftMargin: 14; anchors.verticalCenter: parent.verticalCenter; width: parent.width - 170; label: flBuild.label; sub: flBuild.sub }
            SButton {
                anchors.right: parent.right; anchors.rightMargin: 14; anchors.verticalCenter: parent.verticalCenter
                text: "Rebuild now"
                icon: "refresh"
                onClicked: Launcher.refreshIndex(true)
            }
        }
    }
    Group {
        SettingRow {
            id: hidRow
            label: "Hidden apps"
            sub: "Right-click an app in the launcher to hide it. Click one here to show it again."
            keywords: Config.s.launcherHidden.map(x => DesktopEntries.byId(x)?.name ?? x).join(" ")
            implicitHeight: hidFlow.implicitHeight + hidLabel.height + 34
            RowLabel {
                id: hidLabel
                x: 14; y: 12
                width: parent.width - 28
                label: hidRow.label
                sub: hidRow.sub
            }
            Flow {
                id: hidFlow
                x: 14; y: hidLabel.height + 22
                width: parent.width - 28
                spacing: 6
                Repeater {
                    model: Config.s.launcherHidden
                    Pill {
                        required property string modelData
                        text: (DesktopEntries.byId(modelData)?.name ?? modelData) + "  ✕"
                        onClicked: Config.s.launcherHidden = Config.s.launcherHidden.filter(x => x !== modelData)
                    }
                }
            }
        }
    }
}
