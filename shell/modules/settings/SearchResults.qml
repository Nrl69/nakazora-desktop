pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs
import qs.components
import qs.services
import "controls"

// What the search of the Settings window finds: pages, the shell's settings and Hyprland's options as the real
// controls, and the entries of the list pages (shortcuts, rules, autostart...).
ColumnLayout {
    id: results
    required property var settings         // SettingsWindow
    spacing: 14

    function indexOf(label: string): int {
        return results.settings.pages.findIndex(p => p.label === label);
    }
    // pages with shell settings, built in the results while searching
    readonly property var compPages: results.settings.pages.map((p, i) => ({ index: i, icon: p.icon, label: p.label, comp: p.comp }))
        .filter(p => !!p.comp)
    // a page whose label, description or keywords match; the keywords that matched replace the description
    readonly property var pageHits: {
        if (!results.settings.searching)
            return [];
        const out = [];
        results.settings.pages.forEach((p, i) => {
            if (p.header || !SettingsSearch.matches([p.label, p.desc, (p.keywords ?? []).join(" ")]))
                return;
            const kw = (p.keywords ?? []).filter(k => SettingsSearch.words.some(w => SettingsSearch.norm(k).includes(w)));
            const byText = SettingsSearch.matches([p.label, p.desc]);
            out.push({ index: i, icon: p.icon, label: p.label, sub: byText || !kw.length ? p.desc : kw.slice(0, 4).join("  ·  ") });
        });
        return out;
    }
    // entries of the list pages (keybinds, rules, autostart, env), rebuilt only when searching
    // starts or the data changes, not per keystroke
    readonly property var dataIndex: results.settings.searching ? results.buildData(HyprConf.d, results.configBinds) : []
    // the shortcuts of the Hyprland settings (keybinds.lua, user.lua), not only the ones made here: read once
    // per window, the first time a search starts, with the same reader the Keybinds page uses
    property var configBinds: ({})
    property bool configBindsRead: false
    readonly property bool searching: results.settings.searching
    onSearchingChanged: {
        if (searching && !configBindsRead) {
            configBindsRead = true;
            bindReader.running = true;
        }
    }
    Process {
        id: bindReader
        command: ["lua5.4", Quickshell.shellPath("scripts/hypr-binds.lua"), Config.hyprDir + "/hyprland.lua", HyprConf.target]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    results.configBinds = JSON.parse(text);
                } catch (e) {
                    console.warn("Settings search: couldn't read the shortcuts from the config reader:", e);
                }
            }
        }
        onExited: code => {
            if (code !== 0)
                console.warn("Settings search: scripts/hypr-binds.lua exited with code", code);
        }
    }
    readonly property var dataHits: results.settings.searching ? results.dataIndex.filter(e => SettingsSearch.matches([e.text, e.sub, results.settings.pages[e.index]?.label])) : []
    readonly property int dataMax: 40
    function str(v: var): string {
        return v !== null && typeof v === "object" ? JSON.stringify(v) : String(v);
    }
    // "key value, key value" of a rule's fields; true flags show as their name only
    function fields(o: var, skip: var): string {
        return Object.keys(o ?? {}).filter(k => !skip.includes(k)).map(k => o[k] === true ? k : k + " " + results.str(o[k])).join(", ");
    }
    function buildData(d: var, cfgBinds: var): var {
        const out = [];
        const add = (label, text, sub, on) => {
            const i = results.indexOf(label);
            if (i >= 0 && text)
                out.push({ index: i, icon: results.settings.pages[i].icon, text: text, sub: sub + (on === false ? "  ·  off" : "") });
        };
        for (const b of d.binds ?? []) {
            const ds = b?.dispatcher;
            const act = ds?.name ? [ds.name, ...[].concat(ds.args ?? []).map(a => results.str(a))].join(" ") : "";
            add("Keybinds", String(b?.keys ?? "") + (act ? " → " + act : ""), "Your shortcut", b?.enabled);
        }
        for (const c of cfgBinds?.shortcuts ?? [])
            add("Keybinds", c.name, Array.from(d.shortcuts?.[c.name] ?? c.default).join(", ") || "No keys", true);
        for (const b of (cfgBinds?.binds ?? []).filter(b => !b.named))
            add("Keybinds", b.flags?.description || String(b.keys), b.keys + "  ·  " + b.source, true);
        for (const r of d.windowRules ?? []) {
            const fx = results.fields(r, ["match", "name", "enabled", "id"]);
            add("Window rules", (r?.name ? r.name + ": " : "") + results.fields(r?.match, []) + (fx ? " → " + fx : ""), "Window rule", r?.enabled);
        }
        for (const r of d.layerRules ?? []) {
            const fx = results.fields(r, ["match", "name", "enabled", "id"]);
            add("Layer rules", (r?.name ? r.name + ": " : "") + results.fields(r?.match, []) + (fx ? " → " + fx : ""), "Layer rule", r?.enabled);
        }
        for (const r of d.workspaceRules ?? []) {
            const fx = results.fields(r, ["workspace", "enabled", "id"]);
            add("Workspaces", "Workspace " + results.str(r?.workspace ?? "") + (fx ? " → " + fx : ""), "Workspace rule", r?.enabled);
        }
        for (const a of d.autostart ?? [])
            add("Startup & environment", String(a?.cmd ?? ""), "Autostart", a?.enabled);
        // the cursor variables are edited on the Cursor page (the Startup page leaves them out)
        const cursorVars = ["XCURSOR_THEME", "XCURSOR_SIZE", "HYPRCURSOR_THEME", "HYPRCURSOR_SIZE"];
        for (const e of d.env ?? [])
            if (e?.name)
                add(cursorVars.includes(e.name) ? "Cursor" : "Startup & environment", e.name + " = " + String(e.value ?? ""), "Environment variable", true);
        return out;
    }
    // a page built in the results has something to show: its own Group, or one of the Groups in it
    function pageHit(item: var): bool {
        if (item.hasHit !== undefined)
            return item.hasHit;
        const c = item.children;
        for (let i = 0; i < c.length; ++i)
            if (c[i].hasHit === true)
                return true;
        return false;
    }

    readonly property bool anyShell: {
        const c = shellCol.children;
        for (let i = 0; i < c.length; ++i)
            if (c[i].shown === true)
                return true;
        return false;
    }

    Group {
        title: "Pages"
        Repeater {
            model: results.pageHits
            Jump {
                onOpened: i => results.settings.openPage(i)
                required property var modelData
                target: modelData.index
                label: modelData.label
                sub: modelData.sub
            }
        }
    }

    // shell settings: the real controls, so they can be changed right here
    ColumnLayout {
        id: shellCol
        Layout.fillWidth: true
        spacing: 12
        Repeater {
            model: results.compPages
            ColumnLayout {
                id: blk
                required property var modelData
                readonly property bool shown: ld.item !== null && results.pageHit(ld.item)
                visible: shown
                Layout.fillWidth: true
                spacing: 8
                ResultTitle { text: results.settings.pathOf(blk.modelData.index); target: blk.modelData.index; onOpened: i => results.settings.openPage(i) }
                Loader {
                    id: ld
                    // built only while searching: nothing to pay for when the box is empty
                    active: results.settings.searching
                    // fourteen pages at once held the first typed letter back ~115 ms:
                    // built in the background, each shows its rows when it is ready
                    asynchronous: true
                    Layout.fillWidth: true
                    Layout.preferredHeight: item ? item.implicitHeight : 0
                    source: results.settings.pageFile(blk.modelData.comp)
                }
            }
        }
    }

    ResultTitle { visible: hyprRes.anyHit; text: "Hyprland options" }
    HyprOptionsPage {
        id: hyprRes
        visible: hyprRes.anyHit
        Layout.fillWidth: true
        groupIds: results.settings.searching ? HyprConf.schema.groups.map(g => g.id) : []
        gradual: true
        filter: results.settings.search
    }

    Group {
        title: "Your Hyprland entries"
        Repeater {
            model: results.dataHits.slice(0, results.dataMax)
            Jump {
                onOpened: i => results.settings.openPage(i)
                required property var modelData
                target: modelData.index
                label: results.settings.pages[modelData.index].label + " › " + modelData.text
                sub: modelData.sub
            }
        }
        SettingRow {
            hit: results.dataHits.length > results.dataMax
            sub: (results.dataHits.length - results.dataMax) + " more: add a word to narrow it down"
        }
    }

    Column {
        visible: !results.pageHits.length && !results.dataHits.length && !results.anyShell && !hyprRes.anyHit
        Layout.fillWidth: true
        Layout.topMargin: 24
        spacing: 4
        Txt { anchors.horizontalCenter: parent.horizontalCenter; text: "Nothing found"; font.pixelSize: 15; font.weight: Font.DemiBold }
        Txt { anchors.horizontalCenter: parent.horizontalCenter; text: "Try fewer or other words."; color: Theme.subtext }
    }
}
