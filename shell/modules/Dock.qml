pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import qs
import qs.components
import qs.services
import "dock"

// Bottom dock. Modes: always (reserves space) or autohide (slides up when the cursor
// touches the bottom edge, or when the workspace is empty). What is in it: services/DockApps.qml.
PanelWindow {
    id: win
    required property ShellScreen modelData
    screen: modelData

    readonly property bool autohide: Config.s.dockMode === "autohide"
    readonly property HyprlandMonitor monitor: Hyprland.monitors.values.find(m => m.name === screen?.name) ?? null
    readonly property bool wsEmpty: monitor?.activeWorkspace?.toplevels.values.length === 0 && !Clients.specialOn(monitor.name)
    property bool hovered: false
    // a real full-screen window on this screen hides the dock (it slides down) until full screen ends
    readonly property bool fsOn: Clients.fullscreenOn(monitor?.activeWorkspace?.id)
    readonly property bool fsHide: Config.s.hideOnFullscreen && fsOn
    readonly property bool show: !closing && !fsHide && count > 0 && (!autohide || hovered || menu.visible || wsEmpty)

    // auto-hide only: 0 hidden → 1 shown (slides / sinks). Turning the dock on/off uses the pop below, and leaves
    // this as it is: a hidden dock must not come up just to go away.
    property bool up: false
    onShowChanged: if (!closing) up = show
    Component.onCompleted: up = show
    property real t: up ? 1 : 0
    Behavior on t { Anim {} }

    // ── the row of icons ──
    readonly property int count: DockApps.keys.length
    // each icon's share of the dock; smaller when there are more than fit on the screen
    readonly property int slot: Math.min(54, Math.floor((screen.width - 60) / Math.max(1, count)))
    readonly property int pad: 9
    readonly property real normalWidth: count * slot + 2 * pad
    // The icons are placed by this, which grows and shrinks together with the dock: so they glide with it.
    property real rowWidth: normalWidth
    Behavior on rowWidth { Anim {} }

    // turning the dock on/off, like the top bar: a circle appears in the middle and opens out to both
    // sides; turning off closes into a circle that shrinks away (the window is destroyed afterwards)
    readonly property bool closing: Config.s.dockMode === "off"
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
    exclusiveZone: Config.s.dockMode === "always" && count > 0 ? (Config.s.barMode === "notch" ? 62 : 64 + Config.s.gap) : 0
    exclusionMode: Config.s.dockMode === "always" ? ExclusionMode.Normal : ExclusionMode.Ignore
    WlrLayershell.namespace: "island-dock"
    // Over a full-screen window too, if that isn't set to hide it. Not only while there is one: a window that is
    // hidden behind it can't change its layer any more (see Island.qml).
    WlrLayershell.layer: Config.s.hideOnFullscreen ? WlrLayer.Top : WlrLayer.Overlay

    // shown: the dock takes clicks; hidden: a 3 px strip at the bottom edge wakes it up
    readonly property Item area: closing || fsHide || count === 0 ? null : show ? dock : edge
    mask: Region {
        item: win.area
        topLeftRadius: win.show ? dock.topLeftRadius : 0
        topRightRadius: win.show ? dock.topRightRadius : 0
        bottomLeftRadius: win.show ? dock.bottomLeftRadius : 0
        bottomRightRadius: win.show ? dock.bottomRightRadius : 0
        Region { item: win.area === dock ? foot : null }
    }
    // Below the dock: its ears, and with auto-hide also the gap down to the screen edge, where the pointer still is
    // after it has woken the dock up.
    Item {
        id: foot
        readonly property real ears: 14 * win.fuse
        readonly property real from: dock.y + dock.height - ears
        x: dock.x - ears
        width: dock.width + 2 * ears
        y: from
        height: win.autohide || ears > 0 ? Math.max(0, win.height - from) : 0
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

    // for the click catcher of the island's panels: what it has to leave free
    function onScreen(i: Item): rect {
        return i ? Qt.rect((screen.width - width) / 2 + i.x, screen.height - height + i.y, i.width, i.height) : Qt.rect(0, 0, 0, 0);
    }
    readonly property rect screenRect: onScreen(area)
    onScreenRectChanged: Panels.setRect("dock", screen.name, screenRect)
    Component.onDestruction: Panels.setRect("dock", screen.name, Qt.rect(0, 0, 0, 0))

    // 0 = floating dock, 1 = notch attached to the bottom edge (follows the top bar's Notch mode)
    // n runs LINEARLY in time; each phase below gets its own easing (easing n itself would make the slide
    // finish in the first ~25% of the time and the fuse crawl through the remaining ~75%)
    // `notch` is where it is going. It changes only when n has arrived: the way there and the way back have different
    // curves, and changing in the middle would make the dock jump.
    property bool notch: Config.s.barMode === "notch"     // (its first value; from then on turn() sets it)
    function turn(): void {
        if (!morph.running)
            notch = Config.s.barMode === "notch";
    }
    Connections {
        target: Config.s
        function onBarModeChanged() { win.turn(); }
    }
    property real n: notch ? 1 : 0
    Behavior on n { NumberAnimation { id: morph; duration: Config.animations ? Config.s.animSpeed * 2.4 : 0; onRunningChanged: win.turn() } }
    EasingCurve { id: phaseEase; curve.bezierCurve: [0.2, 0, 0, 1, 1, 1] }
    // same two phases as the island: slide to the edge, then fuse (corners square off, ears grow);
    // they overlap between 0.45 and 0.6 so the hand-off reads as one motion
    readonly property real move: phaseEase.valueAt(Math.min(1, n / 0.6))
    // corners: arriving = grow from the moment the bar touches the edge, during the bounce;
    // leaving = shrink back first, before the bar glides away
    readonly property real fuse: notch
        ? phaseEase.valueAt(Math.max(0, Math.min(1, (n - 0.21) / 0.5)))
        : phaseEase.valueAt(Math.max(0, Math.min(1, (n - 0.7) / 0.3)))
    // distance from the screen edge during the island <-> notch switch (px, away from the edge).
    // Arriving ("docking"): a soft spring (damping 0.4) that starts gently, glides in, presses ~25% of the
    // gap past the edge and eases back over ~1/3 s; velocity never jumps. The corners grow during the bounce.
    // Leaving: corners shrink back first, then it glides away from the edge.
    function dockSpring(u: real): real {
        const z = 0.4, w = 9.5, wd = w * Math.sqrt(1 - z * z);
        const p = x => 1 - Math.exp(-z * w * x) * (Math.cos(wd * x) + (z * w / wd) * Math.sin(wd * x));
        return p(u) + (1 - p(1)) * u;   // remove the tiny leftover so it ends exactly at the edge
    }
    readonly property real edgeOffset: {
        const t = n, g = Config.s.gap;
        if (notch)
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
        // a notch dock hides by sinking into the edge (height → 0), a floating one by sliding down past it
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
        visible: height > 0.5 && win.count > 0
        // no clip on the dock itself (it makes its edge jump while moving); the icons are clipped below

        Item {
            anchors.fill: parent
            clip: true
            // icons fade in as the dock opens to the sides (and out early when it closes)
            opacity: Math.max(0, Math.min(1, (dock.width - 0.55 * win.rowWidth) / (0.35 * win.rowWidth)))
            // (the list itself never moves: that would cut the fading of its icons short)
            Item {
                id: row
                x: (dock.width - win.rowWidth) / 2 + win.pad
                ListView {
                    id: icons
                    width: win.width      // (wider than needed: an icon that fades away is dropped once it is outside)
                    height: win.fullH
                    orientation: ListView.Horizontal
                    interactive: false
                    // the keys only: an app that changes keeps its icon, and only one that comes or goes is made or removed
                    model: ScriptModel { values: DockApps.keys }
                    delegate: DockIcon { dock: win }
                    add: Transition { Anim { properties: "opacity,scale"; from: 0; to: 1; spring: false } }
                    remove: Transition { Anim { properties: "opacity,scale"; to: 0; spring: false; ms: Config.s.animSpeed / 2 } }
                    move: Transition { Anim { property: "x"; spring: false; ms: 220 } }
                    displaced: Transition {
                        Anim { property: "x"; spring: false; ms: 220 }
                        // (an icon caught halfway through coming in must still arrive)
                        Anim { properties: "opacity,scale"; to: 1; spring: false }
                    }
                }
            }
        }
        // (only looks at the press: the icon under the pointer still gets it)
        Item {
            anchors.fill: parent
            PointHandler { onActiveChanged: if (active) Panels.clicked() }
        }
    }

    // ── the name of the app under the pointer ──
    readonly property Item pointed: icons.contentItem.children.find(i => i.hovered === true && !i.dragging) ?? null
    property string name
    property real nameX
    onPointedChanged: {
        if (pointed) {
            name = Qt.binding(() => pointed?.app.name ?? name);
            nameX = Qt.binding(() => pointed ? dock.x + row.x + pointed.x + slot / 2 : nameX);
        }
    }
    Rectangle {
        id: label
        readonly property bool on: win.pointed !== null && win.show && !menu.visible && win.name !== ""
        opacity: on ? 1 : 0
        visible: opacity > 0
        Behavior on opacity { Anim { spring: false; ms: 160 } }
        x: Math.max(4, Math.min(parent.width - width - 4, win.nameX - width / 2))
        y: dock.y - height - (on ? 6 : 2)
        Behavior on x { enabled: label.visible; Anim { spring: false; ms: 160 } }
        Behavior on y { Anim { spring: false; ms: 160 } }
        width: Math.min(260, nameTxt.implicitWidth + 22)
        height: 26
        radius: 13
        color: Theme.surface
        border.width: 1
        border.color: Theme.outline
        Txt { id: nameTxt; textFormat: Text.PlainText; anchors.centerIn: parent; width: parent.width - 20; horizontalAlignment: Text.AlignHCenter; text: win.name; font.pixelSize: 12 }
    }

    function openMenu(icon: Item): void {
        menu.show(icon.app, dock.x + row.x + icon.x + slot / 2, dock.y);
    }
    function closeMenu(): void {
        menu.visible = false;
    }
    // both take the keyboard away from the menu
    readonly property HyprlandWorkspace workspace: monitor?.activeWorkspace ?? null
    onWorkspaceChanged: closeMenu()
    Connections {
        target: Panels
        function onOpenChanged(): void { win.closeMenu(); }
    }
    DockMenu {
        id: menu
        anchor.window: win
    }
    // the keyboard is with the dock or with its menu while the menu is open
    Item {
        focus: true
        Keys.onEscapePressed: win.closeMenu()
    }
}
