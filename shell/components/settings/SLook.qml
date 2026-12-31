pragma Singleton
import QtQuick
import Quickshell
import qs

// The look the controls and cards of the Settings window share. The shades are laid over whatever is behind them,
// so they fit every colour scheme, light and dark, and the see-through window.
Singleton {
    readonly property color card: Qt.alpha(Theme.text, 0.045)
    readonly property color edge: Qt.alpha(Theme.text, 0.07)      // border of a card, line between two rows
    readonly property color field: Qt.alpha(Theme.text, 0.075)    // a control at rest
    readonly property color hover: Qt.alpha(Theme.text, 0.13)
    readonly property int cardRadius: 14
    readonly property int radius: 9                               // of buttons, fields and lists
    readonly property int control: 32                             // their height
    readonly property int margin: 16                              // from a card's edge to what is in it
}
