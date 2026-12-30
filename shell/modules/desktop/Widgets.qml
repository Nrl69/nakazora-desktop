pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import qs
import qs.components
import qs.services

// Desktop widgets, top right of the bar's screen, under every window: the calendar at the top right, the
// to-do list under it, the weather beside the calendar. shell.qml unloads it while a game is open.
// The cards glide in one after the other, and out when they are switched off in Settings.
PanelWindow {
    id: win
    anchors { top: true; right: true }
    margins { top: Config.s.barHeight + 2 * Config.s.gap; right: 18 }
    exclusionMode: ExclusionMode.Ignore
    // Bottom like the wallpaper: above it, below every window (Background gets no clicks in Hyprland)
    WlrLayershell.layer: WlrLayer.Bottom
    WlrLayershell.namespace: "island-widgets"
    WlrLayershell.keyboardFocus: !holding ? WlrKeyboardFocus.None : had ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.Exclusive
    color: "transparent"

    readonly property int cardH: 470
    readonly property int editH: 580     // calendar while a reminder is being added
    // what the screen has room for; the to-do list gives way when it is too low, and to a dock that reaches under it
    readonly property rect dock: Panels.rects["dock:" + screen.name] ?? Qt.rect(0, 0, 0, 0)
    readonly property bool dockBelow: Config.s.dockMode === "always" && dock.height > 0 && dock.x + dock.width > screen.width - margins.right - rightW
    readonly property real roomH: win.screen.height - margins.top - Config.s.gap - (dockBelow ? Config.s.gap + dock.height : 0)
    readonly property int gapW: 12
    readonly property int leftW: 290     // weather
    readonly property int rightW: 360    // to-do and calendar share this column
    readonly property bool leftOn: weather.visible
    readonly property bool rightOn: calendar.visible || todo.visible
    // only as large as the cards that are there
    implicitWidth: Math.max(1, (leftOn ? leftW : 0) + (leftOn && rightOn ? gapW : 0) + (rightOn ? rightW : 0))
    implicitHeight: Math.min(roomH, calendar.visible ? editH + (todo.visible ? gapW + cardH : 0) : cardH)

    // only the cards take clicks; the gaps and the space under them stay the desktop's
    mask: Region {
        item: weather.visible ? weather : null
        radius: Config.s.rounding
        Region { item: calendar.visible ? calendar : null; radius: Config.s.rounding }
        Region { item: todo.visible ? todo : null; radius: Config.s.rounding }
    }

    // ── the keyboard ──
    // The widgets take it when a text field (or the calendar, for its arrow keys) is clicked, not when the pointer just
    // passes over them, and give it back to the window that had it with the next click anywhere else.
    // Exclusive gets it at once; after that OnDemand, because with Exclusive Hyprland ignores clicks everywhere else.
    readonly property var inside: [todoCard.item, cal.item]
    readonly property bool wanted: inside.some(c => c?.writing)
    property bool holding: false
    property bool had: false
    onWantedChanged: if (wanted) holding = true
    // not before the click that ends the writing is over: Hyprland would take the pointer away in the middle of it
    Timer {
        running: win.holding && !win.wanted && !press.active
        interval: 100
        onTriggered: {
            win.holding = false;
            win.had = false;
        }
    }
    readonly property bool waiting: holding || todoCard.item?.menuOpen === true
    function leave(): void {
        for (const c of inside)
            c?.leave();
    }
    Connections {
        target: Panels
        function onOpenChanged() { win.leave(); }
        function onClicked() { win.leave(); }
    }
    // The desktop itself takes no keyboard, so a click there changes nothing for Hyprland. While something is written,
    // or a menu is open, a see-through window over the desktop of every screen looks out for that click.
    Variants {
        model: win.waiting ? Quickshell.screens : []
        PanelWindow {
            id: away
            required property ShellScreen modelData
            screen: modelData
            anchors { top: true; bottom: true; left: true; right: true }
            exclusionMode: ExclusionMode.Ignore
            color: "transparent"
            WlrLayershell.layer: WlrLayer.Bottom
            WlrLayershell.namespace: "island-widgets-away"
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
            // the cards stay free
            readonly property bool here: modelData === win.screen
            readonly property real cardsX: width - win.margins.right - win.width
            mask: Region {
                item: awayArea
                CardHole { left: away.cardsX; card: away.here ? weather : null }
                CardHole { left: away.cardsX; card: away.here ? calendar : null }
                CardHole { left: away.cardsX; card: away.here ? todo : null }
            }
            MouseArea { id: awayArea; anchors.fill: parent; acceptedButtons: Qt.AllButtons; onPressed: win.leave() }
        }
    }

    // Hyprland blurs what is behind the cards (the gaps are see-through, so they stay sharp)
    function pushBlur(): void {
        blurProc.command = ["hyprctl", "eval", 'hl.layer_rule({ name = "island-widgets-blur", match = { namespace = "^island-widgets$" }, blur = true, ignore_alpha = 0.2 })'];
        blurProc.running = true;
    }
    Process { id: blurProc }
    Component.onCompleted: pushBlur()
    Connections {
        target: Hyprland
        // a config reload drops rules added at runtime
        function onRawEvent(e) {
            if (e.name === "configreloaded")
                win.pushBlur();
        }
    }

    Item {
        id: cards
        anchors.fill: parent
        property bool ready: false
        Component.onCompleted: Qt.callLater(() => ready = true)
        Window.onActiveChanged: {
            if (Window.active)
                win.had = true;
            else if (win.had)
                win.leave();        // it went to a window
        }

        Card {
            id: weather
            on: Config.s.widgetWeather
            width: win.leftW
            height: win.cardH
            Loader { anchors.fill: parent; active: weather.visible; sourceComponent: WeatherCard {} }
        }
        Card {
            id: calendar
            on: Config.s.widgetCalendar
            place: 1
            x: win.width - width
            width: win.rightW
            height: cal.item?.editing ? win.editH : win.cardH
            Behavior on height { Anim { spring: false } }
            Loader { id: cal; anchors.fill: parent; active: calendar.visible; focus: true; sourceComponent: CalendarCard {} }
        }
        // under the calendar: follows it down while it grows for a reminder, and up when it is switched off
        Card {
            id: todo
            // (not squeezed into a strip: on a low screen it makes way for the calendar's reminder editor)
            on: Config.s.widgetTodo && win.roomH - y >= 170
            place: 2
            x: win.width - width
            y: calendar.visible ? Math.max(0, calendar.shown) * (calendar.height + win.gapW) : 0
            width: win.rightW
            height: Math.max(0, Math.min(win.cardH, win.roomH - y))
            Loader { id: todoCard; anchors.fill: parent; active: todo.visible; sourceComponent: TodoCard {} }
        }

        // a click on a card, beside the field that is written in. (On top of the cards, it only looks at the press:
        // whatever is under the pointer still gets it.)
        Item {
            id: over
            anchors.fill: parent
            z: 1
            PointHandler {
                id: press
                acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                onActiveChanged: {
                    if (!active)
                        return;
                    const p = point.pressPosition;
                    for (const c of win.inside) {
                        const field = c?.writing;
                        if (field && !field.contains(over.mapToItem(field, p)))
                            c.leave();
                    }
                    if (cal.item && cal.contains(over.mapToItem(cal, p)))
                        cal.item.takeKeys();
                }
            }
        }
    }

    component CardHole: Region {
        property real left
        property Item card
        intersection: Intersection.Subtract
        x: left + (card?.x ?? 0)
        y: win.margins.top + (card?.y ?? 0)
        width: card?.visible ? card.width : 0
        height: card?.height ?? 0
    }

    component Card: Rectangle {
        id: card
        property bool on
        property int place: 0        // its turn when they come in
        property real shown: on && cards.ready ? 1 : 0
        Behavior on shown {
            SequentialAnimation {
                PauseAnimation { duration: Config.animations && arrival.running ? card.place * 80 : 0 }
                Anim {}
            }
        }
        Timer { id: arrival; running: true; interval: 200 }
        visible: on || shown > 0
        opacity: Math.min(1, shown)
        scale: 0.94 + 0.06 * shown
        transform: Translate { y: (1 - card.shown) * 28 }
        radius: Config.s.rounding
        color: Qt.alpha(Theme.light ? "#ffffff" : "#000000", 0.42)
        border.width: 1
        border.color: Qt.alpha(Theme.light ? "#000000" : "#ffffff", 0.08)
        clip: true
    }
}
