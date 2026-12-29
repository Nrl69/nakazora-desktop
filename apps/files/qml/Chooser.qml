import QtQuick
import QtCore

// Another app's "Open file" / "Save file" / "Choose folder" dialog, answered by Nakazora Files.
// The values come from the portal request through the `Chooser` context property.
Window {
    id: win
    width: size.w
    height: size.h
    minimumWidth: 680
    minimumHeight: 460
    visible: true
    color: Theme.bg
    title: browser.windowTitle
    // a dialog: Hyprland floats it (a window rule can also centre it)
    flags: Qt.Dialog

    signal chosen(var urls, string filterName)
    signal canceled

    Settings {
        id: size
        category: "chooser-window-3"
        property int w: 1585
        property int h: 1075
    }
    onClosing: {
        size.w = width
        size.h = height
        win.canceled()
    }

    Browser {
        id: browser
        settingsCategory: "chooser"
        mode: ChooserArgs.mode
        multiple: ChooserArgs.multiple
        acceptLabel: ChooserArgs.acceptLabel
        heading: ChooserArgs.title
        suggestedName: ChooserArgs.suggestedName
        filters: ChooserArgs.filters
        startUrl: ChooserArgs.folder
        onChosen: (urls, filterName) => win.chosen(urls, filterName)
        onCanceled: win.canceled()
    }
}
