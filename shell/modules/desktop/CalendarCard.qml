pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import qs
import qs.components
import qs.services

// Month calendar. Click a day: how far it is from today.
// Double-click: add a reminder.
// Click the month's name: the twelve months of the year; click the year: the years around it (pick one to
// zoom back in). The arrows, the wheel and ←/→ step by what is shown: a month, a year, ten years.
Item {
    id: root
    focus: true
    Keys.onEscapePressed: editing ? (editing = false) : zoom === "years" ? (zoom = "months") : zoom === "months" ? (zoom = "days") : leave()
    Keys.onLeftPressed: if (!editing) shift(-1)
    Keys.onRightPressed: if (!editing) shift(1)

    // for Widgets.qml: a click on the calendar gives it the keyboard, one beside it takes it back
    property bool keys: false
    readonly property Item writing: keys ? root : null
    function takeKeys(): void {
        keys = true;
        if (!editing)
            forceActiveFocus();
    }
    function leave(): void {
        keys = false;
        timeIn.input.focus = false;
        textIn.input.focus = false;
    }

    // The widget stays open for days: a new day moves the calendar on if it was still showing the old one.
    // (It looks every half minute, because a timer stands still while the computer sleeps.)
    property date today: new Date()
    Timer {
        running: true
        repeat: true
        interval: 30 * 1000
        onTriggered: {
            const was = root.today, now = new Date();
            if (root.sameDay(was, now))
                return;
            root.today = now;
            if (root.editing || !root.sameDay(root.selected, was))
                return;
            if (root.zoom === "days" && root.year === was.getFullYear() && root.month === was.getMonth())
                root.goToday();
            else
                root.selected = now;
        }
    }
    property int year: new Date().getFullYear()
    property int month: new Date().getMonth()
    property date selected: new Date()
    property bool editing: false
    onEditingChanged: {
        if (!editing) {
            editId = 0;
            if (keys)
                forceActiveFocus();
        } else
            zoom = "days";   // a reminder is for a day: back to the month
    }
    // editing an existing reminder (its id), or 0 for a new one; the weekdays it repeats on (0 = Sunday,
    // [] = once); and, in 12-hour mode (Settings → Desktop → Clock), whether a bare time like "7:30" is pm
    property real editId: 0
    property var repeatDays: []
    property bool pm: new Date().getHours() >= 12
    // what the time field turns into (it also reads time zones: "23 -5 utc", "11pm EST", ISO…)
    readonly property var parsed: editing ? Reminders.parseTime(timeIn.text, selected, pm) : null
    function startNew(): void {
        timeIn.text = "";
        textIn.text = "";
        repeatDays = [];
        pm = new Date().getHours() >= 12;
        editId = 0;
        editing = true;
    }
    function startEdit(r: var): void {
        const t = Reminders.dueOf(r);
        timeIn.text = !r.time ? "" : Config.s.use24h ? Qt.formatTime(t, "HH:mm") : (t.getHours() % 12 || 12) + Qt.formatTime(t, ":mm");
        pm = t.getHours() >= 12;
        textIn.text = r.text;
        repeatDays = Reminders.daysOf(r);
        editId = r.id;
        editing = true;
    }
    // a filled-in editor asked for over IPC (Reminders.editRequest)
    function takeRequest(): void {
        const q = Reminders.editRequest;
        if (!q)
            return;
        Reminders.editRequest = null;
        keys = true;
        startNew();
        timeIn.text = q.time ?? "";
        textIn.text = q.text ?? "";
        repeatDays = q.days ?? [];
    }
    Component.onCompleted: takeRequest()
    Connections {
        target: Reminders
        function onEditRequestChanged() { root.takeRequest(); }
    }
    function toggleDay(d: int): void {
        repeatDays = repeatDays.includes(d) ? repeatDays.filter(x => x !== d) : [...repeatDays, d];
    }
    function repeatText(ds: var): string {
        return ds.length === 0 ? "Once" : Reminders.describe({ repeat: ds.length === 7 ? "daily" : "days", days: ds, date: "2000-01-02", time: "" });
    }
    // how many days a converted time moves the reminder (e.g. 11pm EST Sunday = 7am Monday here: 1)
    readonly property int dayShift: parsed && parsed.ok && !parsed.empty && !parsed.fromIso ? daysFrom(parsed.date) - daysFrom(selected) : 0
    readonly property var shiftedDays: dayShift && repeatDays.length > 0 && repeatDays.length < 7 ? repeatDays.map(x => ((x + dayShift) % 7 + 7) % 7) : repeatDays
    // save: the time is read (and converted to local time when it has a time zone, which can move it to
    // another day; the repeat days move with it)
    function saveReminder(): void {
        const p = parsed;
        if (!p || !p.ok || !textIn.text.trim())
            return;
        let day = selected, time = "", ds = shiftedDays.slice();
        if (!p.empty) {
            time = Qt.formatTime(p.date, "HH:mm");
            day = new Date(p.date.getFullYear(), p.date.getMonth(), p.date.getDate());
        }
        // one that repeats keeps the day it started on, whichever of its days it was opened from
        const old = Reminders.list.find(r => r.id === editId);
        if (old && Reminders.repeats(old) && ds.length && !p.fromIso)
            Reminders.update(editId, Reminders.addDays(Reminders.dueOf(old), p.empty ? 0 : dayShift), time, textIn.text, ds);
        else {
            if (editId)
                Reminders.update(editId, day, time, textIn.text, ds);
            else
                Reminders.add(day, time, textIn.text, ds);
            selected = day;
            year = day.getFullYear();
            month = day.getMonth();
        }
        timeIn.text = "";
        textIn.text = "";
        repeatDays = [];
        editing = false;
    }

    // turning a page: what is shown next comes in from the side it was on
    property real turn: 0
    Anim { id: turning; target: root; property: "turn"; to: 0; spring: false }
    function shift(d: int): void {
        turning.from = d > 0 ? 1 : -1;
        turning.restart();
        if (zoom === "months") {
            year += d;
            return;
        }
        if (zoom === "years") {
            year += 10 * d;
            return;
        }
        const m = new Date(year, month + d, 1);
        year = m.getFullYear();
        month = m.getMonth();
    }
    // what the grid shows: "days" (a month), "months" (a year), "years" (ten of them, with one on each side)
    property string zoom: "days"
    readonly property int decade: Math.floor(year / 10) * 10
    // 0 days · 1 months · 2 years, animated: the views scale and fade into each other by it
    property real level: zoom === "days" ? 0 : zoom === "months" ? 1 : 2
    Behavior on level { Anim { spring: false } }
    // no clicks for a double-click's time after a zoom: the second click of a double-click on a month went
    // on to the day under it in the new view (and a double-click there opens a new reminder)
    onZoomChanged: zoomSettle.restart()
    Timer { id: zoomSettle; interval: Qt.styleHints.mouseDoubleClickInterval }
    function goToday(): void {
        year = today.getFullYear();
        month = today.getMonth();
        selected = today;
        zoom = "days";
    }
    function sameDay(a: date, b: date): bool {
        return a.toDateString() === b.toDateString();
    }
    // whole days between today and d (negative = past)
    function daysFrom(d: date): int {
        const a = Date.UTC(today.getFullYear(), today.getMonth(), today.getDate());
        const b = Date.UTC(d.getFullYear(), d.getMonth(), d.getDate());
        return Math.round((b - a) / 86400000);
    }
    function distanceText(d: date): string {
        const n = daysFrom(d);
        if (n === 0) return "Today";
        if (n === 1) return "Tomorrow";
        if (n === -1) return "Yesterday";
        const abs = Math.abs(n);
        let s = abs + " days";
        if (abs >= 14) {
            const w = Math.floor(abs / 7), r = abs % 7;
            s += " (" + w + " week" + (w > 1 ? "s" : "") + (r ? " " + r + " day" + (r > 1 ? "s" : "") : "") + ")";
        }
        return n > 0 ? "In " + s : s + " ago";
    }
    // grid of 42 days starting on the chosen first day of the week (Settings → Desktop → Clock)
    readonly property var days: {
        const first = new Date(year, month, 1);
        const start = (first.getDay() - Clock.weekStart + 7) % 7;
        return Array.from({ length: 42 }, (_, i) => new Date(year, month, 1 - start + i));
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 16
        spacing: 8

        RowLayout {
            Layout.fillWidth: true
            IconButton { icon: "chevron_left"; size: 30; onClicked: root.shift(-1) }
            // "November 2026": the month zooms out to the months, the year to the years
            Item {
                Layout.fillWidth: true
                implicitHeight: crumbs.implicitHeight
                Row {
                    id: crumbs
                    anchors.centerIn: parent
                    spacing: 2
                    Crumb { visible: root.zoom === "days"; text: Qt.formatDate(new Date(root.year, root.month, 1), "MMMM"); onClicked: root.zoom = "months" }
                    Crumb { visible: root.zoom !== "years"; text: String(root.year); onClicked: root.zoom = "years" }
                    Crumb { visible: root.zoom === "years"; text: root.decade + " – " + (root.decade + 9); clickable: false }
                }
            }
            // back to today
            Rectangle {
                visible: root.zoom !== "days" || root.year !== root.today.getFullYear() || root.month !== root.today.getMonth() || !root.sameDay(root.selected, root.today)
                implicitWidth: todayTxt.implicitWidth + 16
                implicitHeight: 24
                radius: 12
                color: todayMa.containsMouse ? Theme.containerHigh : Theme.container
                Behavior on color { CAnim {} }
                Txt { id: todayTxt; anchors.centerIn: parent; text: "Today"; font.pixelSize: 11; font.weight: Font.DemiBold }
                MouseArea { id: todayMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.goToday() }
            }
            IconButton { icon: "chevron_right"; size: 30; onClicked: root.shift(1) }
        }

        // the days, the months and the years in one place; the one shown is at full size, the others are
        // scaled (smaller when zoomed out past them, bigger when not there yet) and faded out
        Item {
          Layout.fillWidth: true
          Layout.preferredHeight: 230
          Layout.maximumHeight: 230

        RowLayout {
          anchors.fill: parent
          spacing: 2
          readonly property real d: root.level
          opacity: Math.max(0, 1 - Math.abs(d))
          scale: 1 - 0.2 * d
          visible: opacity > 0.01
          enabled: root.zoom === "days" && !zoomSettle.running
          // ISO week numbers, one per row (optional)
          ColumnLayout {
            visible: Config.s.weekNumbers
            Layout.fillHeight: true
            Layout.preferredWidth: 22
            spacing: 2
            Txt { text: "wk"; font.pixelSize: 10; color: Theme.subtext; Layout.alignment: Qt.AlignHCenter }
            Repeater {
                model: 6
                Txt {
                    required property int index
                    Layout.fillHeight: true
                    Layout.alignment: Qt.AlignHCenter
                    text: Clock.weekNumber(root.days[index * 7 + 3])
                    font.pixelSize: 10
                    color: Qt.alpha(Theme.subtext, 0.7)
                }
            }
          }
          GridLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            columns: 7
            rowSpacing: 2
            columnSpacing: 2
            Repeater {
                model: Clock.weekStart === 0 ? ["S", "M", "T", "W", "T", "F", "S"] : ["M", "T", "W", "T", "F", "S", "S"]
                Txt {
                    required property string modelData
                    required property int index
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1   // same for every column, so all 7 get the same width (not sized by their letter)
                    horizontalAlignment: Text.AlignHCenter
                    text: modelData
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                    color: index === (Clock.weekStart === 0 ? 0 : 6) ? Theme.error : Theme.subtext
                }
            }
            Repeater {
                // a fixed 42 cells: they are reused when the month changes instead of all being destroyed and
                // rebuilt (a JS-array model recreates every delegate), and their colour Behaviors crossfade
                model: 42
                Rectangle {
                    id: cell
                    required property int index
                    readonly property date modelData: root.days[index]
                    readonly property bool isToday: root.sameDay(modelData, root.today)
                    readonly property bool isSel: root.sameDay(modelData, root.selected)
                    readonly property bool inMonth: modelData.getMonth() === root.month
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.fillHeight: true
                    radius: height / 2
                    color: isToday ? Theme.primary : (isSel ? Theme.containerHigh : (ma.containsMouse ? Theme.container : "transparent"))
                    border.width: isSel && !isToday ? 1 : 0
                    border.color: Theme.primary
                    Behavior on color { CAnim {} }
                    opacity: 1 - Math.abs(root.turn)
                    transform: Translate { x: root.turn * 20 }
                    Txt {
                        anchors.centerIn: parent
                        text: cell.modelData.getDate()
                        font.pixelSize: 12
                        font.weight: cell.isToday || cell.isSel ? Font.Bold : Font.Normal
                        color: cell.isToday ? Theme.primaryText : (cell.inMonth ? Theme.text : Qt.alpha(Theme.subtext, 0.5))
                    }
                    Rectangle {   // reminder dot
                        visible: Reminders.list.length > 0 && Reminders.has(cell.modelData)
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 3
                        width: 4; height: 4; radius: 2
                        color: cell.isToday ? Theme.primaryText : Theme.primary
                    }
                    MouseArea {
                        id: ma
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        // (a reminder that is being written moves to the day that is clicked)
                        onClicked: {
                            root.selected = cell.modelData;
                            if (!textIn.text.trim())
                                root.editing = false;
                        }
                        onDoubleClicked: if (!root.editing) root.startNew()
                    }
                }
            }
        }
        }

        // the twelve months of the year: pick one to see its days
        ZoomGrid {
            level: 1
            Repeater {
                model: 12
                ZoomCell {
                    required property int index
                    text: Qt.locale().standaloneMonthName(index, Locale.ShortFormat)
                    now: index === root.today.getMonth() && root.year === root.today.getFullYear()
                    shown: index === root.month
                    onPicked: { root.month = index; root.zoom = "days"; }
                }
            }
        }
        // ten years and one on each side (faint): pick one to see its months
        ZoomGrid {
            level: 2
            Repeater {
                model: 12
                ZoomCell {
                    required property int index
                    readonly property int yr: root.decade - 1 + index
                    text: String(yr)
                    now: yr === root.today.getFullYear()
                    shown: yr === root.year
                    faint: index === 0 || index === 11
                    onPicked: { root.year = yr; root.zoom = "months"; }
                }
            }
        }
        }

        // selected day: distance from today + its reminders
        Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 120
            radius: 16
            color: Theme.container
            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 10
                spacing: 6
                RowLayout {
                    Txt { text: Qt.formatDate(root.selected, "ddd d MMM"); font.weight: Font.DemiBold }
                    Txt { text: "· " + root.distanceText(root.selected); color: Theme.subtext; Layout.fillWidth: true }
                    IconButton { icon: "add_alert"; size: 26; iconSize: 15; visible: !root.editing; onClicked: root.startNew() }
                }

                // reminder editor (double-click a day or press the bell); it takes the place of the day's list
                ColumnLayout {
                    visible: root.editing
                    Layout.fillWidth: true
                    spacing: 6
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6
                        // a time, or one pasted from anywhere: "7:30", "7pm", "23 -5 utc", "11pm EST"...
                        Field {
                            id: timeIn
                            Layout.preferredWidth: 120
                            hint: Config.s.use24h ? "09:00 or 23 -5 utc" : "9:00 or 11pm EST"
                            maxLen: 40
                            onCancel: root.editing = false
                            onAccepted: root.saveReminder()
                        }
                        // 12-hour clock: am / pm for a bare time like "7:30"
                        Rectangle {
                            visible: !Config.s.use24h
                            Layout.preferredHeight: 30
                            Layout.preferredWidth: 76
                            radius: 10
                            color: Theme.containerHigh
                            Row {
                                anchors.centerIn: parent
                                spacing: 2
                                Repeater {
                                    model: ["am", "pm"]
                                    Rectangle {
                                        id: ap
                                        required property string modelData
                                        readonly property bool on: (modelData === "pm") === root.pm
                                        width: 35
                                        height: 26
                                        radius: 8
                                        color: on ? Theme.primary : "transparent"
                                        Behavior on color { CAnim {} }
                                        Txt {
                                            anchors.centerIn: parent
                                            text: Config.s.ampm === "upper" ? ap.modelData.toUpperCase() : ap.modelData
                                            font.pixelSize: 11
                                            font.weight: Font.DemiBold
                                            color: ap.on ? Theme.primaryText : Theme.subtext
                                        }
                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: root.pm = ap.modelData === "pm"
                                        }
                                    }
                                }
                            }
                        }
                        Item { Layout.fillWidth: true }
                        IconButton {
                            icon: "check"
                            size: 30
                            active: true
                            enabled: !!root.parsed && root.parsed.ok && textIn.text.trim() !== ""
                            opacity: enabled ? 1 : 0.4
                            onClicked: root.saveReminder()
                        }
                    }
                    // what the time turns into here (when it had a time zone or lands on another day),
                    // or why it can't be read
                    Txt {
                        readonly property var p: root.parsed
                        readonly property bool moved: !!p && p.ok && !p.empty && (p.converted || !root.sameDay(p.date, root.selected))
                        visible: !!p && (!p.ok || moved)
                        Layout.fillWidth: true
                        font.pixelSize: 11
                        wrapMode: Text.WordWrap
                        elide: Text.ElideNone
                        color: p && !p.ok ? Theme.error : Theme.primary
                        text: !p || p.empty ? "" : !p.ok ? p.error
                            : "→ " + Qt.formatDateTime(p.date, Clock.shortFormat) + " · " + Qt.formatDate(p.date, "ddd d MMM")
                              + " your time" + (p.zone ? " (from " + p.zone + ")" : "")
                              + (root.dayShift && root.repeatDays.length > 0 && root.repeatDays.length < 7 ? " · repeats " + root.repeatText(root.shiftedDays) : "")
                    }
                    Txt {
                        visible: !!root.parsed && root.parsed.ok && !!root.parsed.note
                        Layout.fillWidth: true
                        font.pixelSize: 10
                        wrapMode: Text.WordWrap
                        elide: Text.ElideNone
                        color: Theme.subtext
                        text: root.parsed?.note ?? ""
                    }
                    Field {
                        id: textIn
                        Layout.fillWidth: true
                        hint: "Reminder…"
                        onAccepted: root.saveReminder()
                        onCancel: root.editing = false
                    }
                    // repeat: pick the weekdays (none = once, all = every day)
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6
                        Icon { text: "repeat"; size: 14; color: root.repeatDays.length ? Theme.primary : Theme.subtext }
                        Txt { text: root.repeatText(root.repeatDays); font.pixelSize: 11; color: root.repeatDays.length ? Theme.text : Theme.subtext; Layout.fillWidth: true }
                        Txt {
                            text: root.repeatDays.length === 7 ? "Clear" : "Every day"
                            font.pixelSize: 11
                            color: Theme.primary
                            MouseArea {
                                anchors.fill: parent
                                anchors.margins: -4
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.repeatDays = root.repeatDays.length === 7 ? [] : [0, 1, 2, 3, 4, 5, 6]
                            }
                        }
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 4
                        Repeater {
                            model: Clock.weekStart === 0 ? [0, 1, 2, 3, 4, 5, 6] : [1, 2, 3, 4, 5, 6, 0]
                            Rectangle {
                                id: dc
                                required property int modelData
                                readonly property bool on: root.repeatDays.includes(modelData)
                                Layout.fillWidth: true
                                Layout.preferredWidth: 1
                                Layout.preferredHeight: 26
                                radius: 13
                                color: on ? Theme.primary : (dma.containsMouse ? Theme.containerHigh : Qt.alpha(Theme.containerHigh, 0.6))
                                Behavior on color { CAnim {} }
                                Txt {
                                    anchors.centerIn: parent
                                    text: ["Su", "Mo", "Tu", "We", "Th", "Fr", "Sa"][dc.modelData]
                                    font.pixelSize: 11
                                    font.weight: dc.on ? Font.Bold : Font.Normal
                                    color: dc.on ? Theme.primaryText : Theme.text
                                }
                                MouseArea {
                                    id: dma
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.toggleDay(dc.modelData)
                                }
                            }
                        }
                    }
                }
                Item { visible: root.editing; Layout.fillHeight: true }   // spare room goes under the editor
                onVisibleChanged: if (visible && root.editing) textIn.input.forceActiveFocus()
                Connections {
                    target: root
                    function onEditingChanged() { if (root.editing) textIn.input.forceActiveFocus(); }
                }

                ListView {
                    visible: !root.editing
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true
                    spacing: 4
                    model: Reminders.forDay(root.selected)
                    delegate: RowLayout {
                        id: rem
                        required property var modelData
                        width: ListView.view.width
                        Icon { text: Reminders.repeats(rem.modelData) ? "repeat" : "notifications"; size: 14; color: Theme.primary; fill: 1 }
                        Txt { text: Reminders.timeText(rem.modelData); color: Theme.subtext; font.pixelSize: 12; font.features: { "tnum": 1 } }
                        // click the text to edit it
                        Txt {
                            textFormat: Text.PlainText
                            text: rem.modelData.text + (Reminders.repeats(rem.modelData) ? "  ·  " + Reminders.describe(rem.modelData) : "")
                            Layout.fillWidth: true
                            font.pixelSize: 12
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.startEdit(rem.modelData) }
                        }
                        Icon {
                            text: "edit"; size: 14; color: Theme.subtext
                            MouseArea { anchors.fill: parent; anchors.margins: -5; cursorShape: Qt.PointingHandCursor; onClicked: root.startEdit(rem.modelData) }
                        }
                        Icon {
                            text: "close"; size: 14; color: Theme.subtext
                            MouseArea { anchors.fill: parent; anchors.margins: -5; cursorShape: Qt.PointingHandCursor; onClicked: Reminders.remove(rem.modelData) }
                        }
                    }
                }
            }
        }
    }

    WheelHandler {
        // touchpads and hi-res wheels send many small deltas: one month per 120 units (one notch);
        // y = 0 (horizontal) adds nothing, and a direction change starts a fresh count
        property real acc: 0
        onWheel: e => {
            const dy = e.angleDelta.y;
            if (dy === 0)
                return;
            if (acc * dy < 0)
                acc = 0;
            acc += dy;
            if (Math.abs(acc) < 120)
                return;
            root.shift(acc > 0 ? -1 : 1);
            acc = 0;
        }
    }

    // one part of the title: highlights under the pointer, a click zooms out
    component Crumb: Rectangle {
        id: cr
        opacity: 1 - Math.abs(root.turn)
        property alias text: crTxt.text
        property bool clickable: true
        signal clicked()
        implicitWidth: crTxt.implicitWidth + 12
        implicitHeight: crTxt.implicitHeight + 6
        radius: 8
        color: cr.clickable && crMa.containsMouse ? Theme.containerHigh : "transparent"
        Behavior on color { CAnim {} }
        Txt { id: crTxt; anchors.centerIn: parent; font.pixelSize: 15; font.weight: Font.DemiBold }
        MouseArea {
            id: crMa
            anchors.fill: parent
            enabled: cr.clickable
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: cr.clicked()
        }
    }
    // the months or the years: 3 × 4, scaled and faded by how far the calendar is from its level
    component ZoomGrid: GridLayout {
        id: zg
        property int level
        anchors.fill: parent
        columns: 3
        rowSpacing: 6
        columnSpacing: 6
        readonly property real d: root.level - level
        opacity: Math.max(0, 1 - Math.abs(d))
        scale: 1 - 0.2 * d
        visible: opacity > 0.01
        enabled: (root.zoom === "months" ? 1 : root.zoom === "years" ? 2 : 0) === level && !zoomSettle.running
    }
    component ZoomCell: Rectangle {
        id: zc
        opacity: 1 - Math.abs(root.turn)
        transform: Translate { x: root.turn * 20 }
        property alias text: zcTxt.text
        property bool now: false     // this month / this year: filled like today
        property bool shown: false   // the one the calendar is on: outlined
        property bool faint: false
        signal picked()
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.preferredWidth: 1
        Layout.preferredHeight: 1
        radius: height / 2
        color: now ? Theme.primary : (shown ? Theme.containerHigh : (zcMa.containsMouse ? Theme.container : "transparent"))
        border.width: shown && !now ? 1 : 0
        border.color: Theme.primary
        Behavior on color { CAnim {} }
        Txt {
            id: zcTxt
            anchors.centerIn: parent
            font.pixelSize: 13
            font.weight: zc.now || zc.shown ? Font.Bold : Font.Medium
            color: zc.now ? Theme.primaryText : (zc.faint ? Qt.alpha(Theme.subtext, 0.5) : Theme.text)
        }
        MouseArea {
            id: zcMa
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: zc.picked()
        }
    }

    component Field: Rectangle {
        id: f
        property alias text: ti.text
        property alias input: ti
        property string hint
        property int maxLen: 200
        signal accepted()
        signal cancel()
        implicitHeight: 30
        radius: 10
        color: Theme.containerHigh
        TextInput {
            SoftType {}
            id: ti
            anchors.fill: parent
            anchors.leftMargin: 8; anchors.rightMargin: 8
            verticalAlignment: TextInput.AlignVCenter
            color: Theme.text
            font.family: Config.s.font
            font.pixelSize: 12
            maximumLength: f.maxLen
            activeFocusOnTab: true
            clip: true
            Keys.onReturnPressed: f.accepted()
            Keys.onEnterPressed: f.accepted()
            Keys.onEscapePressed: f.cancel()
            Txt { text: f.hint; color: Theme.subtext; visible: !ti.text; font.pixelSize: 12; anchors.verticalCenter: parent.verticalCenter }
        }
    }
}
