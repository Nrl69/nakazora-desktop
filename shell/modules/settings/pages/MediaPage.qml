import QtQuick
import qs.services
import "../controls"

Columns {
    Side {
        Group {
            Toggle { label: "Show a new song"; sub: "Its card opens for a moment. Videos don't count."; keywords: "music card open on a new song peek spotify"; key: "musicPeek" }
            Range { label: "It stays"; keywords: "music card stays open seconds peek"; key: "musicPeekSecs"; from: 1; to: 6; unit: "s"; enabled: Draft.s.musicPeek }
            Toggle { label: "Lyrics on the card"; sub: "When the player sends them."; keywords: "music lyrics synced"; key: "musicLyrics" }
        }
    }
    Side {
        Group {
            Toggle { label: "Song when the pointer is on the bar"; keywords: "show now playing when hovering the island media"; key: "hoverMedia" }
            Toggle { label: "Level bars"; sub: "They move with the music, beside the song."; keywords: "music visualizer waveform"; key: "musicBars" }
            Toggle { label: "Hide the players' own notifications"; sub: "Some send one for every song."; keywords: "now playing notifications cider"; key: "hideNowPlayingNotifs" }
        }
    }
}
