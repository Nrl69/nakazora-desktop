pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import qs
import qs.components
import qs.services
import qs.components.settings
import "../controls"

Columns {
    id: lp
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
    Side {
        Group {
            title: "Default apps"
            Repeater {
                model: [
                    { kind: "terminal", label: "Terminal" },
                    { kind: "browser", label: "Browser" },
                    { kind: "files", label: "Files" },
                    { kind: "music", label: "Music" },
                    { kind: "editor", label: "Editor" }
                ]
                Pick {
                    id: da
                    required property var modelData
                    label: da.modelData.label
                    // the chosen app's name too, so searching "kitty" finds the Terminal row
                    keywords: "default apps " + (da.options.find(o => o.value === da.current)?.label ?? "")
                    wide: 210
                    options: lp.appOptions[da.modelData.kind] ?? []
                    current: (Config.s.defaultApps ?? {})[da.modelData.kind] ?? ""
                    placeholder: da.options.length ? "Choose…" : (lp.appsReady ? "None installed" : "")
                    onPicked: v => {
                        const m = Object.assign({}, Config.s.defaultApps ?? {});
                        m[da.modelData.kind] = v;
                        Config.s.defaultApps = m;
                    }
                }
            }
        }
        Group {
            Toggle {
                label: "Find folders too"
                sub: "From the second letter of their name on."
                keywords: "find folders in the launcher folder search index"
                key: "launcherFolders"
            }
            More {
                hint: "other drives, skipped folders, rebuild"
                keys: ["launcherPlaces", "launcherSkip"]
                // the two lists the folder list is built from; a change rebuilds it a moment later
                Repeater {
                    model: [
                        { key: "launcherPlaces", path: true, label: "Places", placeholder: "/path/to/folder", sub: "Searched besides your home folder." },
                        { key: "launcherSkip", path: false, label: "Skipped folders", placeholder: "Folder name", sub: "What is in folders of this name isn't listed." }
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
                        below: Flow {
                            width: parent.width
                            spacing: 6
                            Repeater {
                                model: fl.items
                                Pill {
                                    required property string modelData
                                    text: modelData
                                    onClicked: Config.s[fl.modelData.key] = fl.items.filter(x => x !== modelData)
                                }
                            }
                            SField {
                                id: flField
                                width: 180
                                height: 28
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
                    label: "Folder list"
                    sub: Launcher.indexing ? "Being built…"
                        : Launcher.indexedAt > 0 ? "Built " + Qt.formatDateTime(new Date(Launcher.indexedAt), Config.s.use24h ? "ddd HH:mm" : "ddd h:mm ap") + ", new every day"
                        : "Built when the launcher is first opened."
                    keywords: "folder search index rebuild rescan"
                    enabled: Config.s.launcherFolders && !Launcher.indexing
                    SButton { text: "Rebuild"; icon: "refresh"; onClicked: Launcher.refreshIndex(true) }
                }
            }
        }
    }
    Side {
        Group {
            SettingRow {
                label: "Favourites"
                sub: "The row at the top of the launcher. Drag them there to change the order."
                keywords: "pinned pin add a favourite " + Config.s.launcherPinned.map(x => DesktopEntries.byId(x)?.name ?? x).join(" ")
                below: Flow {
                    width: parent.width
                    spacing: 6
                    Repeater {
                        model: Config.s.launcherPinned
                        Pill {
                            required property string modelData
                            text: DesktopEntries.byId(modelData)?.name ?? modelData
                            onClicked: Launcher.unpin(modelData)
                        }
                    }
                    Dropdown {
                        width: 180
                        height: 28
                        options: lp.pinnable
                        current: ""
                        placeholder: lp.appsReady ? "Add an app…" : ""
                        onPicked: v => Launcher.pin(v)
                    }
                }
            }
        }
        Group {
            SettingRow {
                label: "Hidden apps"
                sub: "Right-click an app in the launcher to hide it."
                keywords: Config.s.launcherHidden.map(x => DesktopEntries.byId(x)?.name ?? x).join(" ")
                below: Flow {
                    width: parent.width
                    spacing: 6
                    Repeater {
                        model: Config.s.launcherHidden
                        Pill {
                            required property string modelData
                            text: DesktopEntries.byId(modelData)?.name ?? modelData
                            onClicked: Config.s.launcherHidden = Config.s.launcherHidden.filter(x => x !== modelData)
                        }
                    }
                }
            }
        }
    }
}
