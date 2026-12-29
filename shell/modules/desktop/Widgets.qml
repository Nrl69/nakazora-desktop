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
PanelWindow {
    id: win
    anchors { top: true; right: true }
    margins { top: Config.s.barHeight + 2 * Config.s.gap; right: 18 }
    exclusionMode: ExclusionMode.Ignore
    // Bottom like the wallpaper: above it, below every window (Background gets no clicks in Hyprland)
    WlrLayershell.layer: WlrLayer.Bottom
    WlrLayershell.namespace: "island-widgets"
    // a click into a text field gives the keyboard to the widgets; clicking a window takes it back
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand
    color: "transparent"

    readonly property int cardH: 470
    readonly property int editH: 580     // calendar while a reminder is being added
    // what the screen has room for; the to-do list gives way when it is too low
    readonly property real roomH: win.screen.height - margins.top - Config.s.gap
    readonly property int gapW: 12
    readonly property int leftW: 290     // weather
    readonly property int rightW: 360    // to-do and calendar share this column
    readonly property bool calendarOn: Config.s.widgetCalendar
    readonly property bool todoOn: Config.s.widgetTodo
    readonly property bool weatherOn: Config.s.widgetWeather
    readonly property bool rightOn: calendarOn || todoOn
    readonly property real rightX: weatherOn ? leftW + gapW : 0
    // only as large as the cards that are on
    implicitWidth: rightOn ? rightX + rightW : leftW
    implicitHeight: Math.min(roomH, calendarOn ? editH + (todoOn ? gapW + cardH : 0) : cardH)

    // only the cards take clicks; the gaps and the space under them stay the desktop's
    mask: Region {
        item: win.weatherOn ? weather : null
        radius: Config.s.rounding
        Region { item: win.calendarOn ? calendar : null; radius: Config.s.rounding }
        Region { item: win.todoOn ? todo : null; radius: Config.s.rounding }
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

    Card {
        id: calendar
        visible: win.calendarOn
        x: win.rightX
        width: win.rightW
        height: cal.item?.editing ? win.editH : win.cardH
        Behavior on height { Anim {} }
        Loader { id: cal; anchors.fill: parent; active: win.calendarOn; focus: true; sourceComponent: CalendarCard {} }
    }
    // follows the calendar down while it grows for a reminder
    Card {
        id: todo
        visible: win.todoOn
        x: win.rightX
        y: win.calendarOn ? calendar.height + win.gapW : 0
        width: win.rightW
        height: Math.max(0, Math.min(win.cardH, win.roomH - y))
        Loader { anchors.fill: parent; active: win.todoOn; sourceComponent: TodoCard {} }
    }
    Card {
        id: weather
        visible: win.weatherOn
        width: win.leftW
        height: win.cardH
        Loader { anchors.fill: parent; active: win.weatherOn; sourceComponent: WeatherCard {} }
    }

    component Card: Rectangle {
        radius: Config.s.rounding
        color: Qt.alpha(Theme.light ? "#ffffff" : "#000000", 0.42)
        border.width: 1
        border.color: Qt.alpha(Theme.light ? "#000000" : "#ffffff", 0.08)
        clip: true
    }
}
