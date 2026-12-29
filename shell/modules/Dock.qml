pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Widgets
import qs
import qs.components
import qs.services

// Bottom dock. Modes: always (reserves space) or autohide (slides up when the cursor
// touches the bottom edge, or when the workspace is empty).
PanelWindow {
    id: win
    required property ShellScreen modelData
    screen: modelData

    readonly property bool autohide: Config.s.dockMode === "autohide"
    readonly property HyprlandMonitor monitor: Hyprland.monitorFor(screen)
    readonly property bool wsEmpty: (monitor?.activeWorkspace?.toplevels.values.length ?? 0) === 0
    property bool hovered: false
    // a real full-screen window on this screen hides the dock (it slides down) until full screen ends
    readonly property bool fsHide: Config.s.hideOnFullscreen && Clients.fullscreenOn(monitor?.activeWorkspace?.id)
    readonly property bool show: Config.s.dockMode !== "off" && !fsHide && (!autohide || hovered || wsEmpty)

    // auto-hide only: 0 hidden → 1 shown (slides / sinks). Turning the dock on/off uses the pop below.
    // (stays 1 while turning off, so the off animation is only the pop, not an auto-hide slide down)
    property real t: show || closing ? 1 : 0
    Behavior on t { Anim {} }

    // turning the dock on/off, like the top bar: a circle appears in the middle and opens out to both
    // sides; turning off closes into a circle that shrinks away (the window is destroyed afterwards)
    readonly property bool closing: Config.s.dockMode === "off"
    readonly property real normalWidth: row.implicitWidth + 24
    // The window is created when the dock is turned on (pops in from a circle) and removed after the
    // close animation when it is turned off (shell.qml keeps it alive long enough).
    property bool popping: false
    Timer {
        id: popTimer
        interval: Config.animations ? Math.round(Config.s.animSpeed * 0.45) : 0
        onTriggered: win.popping = false
    }
    onClosingChanged: { popping = true; popTimer.restart(); }
    // animated size of the pop; starts at 0 and gets its binding a moment after creation so the first
    // appearance animates too
    property real popW: 0
    property real popH: 0
    Timer {
        running: true
        interval: 1
        onTriggered: {
            win.popping = !win.closing;
            popTimer.restart();
            win.popW = Qt.binding(() => win.closing && !win.popping ? 0 : (win.popping ? win.fullH : win.normalWidth));
            win.popH = Qt.binding(() => win.closing && !win.popping ? 0 : win.fullH);
        }
    }
    Behavior on popW { Anim {} }
    Behavior on popH { Anim {} }

    anchors.bottom: true
    // fixed width, like the island's window: tying it to the animated dock width resized the layer
    // surface (and its swapchain) on every frame of the width animation
    implicitWidth: screen.width
    implicitHeight: 96 + Config.s.gap
    color: "transparent"
    exclusiveZone: Config.s.dockMode === "always" ? (Config.s.barMode === "notch" ? 62 : 64 + Config.s.gap) : 0
    exclusionMode: Config.s.dockMode === "always" ? ExclusionMode.Normal : ExclusionMode.Ignore
    WlrLayershell.namespace: "island-dock"

    // shown: the dock itself takes clicks; hidden: a 3 px strip at the bottom edge wakes it up
    mask: Region {
        item: win.closing || win.fsHide ? null : (win.show ? dock : edge)
    }
    Item {
        id: edge
        anchors.bottom: parent.bottom
        anchors.horizontalCenter: parent.horizontalCenter
        width: dock.width
        height: 3
    }

    HoverHandler {
        onHoveredChanged: {
            if (hovered) {
                hideTimer.stop();
                win.hovered = true;
            } else {
                hideTimer.restart();
            }
        }
    }
    Timer {
        id: hideTimer
        interval: 450
        onTriggered: win.hovered = false
    }

    readonly property rect screenRect: Qt.rect((screen.width - width) / 2 + dock.x, screen.height - height + dock.y, dock.width, dock.height)
    onScreenRectChanged: Panels.setRect("dock", screen.name, screenRect)
    Component.onDestruction: Panels.setRect("dock", screen.name, Qt.rect(0, 0, 0, 0))

    readonly property var toplevels: ToplevelManager.toplevels.values
    function idOf(t: var): string {
        return (t?.appId ?? "").toLowerCase();
    }
    function entryFor(id: string): var {
        return DesktopEntries.byId(id) ?? DesktopEntries.heuristicLookup(id);
    }
    // pinned entries first, then any running app that isn't pinned
    readonly property var apps: {
        const out = [];
        const seen = new Set();
        for (const id of Config.s.pinned) {
            const e = entryFor(id);
            const key = (e?.startupClass || e?.id || id).toLowerCase();
            out.push({ key, alt: id.toLowerCase(), entry: e });
            seen.add(key); seen.add(id.toLowerCase());
        }
        for (const t of toplevels) {
            const k = idOf(t);
            if (!k || k === "org.quickshell" || seen.has(k)) continue;
            seen.add(k);
            out.push({ key: k, alt: k, entry: entryFor(k) });
        }
        return out;
    }

    // 0 = floating dock, 1 = notch attached to the bottom edge (follows the top bar's Notch mode)
    // n runs LINEARLY in time; each phase below gets its own easing (easing n itself would make the slide
    // finish in the first ~25% of the time and the fuse crawl through the remaining ~75%)
    property real n: Config.s.barMode === "notch" ? 1 : 0
    Behavior on n { NumberAnimation { duration: Config.animations ? Config.s.animSpeed * 2.4 : 0 } }
    EasingCurve { id: phaseEase; curve.bezierCurve: [0.2, 0, 0, 1, 1, 1] }
    // same two phases as the island: slide to the edge, then fuse (corners square off, ears grow);
    // they overlap between 0.45 and 0.6 so the hand-off reads as one motion
    readonly property real move: phaseEase.valueAt(Math.min(1, n / 0.6))
    // corners: arriving = grow from the moment the bar touches the edge, during the bounce;
    // leaving = shrink back first, before the bar glides away
    readonly property real fuse: Config.s.barMode === "notch"
        ? phaseEase.valueAt(Math.max(0, Math.min(1, (n - 0.21) / 0.5)))
        : phaseEase.valueAt(Math.max(0, Math.min(1, (n - 0.7) / 0.3)))
    // distance from the screen edge during the island <-> notch switch (px, away from the edge).
    // Arriving ("docking"): a soft spring (damping 0.4) — starts gently, glides in, presses ~25% of the
    // gap past the edge and eases back over ~1/3 s; velocity never jumps. The corners grow during the bounce.
    // Leaving: corners shrink back first, then it glides away from the edge.
    function dockSpring(u: real): real {
        const z = 0.4, w = 9.5, wd = w * Math.sqrt(1 - z * z);
        const p = x => 1 - Math.exp(-z * w * x) * (Math.cos(wd * x) + (z * w / wd) * Math.sin(wd * x));
        return p(u) + (1 - p(1)) * u;   // remove the tiny leftover so it ends exactly at the edge
    }
    readonly property real edgeOffset: {
        const t = n, g = Config.s.gap;
        if (Config.s.barMode === "notch")
            return g * (1 - dockSpring(t));
        return t >= 0.7 ? 0 : g * (1 - Math.pow(t / 0.7, 3));
    }
    // the flared sides follow the bar's bounce exactly: they squash when it presses into the edge
    // and stretch as it eases back, staying attached the whole time
    readonly property real dragged: edgeOffset
    readonly property real fullH: 62

    // notch ears at the bottom corners; they shrink with the dock when it sinks away
    Ear {
        r: 14 * win.fuse * Math.min(1, dock.height / win.fullH)
        color: dock.color
        atRight: false
        atTop: false
        x: dock.x + dock.bottomLeftRadius - r
        ry: r + win.dragged         // pinned to the screen edge, stretches to reach the dock
        y: win.height - height
    }
    Ear {
        r: 14 * win.fuse * Math.min(1, dock.height / win.fullH)
        color: dock.color
        atRight: true
        atTop: false
        x: dock.x + dock.width - dock.bottomRightRadius
        ry: r + win.dragged         // pinned to the screen edge, stretches to reach the dock
        y: win.height - height
    }
    // once docked, fill the hairline between the dock and the screen edge while it settles a hair above
    Rectangle {
        readonly property real bottomEdge: dock.y + dock.height
        visible: win.fuse > 0 && dock.visible && bottomEdge < win.height
        x: dock.x
        width: dock.width
        y: bottomEdge - 1
        height: win.height - bottomEdge + 1
        color: dock.color
    }

    Rectangle {
        id: dock
        anchors.horizontalCenter: parent.horizontalCenter
        // floating: slides down and fades; notch: sinks into the bottom edge (height shrinks to 0)
        // notch dock hides by sinking (height → 0); floating dock hides by sliding down
        height: Math.min(win.popH, win.n > 0.5 ? win.fullH * win.t : win.fullH)
        // floating dock: grows around its own centre (the circle); notch dock: rises from the bottom edge
        y: win.height - height - win.edgeOffset + (win.n > 0.5 ? 0 : (1 - win.t) * (win.fullH + Config.s.gap + 12) - (win.fullH - height) / 2)
        width: win.popW
        // round like a circle while it is small, the normal 22 px corners once it has opened
        radius: Math.min(height / 2, width / 2, Math.max(22, (win.fullH * 2 - width) / 2))
        bottomLeftRadius: 22 * (1 - win.fuse)
        bottomRightRadius: 22 * (1 - win.fuse)
        color: Theme.island
        Behavior on color { CAnim {} }   // the island animates its colour; without this the dock (and its ears) snap
        opacity: win.n > 0.5 ? 1 : Math.min(1, win.t * 1.4)
        visible: height > 0.5
        // no clip on the dock itself (it makes its edge jump while moving); the icons are clipped below

        Item {
            anchors.fill: parent
            clip: true
            // icons fade in as the dock opens to the sides (and out early when it closes)
            opacity: Math.max(0, Math.min(1, (dock.width - 0.55 * win.normalWidth) / (0.35 * win.normalWidth)))
            Row {
                id: row
                // centred while the dock opens/closes or grows for a new app (icons glide, nothing jumps);
                // at full width this is the normal 12 px left padding
                x: (dock.width - win.normalWidth) / 2 + 12
                y: (win.fullH - height) / 2
                spacing: 6
                move: Transition { Anim { properties: "x" } }
                Repeater {
                    // diffed model: when the set of apps changes (an unpinned app opens or closes) only that icon
                    // is created/destroyed; a plain JS array would rebuild every icon and reset their hover/lift
                    model: ScriptModel {
                        values: win.apps
                        objectProp: "key"
                    }
                    Item {
                        id: app
                        required property var modelData
                        readonly property var windows: win.toplevels.filter(t => {
                            const k = win.idOf(t);
                            return k === modelData.key || k === modelData.alt;
                        })
                        readonly property bool running: windows.length > 0
                        readonly property bool focused: windows.some(t => t.activated)
                        width: 48
                        height: 62

                        IconImage {
                            id: icon
                            anchors.horizontalCenter: parent.horizontalCenter
                            // centred; hover lifts it, an open app stays lifted a little
                            y: (parent.height - height) / 2 - (area.containsMouse ? 7 : (app.running ? 3 : 0))
                            implicitSize: 40
                            scale: area.containsMouse ? 1.08 : 1
                            source: Theme.icon(app.modelData.entry?.icon ?? app.modelData.key, "application-x-executable")
                            Behavior on y { Anim { ms: 220 } }
                            Behavior on scale { Anim { ms: 220 } }
                        }
                        Rectangle {
                            anchors.horizontalCenter: parent.horizontalCenter
                            anchors.bottom: parent.bottom
                            anchors.bottomMargin: 4
                            width: app.focused ? 14 : 5
                            height: 4
                            radius: 2
                            opacity: app.running ? 1 : 0
                            visible: opacity > 0
                            color: app.focused ? Theme.primary : Theme.subtext
                            Behavior on width { Anim { ms: 220 } }
                            Behavior on opacity { Anim { spring: false; ms: 220 } }
                            Behavior on color { CAnim { duration: Config.animations ? 220 : 0 } }
                        }
                        MouseArea {
                            id: area
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                Panels.close();
                                if (app.running) {
                                    const active = app.windows.findIndex(t => t.activated);
                                    app.windows[(active + 1) % app.windows.length].activate();
                                } else if (app.modelData.entry) {
                                    if (Config.testMode)
                                        app.modelData.entry.execute();
                                    else
                                        Quickshell.execDetached(["uwsm", "app", "--", app.modelData.entry.id + ".desktop"]);
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
