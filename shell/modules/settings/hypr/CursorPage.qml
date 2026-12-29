pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import qs
import qs.components
import qs.components.settings
import qs.services
import qs.modules.settings

// Settings > Cursor.
// Adapted from HyprMod (GPL-3.0).
// Theme and size are environment variables kept in HyprConf.d.env; this page owns the four names
// XCURSOR_THEME, XCURSOR_SIZE, HYPRCURSOR_THEME and HYPRCURSOR_SIZE.
// Picking a theme or size also previews it live: `hyprctl setcursor` + gsettings.
// Below that: Hyprland's cursor:* options from the schema.
ColumnLayout {
    id: page
    spacing: 12

    readonly property var managedNames: ["XCURSOR_THEME", "XCURSOR_SIZE", "HYPRCURSOR_THEME", "HYPRCURSOR_SIZE"]
    readonly property int defaultSize: 24

    // saved state, read from the env list: the last non-empty theme var and the last all-digit size var win.
    // theme "" = System default (no override).
    readonly property var cfg: {
        let theme = "", size = page.defaultSize;
        for (const e of HyprConf.d.env) {
            const v = String(e.value ?? "");
            if ((e.name === "XCURSOR_THEME" || e.name === "HYPRCURSOR_THEME") && v)
                theme = v;
            else if ((e.name === "XCURSOR_SIZE" || e.name === "HYPRCURSOR_SIZE") && /^\d+$/.test(v))
                size = parseInt(v);
        }
        return { theme: theme, size: size };
    }
    readonly property bool overridden: HyprConf.d.env.some(e => page.managedNames.includes(e.name))

    // installed themes from scripts/cursor-preview.py: [{name, display, path, xcursor, hyprcursor, preview, sizes}]
    property var themes: []
    property bool scanned: false
    readonly property var curTheme: themes.find(t => t.name === cfg.theme) ?? null
    // the saved theme when it is not installed (kept as a card so it can still be seen and kept)
    readonly property string missing: scanned && cfg.theme !== "" && !curTheme ? cfg.theme : ""
    // display names used by more than one theme: those cards also show the folder name
    readonly property var dupes: {
        const seen = {}, d = [];
        for (const t of themes) {
            if (seen[t.display]) d.push(t.display);
            seen[t.display] = true;
        }
        return d;
    }
    readonly property var cards: {
        const list = [{ name: "", display: "System default", kind: "default", preview: "", hint: "", tag: "Not set" }];
        for (const t of themes)
            list.push({
                name: t.name, display: t.display, kind: "theme", preview: t.preview ?? "",
                hint: page.dupes.includes(t.display) && t.name !== t.display ? t.name : "",
                tag: t.xcursor && t.hyprcursor ? "XCursor + Hyprcursor" : (t.hyprcursor ? "Hyprcursor" : "XCursor")
            });
        if (missing)
            list.push({ name: missing, display: missing, kind: "missing", preview: "", hint: "", tag: "Not installed" });
        return list;
    }

    property int dragSize: -1          // slider value while dragging; -1 = use the saved size
    readonly property int effectiveSize: dragSize >= 0 ? dragSize : cfg.size

    // ── writing ─────────────────
    // XCursor vars only when the theme has an XCursor part (or is unknown); Hyprcursor vars only when it has
    // a Hyprcursor part. A set theme always carries its size; a size alone (no theme) is XCURSOR_SIZE only.
    // Cursor lines go first, every other env line is kept as it is.
    function writeEnv(theme: string, size: int): void {
        // before the scan has finished it is unknown which vars a theme needs: ignore theme writes until then
        if (!HyprConf.loaded || (theme !== "" && !page.scanned))
            return;
        const t = page.themes.find(x => x.name === theme);
        const themeSet = theme !== "", sizeSet = size !== page.defaultSize;
        const wantX = !t || t.xcursor, wantH = !!t && t.hyprcursor;
        const out = [];
        if (themeSet && wantX) out.push({ name: "XCURSOR_THEME", value: theme });
        if ((themeSet || sizeSet) && wantX) out.push({ name: "XCURSOR_SIZE", value: String(size) });
        if (themeSet && wantH) out.push({ name: "HYPRCURSOR_THEME", value: theme });
        if ((themeSet || sizeSet) && wantH) out.push({ name: "HYPRCURSOR_SIZE", value: String(size) });
        const keep = e => !page.managedNames.includes(e.name);
        if (JSON.stringify(out.concat(HyprConf.d.env.filter(keep))) === JSON.stringify(HyprConf.d.env))
            return;   // nothing changes: no save, no reload
        HyprConf.update(n => { n.env = out.concat(n.env.filter(keep)); });
        page.pendingTheme = theme;
        page.pendingSize = size;
        page.reapply = themeSet;
        liveTimer.restart();
    }
    function pick(name: string): void {
        if (name === page.cfg.theme)
            return;
        sizeTimer.stop();
        const size = name !== "" ? page.effectiveSize : page.defaultSize;
        page.dragSize = -1;
        page.writeEnv(name, size);
    }
    function removeOverride(): void {
        sizeTimer.stop();
        page.dragSize = -1;
        page.writeEnv("", page.defaultSize);
    }

    // size slider: write 150 ms after the last move (one save + reload per drag)
    Timer {
        id: sizeTimer
        interval: 150
        onTriggered: {
            if (page.dragSize >= 0)
                page.writeEnv(page.cfg.theme, page.dragSize);
            page.dragSize = -1;
        }
    }

    // ── live preview ───────────────
    // Nothing to do for System default: going back to it takes effect at the next login.
    property string pendingTheme: ""
    property int pendingSize: 24
    property bool reapply: false
    Timer {
        id: liveTimer
        interval: 150
        onTriggered: {
            const t = page.pendingTheme, s = String(page.pendingSize);
            if (t === "")
                return;
            Quickshell.execDetached(["hyprctl", "setcursor", t, s]);
            Quickshell.execDetached(["gsettings", "set", "org.gnome.desktop.interface", "cursor-theme", t]);
            Quickshell.execDetached(["gsettings", "set", "org.gnome.desktop.interface", "cursor-size", s]);
        }
    }
    // the save above ends in `hyprctl reload`; apply the preview once more after it so a reload
    // can never put the old cursor back
    Connections {
        target: Hyprland
        enabled: page.reapply
        function onRawEvent(e) {
            if (e.name === "configreloaded") {
                page.reapply = false;
                liveTimer.restart();
            }
        }
    }

    // ── theme scan (+ previews, cached) ─────────────────
    Process {
        id: scan
        command: ["python3", "-I", Quickshell.shellPath("scripts/cursor-preview.py"), String(Quickshell.cachePath("cursors")), "48"]
        stdout: StdioCollector {
            id: scanOut
            onStreamFinished: {
                try {
                    const r = JSON.parse(scanOut.text);
                    page.themes = Array.isArray(r) ? r : [];
                } catch (e) {
                    if (!page.scanned)
                        page.themes = [];
                }
                page.scanned = true;
            }
        }
    }
    Component.onCompleted: scan.running = true

    // ── UI ──────────────────────────────────────────────
    SGroup {
        title: "Theme"

        SRow {
            label: "Cursor theme"
            sub: page.cfg.theme !== "" ? "Applies instantly to Hyprland and GTK apps. Other apps pick it up when relaunched."
                                       : "No override: the system default is used. Going back to it takes effect the next time you log in."
            changed: page.overridden
            onResetRequested: page.removeOverride()
            IconButton {
                icon: "refresh"
                size: 30
                iconSize: 18
                onClicked: scan.running = true
            }
        }

        Item {
            Layout.fillWidth: true
            Layout.leftMargin: 10
            Layout.rightMargin: 10
            Layout.bottomMargin: 6
            implicitHeight: grid.implicitHeight

            Grid {
                id: grid
                width: parent.width
                spacing: 8
                columns: Math.max(2, Math.floor((width + spacing) / 150))
                readonly property real cellW: Math.max(0, Math.floor((width - (columns - 1) * spacing) / columns))

                Repeater {
                    model: page.cards

                    Rectangle {
                        id: card
                        required property var modelData
                        readonly property bool on: modelData.name === page.cfg.theme
                        readonly property bool isMissing: modelData.kind === "missing"
                        width: grid.cellW
                        height: 120
                        radius: 18
                        color: on ? Theme.primaryContainer : (cardArea.containsMouse ? Theme.containerHigh : Qt.alpha(Theme.containerHigh, 0.5))
                        border.width: on ? 2 : 0
                        border.color: Theme.primary
                        Behavior on color { CAnim {} }

                        Column {
                            anchors.centerIn: parent
                            spacing: 4

                            Item {
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: 48
                                height: 48
                                Image {
                                    id: shot
                                    anchors.fill: parent
                                    sourceSize: Qt.size(48, 48)
                                    fillMode: Image.PreserveAspectFit
                                    smooth: false
                                    source: card.modelData.preview ? "file://" + card.modelData.preview : ""
                                    visible: status === Image.Ready
                                }
                                Icon {
                                    anchors.centerIn: parent
                                    visible: !shot.visible
                                    size: 32
                                    text: card.modelData.kind === "default" ? "mouse" : (card.isMissing ? "warning" : "arrow_selector_tool")
                                    color: card.isMissing ? Theme.error : (card.on ? Theme.primaryContainerText : Theme.subtext)
                                }
                            }
                            Txt {
                                width: card.width - 16
                                horizontalAlignment: Text.AlignHCenter
                                text: card.modelData.display
                                font.pixelSize: 12
                                font.weight: card.on ? Font.DemiBold : Font.Normal
                                color: card.on ? Theme.primaryContainerText : Theme.text
                            }
                            Txt {
                                visible: card.modelData.hint !== ""
                                width: card.width - 16
                                horizontalAlignment: Text.AlignHCenter
                                text: card.modelData.hint
                                font.family: Config.s.monoFont
                                font.pixelSize: 10
                                color: card.on ? Theme.primaryContainerText : Theme.subtext
                            }
                            Txt {
                                width: card.width - 16
                                horizontalAlignment: Text.AlignHCenter
                                text: card.modelData.tag
                                font.pixelSize: 10
                                color: card.isMissing ? Theme.error : (card.on ? Theme.primaryContainerText : Theme.subtext)
                            }
                        }

                        MouseArea {
                            id: cardArea
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: page.pick(card.modelData.name)
                        }
                    }
                }
            }
        }

        Txt {
            visible: page.scanned && page.themes.length === 0
            Layout.fillWidth: true
            Layout.leftMargin: 14
            Layout.rightMargin: 14
            Layout.bottomMargin: 6
            text: "No cursor themes found. Put one in ~/.local/share/icons: an XCursor theme has a cursors folder, a hyprcursor theme has manifest.hl or manifest.toml."
            font.pixelSize: 11
            color: Theme.subtext
            wrapMode: Text.WordWrap
            elide: Text.ElideNone
        }

        SRow {
            label: "Size"
            sub: page.cfg.theme === "" ? "Pick a theme to set its size."
                 : (page.curTheme?.sizes?.length ? "Sizes in this theme: " + page.curTheme.sizes.join(" · ") + " px" : "Cursor size in pixels.")
            changed: page.cfg.size !== page.defaultSize
            enabled: page.cfg.theme !== ""
            onResetRequested: {
                sizeTimer.stop();
                page.dragSize = -1;
                page.writeEnv(page.cfg.theme, page.defaultSize);
            }
            SSlider {
                from: 8
                to: 128
                step: 1
                unit: "px"
                value: page.effectiveSize
                onMoved: v => {
                    page.dragSize = Math.round(v);
                    sizeTimer.restart();
                }
            }
        }
    }

    // Hyprland's cursor:* options (General, Visibility)
    HyprOptionsPage {
        Layout.fillWidth: true
        groupIds: ["cursor"]
    }
}
