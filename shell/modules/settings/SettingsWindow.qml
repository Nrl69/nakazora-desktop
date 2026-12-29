pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower
import qs
import qs.components
import qs.services
import qs.components.settings
import "controls"
import "pages.js" as Pages

// The Settings window: a rail with Home and the sections, a search box, and a section's pages as tabs above
// the page. Every control writes straight to settings.json.
//
//   pages.js    which pages there are, and what the search finds them by
//   pages/      the shell's own settings, one file per page
//   controls/   the rows and switches those pages are made of
//   hypr/       pages for Hyprland's settings (services/HyprConf.qml saves them)
FloatingWindow {
    id: win
    title: "Nakazora Settings"
    implicitWidth: 900
    implicitHeight: 620
    // the window itself is see-through: the card below draws it, so it can open like the launcher
    color: "transparent"
    readonly property color bg: Theme.light ? "#f4f4f4" : "#0b0b0b"
    // closed from outside (Super+Q, the window's close): already gone, no closing animation
    onClosed: { Panels.settings = false; Panels.settingsAlive = false; }

    // starts on the page asked for; not a binding (writing it back below made a binding loop)
    property int page: 1
    // Home shows instead of a page (the window opens on it, unless a page was asked for)
    property bool home: true
    readonly property bool advanced: Config.s.settingsAdvanced
    Component.onCompleted: {
        SettingsSearch.query = "";
        home = !Panels.settingsLabel;
        page = Panels.settingsLabel ? win.pageByLabel(Panels.settingsLabel) : win.pageAt(Math.max(1, Panels.settingsPage));
        Panels.settingsLabel = "";
        t = Qt.binding(() => Panels.settings ? 1 : 0);
    }
    // the query lives in a singleton that outlives the window: an old search must not hide rows next time
    Component.onDestruction: SettingsSearch.query = ""
    function pageByLabel(label: string): int {
        const i = win.pages.findIndex(p => p.label === label);
        return i >= 0 ? i : win.pageAt(1);
    }
    // opening a page from outside (shortcut / IPC) while the window is already open
    Connections {
        target: Panels
        function onSettingsLabelChanged() {
            if (Panels.settingsLabel !== "") {
                win.search = "";
                win.home = false;
                win.page = win.pageByLabel(Panels.settingsLabel);
                Panels.settingsLabel = "";
            }
        }
        function onSettingsPageChanged() {
            if (Panels.settingsPage !== win.page && Panels.settingsPage > 0) {
                win.search = "";
                win.home = false;
                win.page = win.pageAt(Panels.settingsPage);
            }
        }
    }
    // a header index (or one past the end) asked from outside shows the page under it / the first page
    function pageAt(i: int): int {
        if (i >= win.pages.length)
            return 1;
        return win.pages[i].header ? i + 1 : i;
    }
    function openPage(i: int): void {
        win.search = "";
        win.home = false;
        win.page = i;
    }
    function goHome(): void {
        win.search = "";
        win.home = true;
    }
    // the sections of the rail: each header of `pages` with the pages under it
    readonly property var sections: {
        const out = [];
        win.pages.forEach((p, i) => {
            if (p.header)
                out.push({ label: p.header, icon: p.icon, pages: [] });
            else if (out.length)
                out[out.length - 1].pages.push(i);
        });
        return out;
    }
    function sectionOf(i: int): int {
        return win.sections.findIndex(sec => sec.pages.includes(i));
    }
    readonly property int curSection: win.home || win.searching ? -1 : win.sectionOf(win.page)
    // a section's pages as shown: without the advanced ones unless Advanced is on (the open page always shows)
    function shownPages(sec: int): var {
        return (win.sections[sec]?.pages ?? []).filter(i => win.advanced || !win.pages[i].adv || (!win.home && i === win.page));
    }
    // a click on a section: the page you last had open there, else its first
    property var lastIn: ({})
    function openSection(sec: int): void {
        const shown = win.shownPages(sec);
        const last = win.lastIn[sec];
        win.openPage(last !== undefined && shown.includes(last) ? last : shown[0]);
    }
    onPageChanged: {
        Panels.settingsPage = win.page;
        const sec = win.sectionOf(win.page);
        if (sec >= 0)
            win.lastIn[sec] = win.page;
    }
    // Home's tiles: the pages opened most
    readonly property var favourites: ["Island", "Wallpaper", "Appearance", "Monitors", "Animations", "Keybinds", "Notifications", "Power & idle", "Updates"]
    // a page of the shell's own settings: pages/<name>.qml
    function pageFile(name: string): string {
        return name ? Qt.resolvedUrl("pages/" + name + ".qml") : "";
    }
    readonly property var pages: Pages.LIST
    // raw box text (trimming it here would eat the space while you type a second word); the words are SettingsSearch's
    property string search: ""
    readonly property bool searching: SettingsSearch.active
    onSearchChanged: {
        SettingsSearch.query = search;
        flick.contentY = 0;
    }
    readonly property var cur: win.pages[win.page] ?? {}

    // ── search ────────────────────────────────────────────
    function indexOf(label: string): int {
        return win.pages.findIndex(p => p.label === label);
    }
    // pages with shell settings, built in the results while searching
    readonly property var compPages: win.pages.map((p, i) => ({ index: i, icon: p.icon, label: p.label, comp: p.comp }))
        .filter(p => !!p.comp)
    // a page whose label, description or keywords match; the keywords that matched replace the description
    readonly property var pageHits: {
        if (!win.searching)
            return [];
        const out = [];
        win.pages.forEach((p, i) => {
            if (p.header || !SettingsSearch.matches([p.label, p.desc, (p.keywords ?? []).join(" ")]))
                return;
            const kw = (p.keywords ?? []).filter(k => SettingsSearch.words.some(w => SettingsSearch.norm(k).includes(w)));
            const byText = SettingsSearch.matches([p.label, p.desc]);
            out.push({ index: i, icon: p.icon, label: p.label, sub: byText || !kw.length ? p.desc : kw.slice(0, 4).join("  ·  ") });
        });
        return out;
    }
    // your own entries in the list pages (keybinds, rules, autostart, env), rebuilt only when searching
    // starts or the data changes, not per keystroke
    readonly property var dataIndex: win.searching ? win.buildData(HyprConf.d, win.configBinds) : []
    // the shortcuts of the Hyprland settings (keybinds.lua, user.lua), not only the ones made here: read once
    // per window, the first time a search starts, with the same reader the Keybinds page uses
    property var configBinds: []
    property bool configBindsRead: false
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
                    win.configBinds = JSON.parse(text).binds ?? [];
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
    readonly property var dataHits: win.searching ? win.dataIndex.filter(e => SettingsSearch.matches([e.text, e.sub, win.pages[e.index]?.label])) : []
    readonly property int dataMax: 40
    function str(v: var): string {
        return v !== null && typeof v === "object" ? JSON.stringify(v) : String(v);
    }
    // "key value, key value" of a rule's fields; true flags show as their name only
    function fields(o: var, skip: var): string {
        return Object.keys(o ?? {}).filter(k => !skip.includes(k)).map(k => o[k] === true ? k : k + " " + win.str(o[k])).join(", ");
    }
    function buildData(d: var, cfgBinds: var): var {
        const out = [];
        const add = (label, text, sub, on) => {
            const i = win.indexOf(label);
            if (i >= 0 && text)
                out.push({ index: i, icon: win.pages[i].icon, text: text, sub: sub + (on === false ? "  ·  off" : "") });
        };
        for (const b of d.binds ?? []) {
            const ds = b?.dispatcher;
            const act = ds?.name ? [ds.name, ...[].concat(ds.args ?? []).map(a => win.str(a))].join(" ") : "";
            add("Keybinds", String(b?.keys ?? "") + (act ? " → " + act : ""), "Your shortcut", b?.enabled);
        }
        // the reader also returns the ones above (it reads the generated file too): list each shortcut once
        const own = out.map(e => e.text);
        for (const b of cfgBinds ?? []) {
            const ds = b?.dispatcher;
            const act = ds?.name ? [ds.name, ...[].concat(ds.args ?? []).map(a => win.str(a))].join(" ") : "";
            const text = String(b?.keys ?? "") + (act ? " → " + act : "");
            if (!own.includes(text))
                add("Keybinds", text, "Existing shortcut" + (b?.source ? "  ·  " + b.source : ""), true);
        }
        for (const k of d.unbinds ?? [])
            add("Keybinds", win.str(k), "Existing shortcut, switched off", true);
        for (const r of d.windowRules ?? []) {
            const fx = win.fields(r, ["match", "name", "enabled", "id"]);
            add("Window rules", (r?.name ? r.name + ": " : "") + win.fields(r?.match, []) + (fx ? " → " + fx : ""), "Window rule", r?.enabled);
        }
        for (const r of d.layerRules ?? []) {
            const fx = win.fields(r, ["match", "name", "enabled", "id"]);
            add("Layer rules", (r?.name ? r.name + ": " : "") + win.fields(r?.match, []) + (fx ? " → " + fx : ""), "Layer rule", r?.enabled);
        }
        for (const r of d.workspaceRules ?? []) {
            const fx = win.fields(r, ["workspace", "enabled", "id"]);
            add("Workspaces", "Workspace " + win.str(r?.workspace ?? "") + (fx ? " → " + fx : ""), "Workspace rule", r?.enabled);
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

    // opening / closing: the launcher's animation. A line appears in the middle and grows to the window's
    // width, then opens up and down to the full window; the content fades in at the end. Closing runs it
    // backwards. Hyprland's own animation, border, shadow and blur are off for this window (rules.lua),
    // so they don't show the full-size window around the line.
    property real t: 0
    Behavior on t { NumberAnimation { duration: Config.animations ? Math.round(Config.s.animSpeed * 1.5) : 0 } }
    onTChanged: if (t <= 0 && !Panels.settings) Panels.settingsAlive = false
    EasingCurve { id: ease; curve.type: Easing.OutCubic }
    function phase(from: real, to: real): real {
        return ease.valueAt(Math.max(0, Math.min(1, (t - from) / (to - from))));
    }
    readonly property real line: 4

    Rectangle {
        id: card
        anchors.centerIn: parent
        width: win.line * 2 + (win.width - win.line * 2) * win.phase(0, 0.4)
        height: win.line + (win.height - win.line) * win.phase(0.3, 1)
        radius: Math.min(Config.s.rounding * 1.4, height / 2)
        color: win.bg
        opacity: Math.min(1, win.t * 4)
        // the 1 px window border Hyprland drew before (accent while focused), faded in with the content
        border.width: 1
        border.color: Qt.alpha(card.Window.active ? Theme.primary : Theme.subtext, (card.Window.active ? 0.9 : 0.07) * win.phase(0.6, 1))

        // Ctrl+F anywhere in the window: to the search box
        Shortcut {
            sequence: "Ctrl+F"
            onActivated: searchBox.takeFocus()
        }

        Item {
            anchors.fill: parent
            clip: true
            opacity: win.phase(0.6, 1)
            Item {
                // laid out at the final size from the start, so nothing reflows while the card opens
                anchors.centerIn: parent
                width: win.width
                height: win.height
                RowLayout {
                    anchors.fill: parent
                    spacing: 0

                    // rail: Home, the six sections, and the Advanced switch at the bottom
                    Rectangle {
                        Layout.fillHeight: true
                        Layout.preferredWidth: 92
                        Layout.leftMargin: 12
                        Layout.topMargin: 12
                        Layout.bottomMargin: 12
                        radius: 22
                        color: Theme.container
                        Column {
                            y: 12
                            width: parent.width
                            spacing: 4
                            RailItem { icon: "home"; label: "Home"; on: win.home && !win.searching; onClicked: win.goHome() }
                            Item { width: 1; height: 6 }
                            Repeater {
                                model: win.sections
                                RailItem {
                                    required property var modelData
                                    required property int index
                                    icon: modelData.icon
                                    label: modelData.label
                                    on: win.curSection === index
                                    onClicked: win.openSection(index)
                                }
                            }
                        }
                        RailItem {
                            anchors.bottom: parent.bottom
                            anchors.bottomMargin: 10
                            icon: "tune"
                            label: "Advanced"
                            on: win.advanced
                            onClicked: Config.s.settingsAdvanced = !Config.s.settingsAdvanced
                        }
                    }

                    // inset from the window's top and bottom like the sidebar: clipped at the window's own edge,
                    // the pages scrolled over its border line and out through its round corners
                    ColumnLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.topMargin: 12
                    Layout.bottomMargin: 12
                    spacing: 10
                    // the search box: always on top, has the keyboard when the window opens (just type)
                    SField {
                        id: searchBox
                        Layout.fillWidth: true
                        Layout.leftMargin: 24
                        Layout.rightMargin: 24
                        Layout.preferredHeight: 40
                        radius: 20
                        placeholder: "Search settings…"
                        live: true
                        text: win.search
                        onEdited: t => win.search = t
                        onEscaped: win.search = ""
                        Component.onCompleted: if (win.home) takeFocus()
                    }
                    Flickable {
                        id: flick
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        contentHeight: col.implicitHeight + 16
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds
                        ColumnLayout {
                            id: col
                            x: 24; y: 8
                            width: flick.width - 48
                            spacing: 12

                            // page change: back to the top, then the new page fades in and rises 12 px. A whole-pixel
                            // Translate (not y / Layout margins): nothing is re-laid out per frame and the pixel-snapped
                            // NativeRendering text stays locked to its cards.
                            property real rise: 0
                            transform: Translate { y: Math.round(col.rise) }
                            ParallelAnimation {
                                id: pageIn
                                Anim { target: col; property: "opacity"; from: 0; to: 1; spring: false; ms: 200 }
                                Anim { target: col; property: "rise"; from: 12; to: 0; spring: false; ms: 300 }
                            }
                            Connections {
                                target: win
                                function onPageChanged() { flick.contentY = 0; pageIn.restart(); }
                                function onHomeChanged() { flick.contentY = 0; pageIn.restart(); }
                                // the results come in (and go) like a page
                                function onSearchingChanged() { pageIn.restart(); }
                            }

                            // ── Home: the most used pages as tiles, then every page by section ──
                            ColumnLayout {
                                visible: win.home && !win.searching
                                Layout.fillWidth: true
                                spacing: 12
                                Txt { text: "Settings"; font.pixelSize: 22; font.weight: Font.DemiBold; Layout.leftMargin: 4 }
                                Grid {
                                    id: tiles
                                    Layout.fillWidth: true
                                    columns: 3
                                    spacing: 10
                                    Repeater {
                                        model: win.favourites.map(l => win.indexOf(l)).filter(i => i >= 0)
                                        Rectangle {
                                            id: tile
                                            required property int modelData
                                            readonly property var p: win.pages[modelData]
                                            width: (col.width - 2 * tiles.spacing) / 3
                                            height: 96
                                            radius: 22
                                            color: tileArea.containsMouse ? Theme.containerHigh : Theme.container
                                            Behavior on color { CAnim {} }
                                            Rectangle {
                                                x: 14; y: 14
                                                width: 34; height: 34; radius: 17
                                                color: tileArea.containsMouse ? Theme.primary : Theme.containerHigh
                                                Behavior on color { CAnim {} }
                                                Icon { anchors.centerIn: parent; text: tile.p.icon; size: 18; fill: 1; color: tileArea.containsMouse ? Theme.primaryText : Theme.primary }
                                            }
                                            Txt { x: 58; y: 14; width: parent.width - 70; text: tile.p.label; font.pixelSize: 14; font.weight: Font.DemiBold }
                                            Txt {
                                                x: 58; y: 34
                                                width: parent.width - 70
                                                height: 48
                                                text: tile.p.desc
                                                color: Theme.subtext
                                                font.pixelSize: 11
                                                wrapMode: Text.WordWrap
                                                maximumLineCount: 3
                                                verticalAlignment: Text.AlignTop
                                            }
                                            MouseArea { id: tileArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: win.openPage(tile.modelData) }
                                        }
                                    }
                                }
                                // the whole map: every section with its pages
                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.topMargin: 4
                                    implicitHeight: map.implicitHeight + 24
                                    radius: 22
                                    color: Theme.container
                                    Column {
                                        id: map
                                        x: 16; y: 12
                                        width: parent.width - 32
                                        spacing: 8
                                        Repeater {
                                            model: win.sections
                                            Row {
                                                id: secRow
                                                required property var modelData
                                                required property int index
                                                spacing: 10
                                                Txt { width: 70; height: 30; text: secRow.modelData.label; color: Theme.subtext; font.pixelSize: 12; font.weight: Font.DemiBold }
                                                Flow {
                                                    width: map.width - 80
                                                    spacing: 6
                                                    Repeater {
                                                        model: win.shownPages(secRow.index)
                                                        PageTab {
                                                            required property int modelData
                                                            label: win.pages[modelData].label
                                                            quiet: true
                                                            onClicked: win.openPage(modelData)
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            // ── searching: what for ──
                            Txt {
                                visible: win.searching
                                Layout.leftMargin: 4
                                text: "Results for “" + win.search.trim() + "”"
                                font.pixelSize: 16
                                font.weight: Font.DemiBold
                            }

                            // ── a page: its section's pages as tabs, and what the page is for ──
                            Flow {
                                visible: !win.home && !win.searching
                                Layout.fillWidth: true
                                spacing: 6
                                Repeater {
                                    model: win.curSection >= 0 ? win.shownPages(win.curSection) : []
                                    PageTab {
                                        required property int modelData
                                        icon: win.pages[modelData].icon
                                        label: win.pages[modelData].label
                                        on: win.page === modelData
                                        onClicked: win.openPage(modelData)
                                    }
                                }
                            }
                            Txt {
                                visible: !win.home && !win.searching
                                Layout.fillWidth: true
                                Layout.leftMargin: 4
                                text: win.cur.desc ?? ""
                                color: Theme.subtext
                                wrapMode: Text.WordWrap
                            }

                            // ── search results ──
                            ColumnLayout {
                                id: results
                                visible: win.searching
                                Layout.fillWidth: true
                                spacing: 12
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
                                        model: win.pageHits
                                        Jump {
                                            onOpened: i => win.openPage(i)
                                            required property var modelData
                                            target: modelData.index
                                            icon: modelData.icon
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
                                        model: win.compPages
                                        ColumnLayout {
                                            id: blk
                                            required property var modelData
                                            readonly property bool shown: ld.item !== null && win.pageHit(ld.item)
                                            visible: shown
                                            Layout.fillWidth: true
                                            spacing: 8
                                            ResultTitle { icon: blk.modelData.icon; text: blk.modelData.label; target: blk.modelData.index; onOpened: i => win.openPage(i) }
                                            Loader {
                                                id: ld
                                                // built only while searching: nothing to pay for when the box is empty
                                                active: win.searching
                                                // fourteen pages at once held the first typed letter back ~115 ms:
                                                // built in the background, each shows its rows when it is ready
                                                asynchronous: true
                                                Layout.fillWidth: true
                                                Layout.preferredHeight: item ? item.implicitHeight : 0
                                                source: win.pageFile(blk.modelData.comp)
                                            }
                                        }
                                    }
                                }

                                ResultTitle { visible: hyprRes.anyHit; icon: "tune"; text: "Hyprland options" }
                                HyprOptionsPage {
                                    id: hyprRes
                                    visible: hyprRes.anyHit
                                    Layout.fillWidth: true
                                    groupIds: win.searching ? HyprConf.schema.groups.map(g => g.id) : []
                                    gradual: true
                                    filter: win.search
                                }

                                Group {
                                    title: "Your Hyprland entries"
                                    Repeater {
                                        model: win.dataHits.slice(0, win.dataMax)
                                        Jump {
                                            onOpened: i => win.openPage(i)
                                            required property var modelData
                                            target: modelData.index
                                            icon: modelData.icon
                                            label: win.pages[modelData.index].label + " › " + modelData.text
                                            sub: modelData.sub
                                        }
                                    }
                                    SettingRow {
                                        hit: win.dataHits.length > win.dataMax
                                        implicitHeight: 40
                                        Txt { x: 14; anchors.verticalCenter: parent.verticalCenter; text: (win.dataHits.length - win.dataMax) + " more: add a word to narrow it down"; color: Theme.subtext }
                                    }
                                }

                                Column {
                                    visible: !win.pageHits.length && !win.dataHits.length && !results.anyShell && !hyprRes.anyHit
                                    Layout.fillWidth: true
                                    Layout.topMargin: 24
                                    spacing: 4
                                    Txt { anchors.horizontalCenter: parent.horizontalCenter; text: "Nothing found"; font.pixelSize: 15; font.weight: Font.DemiBold }
                                    Txt { anchors.horizontalCenter: parent.horizontalCenter; text: "Try fewer or other words."; color: Theme.subtext }
                                }
                            }

                            // ── the page ──
                            // each part is only in the layout when the page has it: an empty Loader kept the previous
                            // page's height, which pushed the Hyprland option pages (General, Input, Other…) far down
                            Loader {
                                id: compLoader
                                visible: !win.searching && !win.home && !!win.cur.comp
                                Layout.fillWidth: true
                                Layout.preferredHeight: item ? item.implicitHeight : 0
                                source: win.pageFile(win.cur.comp ?? "")
                            }
                            Loader {
                                id: pageLoader
                                visible: !win.searching && !win.home && !!win.cur.url
                                Layout.fillWidth: true
                                Layout.preferredHeight: item ? item.implicitHeight : 0
                                source: win.cur.url ? Qt.resolvedUrl(win.cur.url) : ""
                                // big pages (Keybinds, Monitors…) are built off the drawing thread: the window keeps
                                // moving while they load, then the page fades in
                                asynchronous: true
                                opacity: status === Loader.Ready ? 1 : 0
                                Behavior on opacity { Anim { spring: false; ms: 160 } }
                            }
                            Txt {
                                visible: !win.searching && !win.home && !!win.cur.url && pageLoader.status === Loader.Error
                                text: "This page isn't available yet."
                                color: Theme.subtext
                            }
                            // the raw Hyprland option lists: on pages made only of them, and under the other pages
                            // with Advanced on
                            HyprOptionsPage {
                                visible: !win.searching && !win.home && !!win.cur.groups && (win.advanced || (!win.cur.comp && !win.cur.url))
                                Layout.fillWidth: true
                                groupIds: visible ? win.cur.groups : []
                            }
                        }
                    }
                    }
                }
            }
        }
    }
}
