import QtQuick
import qs.components.settings
import qs.services
import "../controls"

Columns {
    Side {
        Group {
            SettingRow {
                label: "Wallpaper"
                keywords: "change choose background picture"
                SButton { text: "Choose"; icon: "wallpaper"; onClicked: Panels.toggle("wallpaper") }
            }
        }
    }
    Side {
        Group {
            TextSetting {
                label: "Folder"
                sub: Wallpapers.note
                keywords: "wallpaper folder pictures"
                key: "wallpaperDir"
                placeholder: Wallpapers.shorten(Wallpapers.standard)
            }
        }
    }
}
