pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import qs

// Keeps the computer awake (no lock / screens off / suspend) while you watch, listen or talk:
//  - a media player says it is playing (MPRIS: a video in the browser, mpv, VLC, Spotify…)
//  - an app records from the microphone (a call, OBS…)
//  - a game is open (Game.qml, which also catches games Hyprland's "game" tag misses)
// Playback is read from MPRIS rather than from audio streams: browsers keep an audio stream "running" for a
// silent video, which would keep the screens on forever.
// The microphone is read from PulseAudio source-outputs on pactl events (no polling). EasyEffects'
// own capture, audio visualizers (cava) and level meters are not calls, so they don't count.
Singleton {
    id: root

    property var micApps: []       // binaries recording from a microphone right now
    readonly property bool mic: micApps.length > 0
    readonly property bool media: (Media.playingNow !== null)
    readonly property bool awake: media || mic || Game.running
    readonly property string why: [media ? "media playing: " + [...Media.players.filter(p => p.isPlaying).map(p => p.identity + " (" + p.dbusName + ")")].join(", ") : "", mic ? "microphone in use: " + micApps.join(", ") : "", Game.running ? "game: " + Game.what : ""].filter(s => s).join("; ")

    readonly property var notCalls: /^(easyeffects|cava|pavucontrol|pwvucontrol|quickshell|qs|wireplumber|pipewire)$/

    Process {
        id: sub
        running: true
        command: ["pactl", "subscribe"]
        stdout: SplitParser {
            onRead: line => {
                if (line.includes("source-output"))
                    debounce.restart();
            }
        }
        // pactl subscribe ends if PipeWire restarts: start it again after a moment
        onExited: restartSub.restart()
    }
    Timer {
        id: restartSub
        interval: 3000
        onTriggered: {
            sub.running = true;
            debounce.restart();
        }
    }
    Timer {
        id: debounce
        interval: 400
        onTriggered: {
            if (lister.running)
                restart();
            else
                lister.running = true;
        }
    }
    Process {
        id: lister
        command: ["sh", "-c", "pactl -f json list source-outputs; echo; pactl -f json list sources short"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const parts = text.trim().split("\n").filter(s => s.trim());
                    const outs = JSON.parse(parts[0]);
                    const monitors = new Set();
                    for (const s of JSON.parse(parts[1] ?? "[]"))
                        if (String(s.name).endsWith(".monitor"))
                            monitors.add(s.index);
                    const apps = [];
                    for (const o of outs) {
                        const p = o.properties ?? {};
                        const bin = String(p["application.process.binary"] ?? p["application.name"] ?? "?");
                        if (o.corked || monitors.has(o.source) || p["stream.capture.sink"] === "true" || root.notCalls.test(bin))
                            continue;
                        if (String(p["media.name"] ?? "").toLowerCase().includes("peak"))
                            continue;
                        if (!apps.includes(bin))
                            apps.push(bin);
                    }
                    root.micApps = apps;
                } catch (e) {
                    console.warn("AwakeAudio: bad pactl output", e);
                }
            }
        }
    }
    Component.onCompleted: debounce.restart()

    IpcHandler {
        target: "awake"
        function state(): string {
            return JSON.stringify({ awake: root.awake, why: root.why, micApps: root.micApps });
        }
    }
}
