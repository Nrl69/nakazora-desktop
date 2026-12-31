import QtQuick
import qs.components.settings
import qs.services

// A row the search can find: by its label, its description and `keywords`. While searching, only matching rows show,
// and a Group with none left hides. A row that belongs to another one sets `hit` itself.
SRow {
    property string keywords
    property bool hit: SettingsSearch.matches([label, sub, keywords])
    visible: hit
}
