pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs
import qs.components

// Weather now, the next hours and the next days. Location: your rough position from your IP (ipinfo.io,
// looked up again once a day); forecast: Open-Meteo (free, no key). Both are cached in weather.json in the
// state dir, so the card shows the last forecast at once after a restart or after a game (when the
// widgets are unloaded) and only asks the network again when it is older than 30 minutes.
Item {
    id: root

    readonly property int refreshMs: 30 * 60 * 1000
    readonly property int locationMs: 24 * 60 * 60 * 1000
    property var loc: null       // { lat, lon, city, at }
    property var wx: null        // Open-Meteo's answer (not "data": that is every Item's list of children)
    property real fetchedAt: 0
    property string error: ""
    property bool busy: false

    readonly property var cur: wx?.current ?? null
    readonly property bool day: (cur?.is_day ?? 1) === 1

    // WMO weather code -> [label, Material Symbols icon by day, by night]
    function describe(code: int): var {
        if (code === 0) return ["Clear", "clear_day", "clear_night"];
        if (code === 1) return ["Mostly clear", "clear_day", "clear_night"];
        if (code === 2) return ["Partly cloudy", "partly_cloudy_day", "partly_cloudy_night"];
        if (code === 3) return ["Overcast", "cloud", "cloud"];
        if (code === 45 || code === 48) return ["Fog", "foggy", "foggy"];
        if (code >= 51 && code <= 57) return ["Drizzle", "rainy", "rainy"];
        if (code >= 61 && code <= 67) return ["Rain", "rainy", "rainy"];
        if (code >= 71 && code <= 77) return ["Snow", "weather_snowy", "weather_snowy"];
        if (code >= 80 && code <= 82) return ["Showers", "rainy", "rainy"];
        if (code === 85 || code === 86) return ["Snow showers", "weather_snowy", "weather_snowy"];
        if (code >= 95) return ["Thunderstorm", "thunderstorm", "thunderstorm"];
        return ["—", "cloud", "cloud"];
    }
    function icon(code: int, isDay: bool): string {
        const d = describe(code);
        return isDay ? d[1] : d[2];
    }
    function deg(v: var): string {
        return v === undefined || v === null ? "–" : Math.round(v) + "°";
    }

    // a game unloads the widgets mid-request: the answer must not reach a card that is gone
    property bool alive: true
    property var pending: null
    Component.onDestruction: {
        alive = false;
        if (pending)
            pending.abort();
    }
    function get(url: string, done: var): void {
        const x = new XMLHttpRequest();
        pending = x;
        x.onreadystatechange = () => {
            if (x.readyState !== XMLHttpRequest.DONE || !root || !root.alive)
                return;
            root.pending = null;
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
            if (!j || !j.loc)
                return root.fail(err || "no location in the answer");
            const p = String(j.loc).split(",");
            root.loc = { lat: Number(p[0]), lon: Number(p[1]), city: j.city || j.region || "", at: Date.now() };
            root.forecast();
        });
    }
    function forecast(): void {
        const u = "https://api.open-meteo.com/v1/forecast?latitude=" + loc.lat + "&longitude=" + loc.lon
            + "&current=temperature_2m,apparent_temperature,weather_code,is_day,wind_speed_10m,relative_humidity_2m"
            + "&hourly=temperature_2m,weather_code,is_day&daily=weather_code,temperature_2m_max,temperature_2m_min,sunrise,sunset"
            + "&timezone=auto&forecast_days=5&forecast_hours=7";
        get(u, (j, err) => {
            if (!j || !j.current)
                return root.fail(err || "no forecast in the answer");
            root.wx = j;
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
            if (Date.now() - root.fetchedAt > root.refreshMs)
                root.refresh();
        }
        onLoadFailed: root.refresh()
    }
    Timer {
        running: true
        repeat: true
        interval: root.error ? 60 * 1000 : root.refreshMs   // back soon after the connection returns
        onTriggered: root.refresh()
    }

    // the next hours (from now) and the next days (from tomorrow)
    readonly property var hours: {
        const h = wx?.hourly;
        if (!h)
            return [];
        return h.time.slice(1, 7).map((t, i) => ({ t: t, temp: h.temperature_2m[i + 1], code: h.weather_code[i + 1], day: h.is_day[i + 1] === 1 }));
    }
    readonly property var days: {
        const d = wx?.daily;
        if (!d)
            return [];
        return d.time.slice(1, 5).map((t, i) => ({ t: t, code: d.weather_code[i + 1], hi: d.temperature_2m_max[i + 1], lo: d.temperature_2m_min[i + 1] }));
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 18
        spacing: 10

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
                icon: "refresh"
                size: 26
                iconSize: 14
                opacity: root.busy ? 0.4 : 1
                onClicked: {
                    // a manual refresh also looks the location up again (you may have moved, or a VPN changed)
                    if (root.loc)
                        root.loc = Object.assign({}, root.loc, { at: 0 });
                    root.refresh();
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 12
            Icon {
                text: root.cur ? root.icon(root.cur.weather_code, root.day) : "cloud"
                size: 58
                material: true; renderType: Text.NativeRendering
                color: Theme.primary
            }
            ColumnLayout {
                spacing: 0
                Txt {
                    text: root.cur ? root.deg(root.cur.temperature_2m) : "–"
                    font.pixelSize: 44
                    font.weight: Font.DemiBold
                    font.features: { "tnum": 1 }
                }
                Txt {
                    text: root.cur ? root.describe(root.cur.weather_code)[0] : (root.error ? "Unavailable" : "Loading…")
                    font.pixelSize: 13
                    color: Theme.subtext
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            visible: root.cur !== null
            spacing: 14
            Stat { icon: "thermostat"; text: "Feels " + root.deg(root.cur?.apparent_temperature) }
            Stat { icon: "water_drop"; text: Math.round(root.cur?.relative_humidity_2m ?? 0) + "%" }
            Stat { icon: "air"; text: Math.round(root.cur?.wind_speed_10m ?? 0) + " km/h" }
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

        // next hours: six equal columns (a plain Row with set widths; a RowLayout bunches them up)
        Item {
            id: hoursBox
            Layout.fillWidth: true
            implicitHeight: 58
            Row {
                anchors.fill: parent
                Repeater {
                    model: root.hours
                    Column {
                        id: hr
                        required property var modelData
                        width: hoursBox.width / Math.max(1, root.hours.length)
                        spacing: 4
                        Txt {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: Qt.formatTime(new Date(hr.modelData.t), Config.s.use24h ? "HH:mm" : "hap")
                            font.pixelSize: 11
                            color: Theme.subtext
                        }
                        Icon { anchors.horizontalCenter: parent.horizontalCenter; text: root.icon(hr.modelData.code, hr.modelData.day); size: 20; material: true; renderType: Text.NativeRendering }
                        Txt {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: root.deg(hr.modelData.temp)
                            font.pixelSize: 12
                            font.features: { "tnum": 1 }
                        }
                    }
                }
            }
        }

        Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Qt.alpha(Theme.text, 0.08) }

        Repeater {
            model: root.days
            RowLayout {
                id: dy
                required property var modelData
                Layout.fillWidth: true
                spacing: 10
                Txt {
                    Layout.preferredWidth: 44
                    text: Qt.formatDate(new Date(dy.modelData.t + "T12:00:00"), "ddd")
                    font.pixelSize: 13
                }
                Icon { text: root.icon(dy.modelData.code, true); size: 20; material: true; renderType: Text.NativeRendering }
                Txt {
                    Layout.fillWidth: true
                    text: root.describe(dy.modelData.code)[0]
                    font.pixelSize: 12
                    color: Theme.subtext
                }
                Txt {
                    text: root.deg(dy.modelData.hi)
                    font.pixelSize: 13
                    font.weight: Font.DemiBold
                    font.features: { "tnum": 1 }
                }
                Txt {
                    Layout.preferredWidth: 30
                    horizontalAlignment: Text.AlignRight
                    text: root.deg(dy.modelData.lo)
                    font.pixelSize: 13
                    color: Theme.subtext
                    font.features: { "tnum": 1 }
                }
            }
        }

        Item { Layout.fillHeight: true }

        Txt {
            visible: root.fetchedAt > 0
            text: "Updated " + Qt.formatTime(new Date(root.fetchedAt), Config.s.use24h ? "HH:mm" : "h:mm ap") + " · Open-Meteo"
            font.pixelSize: 10
            color: Qt.alpha(Theme.subtext, 0.7)
        }
    }

    component Stat: RowLayout {
        property alias icon: ic.text
        property alias text: tx.text
        spacing: 4
        Icon { id: ic; size: 14; material: true; renderType: Text.NativeRendering; color: Theme.subtext }
        Txt { id: tx; font.pixelSize: 12; color: Theme.subtext }
    }
}
