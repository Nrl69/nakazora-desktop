pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs
import qs.components
import qs.services

// Weather now, the next hours and the next days. New numbers run through the card from top to bottom.
// Location: your rough position from your IP (ipinfo.io, looked up again once a day); forecast: Open-Meteo (free, no
// key). Both are cached in weather.json in the state dir, so the card shows the last forecast at once after a restart
// or after a game (when the widgets are unloaded) and only asks the network again when it is older than 30 minutes.
Item {
    id: root

    readonly property int refreshMs: 30 * 60 * 1000
    readonly property int locationMs: 24 * 60 * 60 * 1000
    property var loc: null       // { lat, lon, city, at }
    property var wx: null        // Open-Meteo's answer (not "data": that is every Item's list of children)
    property real fetchedAt: 0
    property string error: ""
    property bool busy: false

    // ── the change to new numbers ──
    // `wave` runs from 0 to 1 once. Each part of the card has a place in it (0 = top, 1 = bottom): there the old
    // number leaves upwards and the new one comes up from below.
    property var before: null    // the forecast shown until the wave has passed
    property real wave: 1
    NumberAnimation on wave {
        id: waveRun
        running: false
        from: 0
        to: 1
        duration: Config.animations ? Config.s.animSpeed * 3.2 : 0
    }
    function show(data: var): void {
        before = wx;
        wx = data;
        if (before)
            waveRun.restart();
    }
    function turned(place: real): real {
        return Math.max(0, Math.min(1, (wave - place * 0.7) / 0.3));
    }
    function at(place: real): var {
        return turned(place) < 0.5 ? before : wx;
    }

    // WMO weather code -> [label, icon by day, by night]
    function describe(code: int): var {
        const both = (label, icon) => [label, icon, icon];
        const sky = (label, icon, rest) => [label, icon + "-day" + (rest ?? ""), icon + "-night" + (rest ?? "")];
        if (code === 0) return sky("Clear", "clear");
        if (code === 1) return sky("Mostly clear", "mostly-clear");
        if (code === 2) return sky("Partly cloudy", "partly-cloudy");
        if (code === 45 || code === 48) return both("Fog", "fog");
        if (code >= 51 && code <= 55) return both("Drizzle", "drizzle");
        if (code === 56 || code === 57 || code === 66 || code === 67) return both("Freezing rain", "sleet");
        if (code >= 61 && code <= 65) return both("Rain", "rain");
        if (code >= 71 && code <= 77) return both("Snow", "snow");
        if (code >= 80 && code <= 82) return sky("Showers", "partly-cloudy", "-rain");
        if (code === 85 || code === 86) return sky("Snow showers", "partly-cloudy", "-snow");
        if (code === 95) return both("Thunderstorm", "thunderstorms-rain");
        if (code > 95) return both("Thunder, hail", "thunderstorms-hail");
        return both(code === 3 ? "Overcast" : "—", "overcast");
    }
    function icon(code: int, isDay: bool): string {
        const d = describe(code);
        return isDay ? d[1] : d[2];
    }
    function deg(v: var): string {
        return v === undefined || v === null ? "–" : Math.round(v) + "°";
    }
    function percent(v: var): string {
        return v === undefined || v === null ? "–" : Math.round(v) + "%";
    }

    // a game unloads the widgets mid-request: the answer must not reach a card that is gone
    property bool alive: true
    property var pending: null
    Component.onDestruction: {
        alive = false;
        if (pending)
            pending.abort();
    }
    Timer { id: patience; interval: 20 * 1000; onTriggered: root.pending?.abort() }
    function get(url: string, done: var): void {
        const x = new XMLHttpRequest();
        pending = x;
        x.onreadystatechange = () => {
            if (x.readyState !== XMLHttpRequest.DONE || !root || !root.alive)
                return;
            root.pending = null;
            patience.stop();
            if (x.status !== 200) {
                done(null, x.status === 0 ? "No internet connection" : url.split("/")[2] + " answered with error " + x.status);
                return;
            }
            try {
                done(JSON.parse(x.responseText), "");
            } catch (e) {
                done(null, "bad answer from " + url.split("/")[2]);
            }
        };
        x.open("GET", url);
        x.send();
        patience.restart();
    }
    function fail(msg: string): void {
        console.warn("weather:", msg);
        error = msg;
        busy = false;
    }
    function refresh(): void {
        if (busy)
            return;
        busy = true;
        if (loc && Date.now() - loc.at < locationMs) {
            forecast();
            return;
        }
        // (the callbacks run later, outside this function's scope: everything in them goes through root)
        get("https://ipinfo.io/json", (j, err) => {
            if (!j || !j.loc) {
                if (root.loc)       // the last known place is better than no forecast
                    return root.forecast();
                return root.fail(err || "no location in the answer");
            }
            const p = String(j.loc).split(",");
            root.loc = { lat: Number(p[0]), lon: Number(p[1]), city: j.city || j.region || "", at: Date.now() };
            root.forecast();
        });
    }
    function forecast(): void {
        const u = "https://api.open-meteo.com/v1/forecast?latitude=" + loc.lat + "&longitude=" + loc.lon
            + "&current=temperature_2m,apparent_temperature,weather_code,is_day,wind_speed_10m,relative_humidity_2m,precipitation_probability"
            + "&hourly=temperature_2m,weather_code,is_day,precipitation_probability"
            + "&daily=weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max"
            + "&timezone=auto&forecast_days=7&forecast_hours=24";
        get(u, (j, err) => {
            if (!j || !j.current)
                return root.fail(err || "no forecast in the answer");
            root.show(j);
            root.fetchedAt = Date.now();
            root.error = "";
            root.busy = false;
            store.setText(JSON.stringify({ loc: root.loc, data: root.wx, at: root.fetchedAt }));
        });
    }

    FileView {
        id: store
        path: Quickshell.statePath("weather.json")
        atomicWrites: true
        onLoaded: {
            try {
                const d = JSON.parse(text());
                root.loc = d.loc ?? null;
                root.wx = d.data ?? null;
                root.fetchedAt = d.at ?? 0;
            } catch (e) {
                console.warn("weather: unreadable cache, fetching again", e);
            }
            // (a forecast kept by an older version has no chance of rain)
            if (Date.now() - root.fetchedAt > root.refreshMs || root.wx?.current?.precipitation_probability === undefined)
                root.refresh();
        }
        onLoadFailed: root.refresh()
    }
    // looks every minute, because a timer stands still while the computer sleeps; tries again soon after an error
    Timer {
        running: true
        repeat: true
        interval: 60 * 1000
        onTriggered: {
            root.clock = Date.now();
            if (root.error || root.clock - root.fetchedAt > root.refreshMs)
                root.refresh();
        }
    }

    // the hour `i` hours from now and the day `i` days from today, by the clock at the forecast's place
    property real clock: Date.now()
    function timeThere(data: var): string {
        return new Date(clock + (data.utc_offset_seconds ?? 0) * 1000).toISOString().slice(0, 16);
    }
    function hour(data: var, i: int): var {
        const h = data?.hourly;
        const k = h ? h.time.findIndex(t => t > timeThere(data)) + i - 1 : -1;
        return h?.time[k] && h.time[k] > timeThere(data) ? { t: h.time[k], temp: h.temperature_2m[k], code: h.weather_code[k], day: h.is_day[k] === 1 } : null;
    }
    function dayAt(data: var, i: int): var {
        const d = data?.daily;
        const k = d ? d.time.findIndex(t => t > timeThere(data).slice(0, 10)) + i - 1 : -1;
        return d?.time[k] && d.time[k] > timeThere(data).slice(0, 10) ? { t: d.time[k], code: d.weather_code[k], hi: d.temperature_2m_max[k], lo: d.temperature_2m_min[k], rain: d.precipitation_probability_max?.[k] } : null;
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 18
        spacing: 13

        RowLayout {
            Layout.fillWidth: true
            spacing: 6
            Icon { text: "location_on"; size: 15; color: Theme.subtext; material: true; renderType: Text.NativeRendering }
            Txt {
                Layout.fillWidth: true
                text: root.loc?.city || "Weather"
                font.pixelSize: 13
                font.weight: Font.DemiBold
                color: Theme.subtext
            }
            IconButton {
                id: again
                icon: "refresh"
                size: 26
                iconSize: 14
                onClicked: {
                    // a manual refresh also looks the location up again (you may have moved, or a VPN changed)
                    if (root.loc)
                        root.loc = Object.assign({}, root.loc, { at: 0 });
                    root.refresh();
                }
                // turns while it asks, and always finishes the turn it is in
                RotationAnimation on rotation {
                    running: root.busy && Config.animations
                    from: 0
                    to: 360
                    duration: 800
                    loops: Animation.Infinite
                    alwaysRunToEnd: true
                }
            }
        }

        Part {
            id: now
            place: 0
            Layout.fillWidth: true
            implicitHeight: 72
            readonly property var cur: root.at(place)?.current ?? null
            WeatherIcon {
                id: big
                anchors.verticalCenter: parent.verticalCenter
                size: 72
                name: now.cur ? root.icon(now.cur.weather_code, now.cur.is_day === 1) : "overcast"
                opacity: now.cur ? 1 : 0.4
                scale: 0.8 + 0.2 * now.shown
            }
            Column {
                anchors.left: big.right
                anchors.leftMargin: 14
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: -2
                Txt {
                    text: root.deg(now.cur?.temperature_2m)
                    font.pixelSize: 44
                    font.weight: Font.DemiBold
                    font.features: { "tnum": 1 }
                }
                Txt {
                    width: parent.width
                    text: now.cur ? root.describe(now.cur.weather_code)[0] : (root.error ? "Unavailable" : "Loading…")
                    font.pixelSize: 13
                    color: Theme.subtext
                }
            }
        }

        // four equal columns
        Row {
            id: stats
            Layout.fillWidth: true
            visible: root.wx !== null
            Stat { place: 0.2; icon: "thermometer"; label: "Feels like"; text: root.deg(cur?.apparent_temperature) }
            Stat { place: 0.25; icon: "umbrella"; label: "Rain"; text: root.percent(cur?.precipitation_probability) }
            Stat { place: 0.3; icon: "humidity"; label: "Humidity"; text: root.percent(cur?.relative_humidity_2m) }
            Stat { place: 0.35; icon: "wind"; label: "km/h"; text: cur ? Math.round(cur.wind_speed_10m) : "–" }
        }

        Txt {
            visible: root.error !== ""
            Layout.fillWidth: true
            text: root.error
            wrapMode: Text.Wrap
            font.pixelSize: 11
            color: Theme.error
        }

        Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Qt.alpha(Theme.text, 0.08) }

        // the next six hours
        Row {
            id: hours
            Layout.fillWidth: true
            Repeater {
                model: 6
                Part {
                    id: hr
                    required property int index
                    readonly property var hour: root.hour(root.at(place), index + 1)
                    place: 0.4 + index * 0.05
                    width: hours.width / 6
                    height: 62
                    visible: hour !== null
                    Txt {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: Qt.formatTime(new Date(hr.hour?.t ?? 0), Config.s.use24h ? "HH:mm" : Config.s.ampm === "hidden" ? "h" : Config.s.ampm === "lower" ? "hap" : "hAP")
                        font.pixelSize: 11
                        color: Theme.subtext
                    }
                    WeatherIcon { y: 16; anchors.horizontalCenter: parent.horizontalCenter; size: 28; name: hr.hour ? root.icon(hr.hour.code, hr.hour.day) : "" }
                    Txt {
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.bottom: parent.bottom
                        text: root.deg(hr.hour?.temp)
                        font.pixelSize: 12
                        font.features: { "tnum": 1 }
                    }
                }
            }
        }

        Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Qt.alpha(Theme.text, 0.08) }

        // the next four days
        Column {
            id: days
            Layout.fillWidth: true
            spacing: 4
            Repeater {
                model: 4
                Part {
                    id: dy
                    required property int index
                    readonly property var day: root.dayAt(root.at(place), index + 1)
                    place: 0.7 + index * 0.1
                    width: days.width
                    height: 28
                    visible: day !== null
                    Txt {
                        anchors.verticalCenter: parent.verticalCenter
                        text: dy.day ? Qt.formatDate(new Date(dy.day.t + "T12:00:00"), "ddd") : ""
                        font.pixelSize: 13
                    }
                    WeatherIcon { x: 34; anchors.verticalCenter: parent.verticalCenter; size: 28; name: dy.day ? root.icon(dy.day.code, true) : "" }
                    Txt {
                        x: 68
                        width: 86
                        anchors.verticalCenter: parent.verticalCenter
                        text: dy.day ? root.describe(dy.day.code)[0] : ""
                        font.pixelSize: 12
                        color: Theme.subtext
                    }
                    Txt {
                        anchors.right: high.left
                        anchors.verticalCenter: parent.verticalCenter
                        visible: (dy.day?.rain ?? 0) > 0
                        text: root.percent(dy.day?.rain)
                        font.pixelSize: 12
                        font.features: { "tnum": 1 }
                        color: root.rainColour
                    }
                    Txt {
                        id: high
                        anchors.right: low.left
                        width: 36
                        horizontalAlignment: Text.AlignRight
                        anchors.verticalCenter: parent.verticalCenter
                        text: root.deg(dy.day?.hi)
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                        font.features: { "tnum": 1 }
                    }
                    Txt {
                        id: low
                        anchors.right: parent.right
                        width: 34
                        horizontalAlignment: Text.AlignRight
                        anchors.verticalCenter: parent.verticalCenter
                        text: root.deg(dy.day?.lo)
                        font.pixelSize: 13
                        color: Theme.subtext
                        font.features: { "tnum": 1 }
                    }
                }
            }
        }

        Item { Layout.fillHeight: true }

        Txt {
            visible: root.fetchedAt > 0
            readonly property date at: new Date(root.fetchedAt)
            readonly property bool today: at.toDateString() === new Date(root.clock).toDateString()
            text: "Updated " + Qt.formatDateTime(at, (today ? "" : "d MMM ") + Clock.shortFormat) + " · Open-Meteo"
            font.pixelSize: 10
            color: Qt.alpha(Theme.subtext, 0.7)
        }
    }

    readonly property color rainColour: Theme.light ? "#1d63c4" : "#7db8ff"

    // a piece of the card that changes when the wave reaches its place
    component Part: Item {
        property real place: 0
        readonly property real turned: root.turned(place)
        readonly property real shown: Math.abs(2 * turned - 1)     // 1 at rest, 0 at the moment of the change
        opacity: shown
        transform: Translate { y: (1 - shown) * (turned < 0.5 ? -8 : 8) }
    }

    component Stat: Part {
        id: st
        property string icon
        property string label
        property string text
        readonly property var cur: root.at(place)?.current ?? null
        width: stats.width / 4
        height: 36
        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: 4
            WeatherIcon { anchors.verticalCenter: parent.verticalCenter; size: 17; name: st.icon }
            Txt {
                text: st.text
                font.pixelSize: 13
                font.weight: Font.DemiBold
                font.features: { "tnum": 1 }
            }
        }
        Txt {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            text: st.label
            font.pixelSize: 10
            color: Theme.subtext
        }
    }
}
