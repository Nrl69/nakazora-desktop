pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland
import qs
import qs.components
import qs.services
import qs.components.settings
import "controls"
import "preview"   // makes its files known to each other; the previews themselves are loaded by name
import "pages.js" as Pages

// The Settings window: a rail with the sections, a section's pages as tabs, a search box, and the page with a live
// preview above it where there is something to see. The changes on pages with a preview wait for Save
// (services/Draft.qml); the other controls write straight to settings.json.
//
//   pages.js            which pages there are, and what the search finds them by
//   pages/              the shell's own settings, one file per page
//   controls/           the rows and columns those pages are made of
//   preview/            the live previews
//   hypr/               pages for Hyprland's settings (services/HyprConf.qml saves them)
//   SearchResults.qml   what the search found
//   SaveBar.qml         Save and Discard, while changes wait
FloatingWindow {
    id: win
    title: "Nakazora Settings"
    readonly property var room: Quickshell.screens.find(sc => sc.name === Hyprland.focusedMonitor?.name) ?? Quickshell.screens[0]
    implicitWidth: Math.min(1120, Math.round((room?.width ?? 1280) * 0.92))
    implicitHeight: Math.min(760, Math.round((room?.height ?? 800) * 0.86))
    minimumSize: Qt.size(760, 480)
    // the window itself is see-through: the card below draws it, so it can open like the launcher
    color: "transparent"
    // closed from outside (Super+Q, the window's close): already gone, no closing animation. Unsaved changes are still
    // there the next time.
    property bool gone: false
    onClosed: { gone = true; Panels.settings = false; Panels.settingsAlive = false; }
    // closed with the shortcut while changes wait: it stays open and asks. The shortcut again takes the question away.
    Connections {
        target: Panels
        function onSettingsChanged() {
            if (Panels.settings || win.gone)
                return;
            if (card.Window.activeFocusItem?.saves)
                card.forceActiveFocus();   // takes what was typed without Enter
            if (Draft.count === 0)
                return;
            Panels.settings = true;
            if (ask.visible)
                ask.close();
            else
                ask.open();
            // it may be on another workspace
            Hyprland.dispatch(`hl.dsp.focus({ window = "title:^Nakazora Settings$" })`);
        }
    }
    function leave(): void {
        Draft.discard();
        Panels.settings = false;
    }

    // see-through like the island and the panels, but never so much that small text gets hard to read over a bright
    // window. It opens solid and turns to glass once it is fully open: Hyprland blurs the whole window, so the blur
    // would show around the growing card.
    readonly property bool glass: Config.transparency && Config.blur && t >= 1 && Panels.settings
    property real shade: glass ? Math.max(Theme.light ? 0.88 : 0.8, Config.s.opacity) : 1
    Behavior on shade { Anim { spring: false; ms: win.glass ? 180 : 110 } }
    readonly property bool blurred: glass || shade < 0.98
    readonly property color bg: Qt.alpha(Theme.light ? "#f4f4f4" : "#0b0b0b", shade)
    onBlurredChanged: Hyprland.dispatch(`hl.dsp.window.set_prop({ prop = "no_blur", value = "${blurred ? "false" : "true"}", window = "title:^Nakazora Settings$" })`)

    // starts on the page asked for, else on the one open last; not a binding (writing it back below made a loop)
    property int page: 1
    readonly property bool advanced: Config.s.settingsAdvanced
    Component.onCompleted: {
        SettingsSearch.query = "";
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
                win.page = win.pageByLabel(Panels.settingsLabel);
                Panels.settingsLabel = "";
            }
        }
        function onSettingsPageChanged() {
            if (Panels.settingsPage !== win.page && Panels.settingsPage > 0) {
                win.search = "";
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
        win.page = i;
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
    readonly property int curSection: win.searching ? -1 : win.sectionOf(win.page)
    // a section's pages as shown: without the advanced ones unless Advanced is on (the open page always shows)
    function shownPages(sec: int): var {
        return (win.sections[sec]?.pages ?? []).filter(i => win.advanced || !win.pages[i].adv || i === win.page);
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
    // "Desktop › Clock"
    function pathOf(i: int): string {
        return (win.sections[win.sectionOf(i)]?.label ?? "") + " › " + win.pages[i].label;
    }
    // the open page's own settings
    component OwnPage: Loader {
        property bool on
        visible: on
        Layout.fillWidth: true
        Layout.preferredHeight: item ? item.implicitHeight : 0
        source: on ? win.pageFile(win.cur.comp) : ""
    }
    // a page of the shell's own settings: pages/<name>.qml
    function pageFile(name: string): string {
        return name ? Qt.resolvedUrl("pages/" + name + ".qml") : "";
    }
    readonly property var pages: Pages.LIST
    // raw box text (trimming it here would eat the space while you type a second word); the words are SettingsSearch's
    property string search: ""
    readonly property bool searching: SettingsSearch.active
    property var configBinds: null   // what SearchResults read from the Hyprland settings, null before the first search
    onSearchChanged: {
        SettingsSearch.query = search;
        flick.contentY = 0;
    }
    readonly property var cur: win.pages[win.page] ?? {}

    // opening / closing: the launcher's animation. A line appears in the middle and grows to the window's
    // width, then opens up and down to the full window; the content fades in at the end. Closing runs it
    // backwards. Hyprland's own animation, border and shadow are off for this window (rules.lua), so they don't
    // show the full-size window around the line.
    property real t: 0
    Behavior on t { NumberAnimation { duration: Config.animations ? Math.round(Config.s.animSpeed * 1.5) : 0 } }
    onTChanged: if (t <= 0 && !Panels.settings) Panels.settingsAlive = false
    EasingCurve { id: ease; curve.type: Easing.OutCubic }
    function phase(from: real, to: real): real {
        return ease.valueAt(Math.max(0, Math.min(1, (t - from) / (to - from))));
    }
    readonly property real line: 4

    // A press beside a text field that `savesOnLeave` ends typing there. It lies on top of everything and passes every
    // press on to what is below.
    MouseArea {
        id: beside
        anchors.fill: parent
        z: 1000
        property real pressY: 0
        onPressed: press => {
            const field = Window.activeFocusItem?.saves;
            if (field && !field.contains(beside.mapToItem(field, press.x, press.y)))
                card.forceActiveFocus();   // it saves when it loses the focus
            pressY = press.y;
            press.accepted = false;
        }
    }
    Rectangle {
        id: card
        anchors.centerIn: parent
        width: win.line * 2 + (win.width - win.line * 2) * win.phase(0, 0.4)
        height: win.line + (win.height - win.line) * win.phase(0.3, 1)
        radius: Math.min(Config.s.rounding * 1.4, height / 2)
        color: win.bg
        opacity: Math.min(1, win.t * 4)
        // the border, faded in with the content
        border.width: 1
        border.color: Qt.alpha(Theme.text, 0.13 * win.phase(0.6, 1))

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

                    // rail: the sections, and the Advanced switch at the bottom
                    Item {
                        Layout.fillHeight: true
                        Layout.preferredWidth: 88
                        Column {
                            y: 20
                            width: parent.width
                            spacing: 6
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
                        Column {
                            anchors.bottom: parent.bottom
                            anchors.bottomMargin: 18
                            width: parent.width
                            spacing: 6
                            SSwitch {
                                anchors.horizontalCenter: parent.horizontalCenter
                                scale: 0.85
                                on: win.advanced
                                onToggled: Config.s.settingsAdvanced = !Config.s.settingsAdvanced
                            }
                            Txt { anchors.horizontalCenter: parent.horizontalCenter; text: "Advanced"; font.pixelSize: 11; color: Theme.subtext }
                        }
                        Rectangle { anchors.right: parent.right; width: 1; height: parent.height; color: SLook.edge }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.topMargin: 18
                        Layout.bottomMargin: 1
                        spacing: 0

                        RowLayout {
                            Layout.fillWidth: true
                            Layout.leftMargin: 28
                            Layout.rightMargin: 28
                            spacing: 20
                            Txt {
                                Layout.fillWidth: true
                                text: win.searching ? "Results" : (win.sections[win.curSection]?.label ?? "")
                                font.pixelSize: 21
                                font.weight: Font.Bold
                            }
                            // has the keyboard when the window opens (just type)
                            SField {
                                id: searchBox
                                Layout.preferredWidth: 300
                                Layout.preferredHeight: 36
                                icon: "search"
                                placeholder: "Search all settings"
                                hint: win.searching ? "Esc" : "Ctrl F"
                                live: true
                                text: win.search
                                onEdited: t => win.search = t
                                onEscaped: win.search = ""
                                Component.onCompleted: takeFocus()
                            }
                        }

                        // the section's pages, on a line
                        Item {
                            visible: !win.searching
                            Layout.fillWidth: true
                            Layout.leftMargin: 28
                            Layout.rightMargin: 28
                            Layout.topMargin: 10
                            implicitHeight: tabs.implicitHeight
                            Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: SLook.edge }
                            Flow {
                                id: tabs
                                width: parent.width
                                spacing: 24
                                Repeater {
                                    model: win.curSection >= 0 ? win.shownPages(win.curSection) : []
                                    PageTab {
                                        required property int modelData
                                        label: win.pages[modelData].label
                                        on: win.page === modelData
                                        onClicked: win.openPage(modelData)
                                    }
                                }
                            }
                        }

                        Flickable {
                            id: flick
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            contentHeight: col.implicitHeight + 40
                            clip: true
                            boundsBehavior: Flickable.StopAtBounds
                            // a change on the last visible row brings up the Save bar over it: move the row up
                            Connections {
                                target: saveBar
                                function onOpenChanged() {
                                    const hidden = beside.pressY + 40 - (win.height - saveBar.full);
                                    if (saveBar.open && hidden > 0) {
                                        makeRoom.to = Math.min(flick.contentY + hidden, Math.max(0, flick.contentHeight - flick.height + saveBar.full));
                                        makeRoom.restart();
                                    }
                                }
                            }
                            Anim { id: makeRoom; target: flick; property: "contentY"; spring: false; ms: 200 }
                            // how far down it is, on the right edge
                            Rectangle {
                                parent: flick
                                visible: flick.visibleArea.heightRatio < 1
                                anchors.right: parent.right
                                anchors.rightMargin: 8
                                y: flick.visibleArea.yPosition * flick.height
                                width: 4; radius: 2
                                height: Math.max(30, flick.visibleArea.heightRatio * flick.height)
                                color: SLook.hover
                            }
                            ColumnLayout {
                                id: col
                                x: 28; y: 16
                                width: flick.width - 56
                                spacing: 14

                                // page change: back to the top, then the new page fades in and rises 12 px (a Translate: nothing
                                // is laid out again per frame). The preview above it stays when the next page has the same one.
                                property real rise: 0
                                property real seen: 1
                                ParallelAnimation {
                                    id: pageIn
                                    Anim { target: col; property: "seen"; from: 0; to: 1; spring: false; ms: 200 }
                                    Anim { target: col; property: "rise"; from: 12; to: 0; spring: false; ms: 300 }
                                }
                                Connections {
                                    target: win
                                    function onPageChanged() { flick.contentY = 0; pageIn.restart(); }
                                    // the results come in (and go) like a page
                                    function onSearchingChanged() { pageIn.restart(); }
                                }

                                Loader {
                                    id: preview
                                    visible: !win.searching && !!win.cur.preview
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: Math.max(130, Math.min(236, win.height * 0.31))
                                    source: win.cur.preview ? Qt.resolvedUrl("preview/" + win.cur.preview + ".qml") : ""
                                }
                                Binding { target: preview.item; property: "page"; value: win.cur.label; when: preview.item !== null && !!win.cur.preview }

                                Loader {
                                    active: win.searching
                                    visible: active
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: item ? item.implicitHeight : 0
                                    opacity: col.seen
                                    transform: Translate { y: Math.round(col.rise) }
                                    sourceComponent: SearchResults { settings: win }
                                }

                                ColumnLayout {
                                    visible: !win.searching
                                    Layout.fillWidth: true
                                    spacing: 14
                                    opacity: col.seen
                                    transform: Translate { y: Math.round(col.rise) }
                                    // each part is only in the layout when the page has it: an empty Loader kept the previous
                                    // page's height, which pushed the Hyprland option pages (General, Input, Other…) far down
                                    OwnPage { on: !!win.cur.comp && !win.cur.last }
                                    Loader {
                                        id: pageLoader
                                        visible: !!win.cur.url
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
                                        visible: !!win.cur.url && pageLoader.status === Loader.Error
                                        text: "This page isn't available yet."
                                        color: Theme.subtext
                                    }
                                    OwnPage { on: !!win.cur.comp && !!win.cur.last }
                                    // the raw Hyprland option lists: on pages made only of them, and under the other pages
                                    // with Advanced on
                                    HyprOptionsPage {
                                        visible: !!win.cur.groups && (win.advanced || (!win.cur.comp && !win.cur.url))
                                        Layout.fillWidth: true
                                        groupIds: visible ? win.cur.groups : []
                                    }
                                }
                            }
                        }
                        SaveBar { id: saveBar; Layout.fillWidth: true }
                    }
                }
            }
        }
        SDialog {
            id: ask
            z: 101   // above a page's own dialog
            title: "Save your changes?"
            cancelText: "Keep editing"
            otherText: "Discard"
            Txt { text: saveBar.text; color: Theme.subtext }
            onAccepted: { Draft.save(); win.leave(); }
            onOther: win.leave()
        }
    }
}
