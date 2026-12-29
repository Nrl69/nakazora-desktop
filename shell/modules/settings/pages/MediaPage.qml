import QtQuick
import QtQuick.Layouts
import qs
import qs.components
import qs.services
import "../controls"

ColumnLayout {
    spacing: 12
    Group {
        Toggle { label: "Show now playing when hovering the island"; keywords: "media"; key: "hoverMedia" }
    }
    Group {
        title: "Music players"
        Toggle {
            label: "Open the music card on a new song"
            sub: "Spotify, Feishin, Tauon… and music sites in the browser. Videos and other browser tabs don't count."
            keywords: "now playing dynamic island peek"
            key: "musicPeek"
        }
        Range { label: "Card stays open"; keywords: "music card seconds peek"; key: "musicPeekSecs"; from: 1; to: 6; unit: "s"; enabled: Config.s.musicPeek }
        Toggle { label: "Lyrics on the card"; sub: "When the player sends synced lyrics."; keywords: "music lyrics"; key: "musicLyrics" }
        Toggle { label: "Level bars"; sub: "Small bars that move with the music, next to the song in the bar."; keywords: "music visualizer waveform"; key: "musicBars" }
        Toggle { label: "Hide now playing notifications"; sub: "Players like Cider send one for every song; the island shows the song instead."; keywords: "music notifications cider"; key: "hideNowPlayingNotifs" }
    }
}
