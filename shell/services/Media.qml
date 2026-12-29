pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Services.Mpris
import "lrc.js" as Lrc

Singleton {
    id: root

    readonly property var players: Mpris.players.values
    // prefer a playing player, then the one that played last
    readonly property var playingNow: players.find(p => p.isPlaying) ?? null
    property var lastPlayed: null
    readonly property var all: players
    // a playing player, else the one that played last, else the first
    readonly property var active: playingNow ?? (players.includes(lastPlayed) ? lastPlayed : (players[0] ?? null))
    readonly property bool playing: active?.isPlaying ?? false

    onPlayingNowChanged: if (playingNow) lastPlayed = playingNow

    // ── music players (the music card and the song in the bar) ────────────
    // Browsers and video players don't count, except a browser tab on one of these music sites.
    readonly property var musicSites: ["open.spotify.com", "music.apple.com", "music.youtube.com"]
    // (chat apps too: Discord clips and videos play through the same media controls)
    readonly property var notMusic: /\b(zen|firefox|librewolf|floorp|chrom(e|ium)?|brave|vivaldi|opera|microsoft-edge|epiphany|qutebrowser|mpv|vlc|celluloid|haruna|totem|smplayer|kdenlive|obs|stremio|plex|vesktop|discord|legcord|webcord|electron|telegram|slack|teams)\b/i
    function isMusic(p: var): bool {
        if (!p)
            return false;
        if (!notMusic.test((p.desktopEntry || "") + " " + (p.identity || "")))
            return true;
        const url = String(p.metadata?.["xesam:url"] ?? "");
        return musicSites.some(h => url.startsWith("https://" + h + "/") || url.startsWith("https://" + h + "?") || url === "https://" + h);
    }
    readonly property var music: {
        const now = players.find(p => p.isPlaying && isMusic(p));
        if (now)
            return now;
        return players.includes(lastMusic) && isMusic(lastMusic) ? lastMusic : null;
    }
    property var lastMusic: null
    readonly property var playingMusic: players.find(p => p.isPlaying && isMusic(p)) ?? null
    onPlayingMusicChanged: if (playingMusic) lastMusic = playingMusic
    readonly property bool musicPlaying: music?.isPlaying ?? false

    // the song in the bar: while music plays, and a few seconds after it stops (skipping a song or seeking
    // pauses some players for a moment, which made the bar jump narrow and wide again)
    property bool musicLive: false
    onMusicPlayingChanged: {
        if (musicPlaying) {
            // started after being stopped for a while (not the short pause of a skip): show the card too
            if (!musicLive)
                peekDelay.restart();
            liveHold.stop();
            musicLive = true;
        } else {
            liveHold.restart();
        }
    }
    Timer {
        id: liveHold
        interval: 6000
        onTriggered: root.musicLive = root.musicPlaying
    }

    // a new song (or music starting): the island shows the music card for a moment (Island.qml).
    // Waits until the song's details stop changing (title, artist and art arrive one by one).
    signal musicPeek()
    readonly property string trackKey: music ? [music.dbusName, music.metadata?.["mpris:trackid"] ?? "", music.trackTitle, music.trackArtist].join("|") : ""
    onTrackKeyChanged: if (musicPlaying) peekDelay.restart()
    Timer {
        id: peekDelay
        interval: 350
        onTriggered: if (root.ready && root.musicPlaying && root.music?.trackTitle) root.musicPeek()
    }
    // no card for what was already playing when the shell started
    property bool ready: false
    Timer {
        running: true
        interval: 3000
        onTriggered: root.ready = true
    }

    // ── the audio format, for the badge on the music card ────────────────
    // Players have no common way to send it. Read here: "<anything>:codec" (FFmpeg's names) with
    // "<anything>:sampleRate", ":bitDepth", ":bitRate" (kbit/s) and ":channels" beside it.
    // { codec: "FLAC", detail: "24/96", lossless, hires }, or null when the player doesn't say.
    readonly property var quality: qualityOf(music)
    readonly property var codecNames: ({
        flac: ["FLAC", true], alac: ["ALAC", true], wavpack: ["WAVPACK", true], ape: ["APE", true], tta: ["TTA", true],
        tak: ["TAK", true], wmalossless: ["WMA LOSSLESS", true], mlp: ["MLP", true], truehd: ["TRUEHD", true],
        shorten: ["SHN", true], s302m: ["PCM", true], wav: ["WAV", true], aiff: ["AIFF", true],
        mp3: ["MP3", false], mp3adu: ["MP3", false], mp3on4: ["MP3", false], mp2: ["MP2", false], mp1: ["MP1", false],
        aac: ["AAC", false], aac_latm: ["AAC", false], aac_fixed: ["AAC", false], opus: ["OPUS", false], vorbis: ["VORBIS", false],
        wmav1: ["WMA", false], wmav2: ["WMA", false], wmapro: ["WMA PRO", false], wmavoice: ["WMA", false],
        ac3: ["AC-3", false], eac3: ["E-AC-3", false], dts: ["DTS", false], dca: ["DTS", false], speex: ["SPEEX", false],
        amr_nb: ["AMR", false], amr_wb: ["AMR-WB", false], musepack7: ["MPC", false], musepack8: ["MPC", false],
        atrac3: ["ATRAC3", false], atrac3p: ["ATRAC3+", false], atrac9: ["ATRAC9", false], ra_144: ["REALAUDIO", false],
        ra_288: ["REALAUDIO", false], cook: ["REALAUDIO", false], gsm: ["GSM", false], qdm2: ["QDM2", false]
    })
    function qualityOf(p: var): var {
        const m = p?.metadata ?? {};
        const key = Object.keys(m).find(k => k.endsWith(":codec")) ?? "";
        const raw = String(m[key] ?? "").trim().toLowerCase();
        if (!raw)
            return null;
        const number = name => Number(m[key.replace(/codec$/, name)] ?? 0);
        const rate = number("sampleRate"), depth = number("bitDepth"), kbps = number("bitRate"), channels = number("channels");
        const c = raw.replace(/^lib/, "").replace(/float$/, "");
        const khz = r => String(Math.round(r / 100) / 10);
        let codec, lossless, detail = "";
        if (/^(dsd|dst|dsf|dff)/.test(c)) {
            // DSD64 = 2.8224 MHz; FFmpeg gives its PCM rate (an eighth of it)
            const base = rate > 0 ? (rate >= 2822400 ? rate : rate * 8) : 0;
            const mult = base > 0 ? Math.round(base / 44100) : 0;
            codec = "DSD" + (mult >= 64 ? mult : "");
            lossless = true;
        } else if (c.startsWith("pcm")) {
            codec = "PCM";
            lossless = true;
        } else {
            const known = codecNames[c];
            codec = known ? known[0] : c.toUpperCase();
            lossless = known ? known[1] : false;
        }
        if (!codec.startsWith("DSD")) {
            if (lossless && depth > 0 && rate > 0)
                detail = depth + "/" + khz(rate);
            else if (!lossless && kbps > 0)
                detail = String(Math.round(kbps));
            else if (rate > 0)
                detail = khz(rate) + " kHz";
        }
        if (channels > 2)
            detail += (detail ? " · " : "") + ({ 3: "2.1", 4: "4.0", 5: "5.0", 6: "5.1", 7: "6.1", 8: "7.1", 10: "7.1.2", 12: "7.1.4" }[channels] ?? channels + " ch");
        // hi-res: more than CD (16-bit / 48 kHz), or DSD
        const hires = codec.startsWith("DSD") || (lossless && (depth > 16 || rate > 48000));
        return { codec: codec, detail: detail, lossless: lossless, hires: hires };
    }
    // lyrics from xesam:asText (LRC when synced): { synced, lines: [{ time, text }] } or null
    readonly property var lyrics: lyricsOf(music)
    function lyricsOf(p: var): var {
        const t = String(p?.metadata?.["xesam:asText"] ?? "");
        if (!t.trim())
            return null;
        const l = Lrc.parse(t);
        return l.lines.length ? l : null;
    }
    // the line being sung at `seconds` in lyrics `l` (-1: none / not synced)
    function lyricIndex(l: var, seconds: real): int {
        return l?.synced ? Lrc.indexAt(l.lines, seconds) : -1;
    }

    // the player's own window: MPRIS Raise (shows an app that hid to its tray icon), then Hyprland focuses
    // its window by class (Raise alone doesn't switch workspaces on Hyprland) — a moment later, once a
    // hidden window is back
    function openApp(p: var): void {
        if (!p)
            return;
        if (p.canRaise)
            p.raise();
        const cls = String(p.desktopEntry || p.identity || "").replace(/[^A-Za-z0-9._-]/g, "").replace(/\./g, "[.]");
        if (!cls)
            return;
        focusLater.cls = cls;
        focusLater.restart();
    }
    Timer {
        id: focusLater
        property string cls
        interval: 250
        onTriggered: Hyprland.dispatch(`hl.dsp.focus({ window = "class:(?i)^(${cls})$" })`)
    }

    // "now playing" notifications from a music player (title and artist of the song it just started)
    function nowPlayingPlayer(appName: string): var {
        const a = String(appName || "").toLowerCase();
        if (!a)
            return null;
        return players.find(p => isMusic(p) && [p.identity, p.desktopEntry].some(n => n && (n.toLowerCase() === a || a.includes(n.toLowerCase())))) ?? null;
    }
    // the song's title in the notification's title, and its artist (when the player gives one) in the title
    // or text: so another notification that only mentions a word like the title ("Home") isn't dropped
    function isNowPlaying(entry: var, player: var): bool {
        const title = String(player?.trackTitle ?? "").trim().toLowerCase();
        if (!title)
            return false;
        const summary = String(entry.summary ?? "").toLowerCase();
        const text = summary + "\n" + String(entry.body ?? "").toLowerCase();
        const artist = String(player?.trackArtist ?? "").split(/[,&]/)[0].trim().toLowerCase();
        return summary.includes(title) && (!artist || text.includes(artist));
    }
}
