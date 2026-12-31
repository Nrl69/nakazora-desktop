import QtQuick
import QtQuick.Layouts
import qs
import qs.components
import qs.components.settings
import qs.services

// The rarely needed rows at the end of a Group, folded under "More". They are open from the start when one of them
// (`keys`, names in Config) was changed, and while searching.
ColumnLayout {
    id: more
    default property alias rows: body.data
    property string hint               // what is in there, in a few words
    property var keys: []
    property bool open: false
    readonly property bool hit: {
        const c = body.children;
        for (let i = 0; i < c.length; ++i)
            if (c[i].hit === true)
                return true;
        return false;
    }
    visible: hit
    Layout.fillWidth: true
    spacing: 0
    Component.onCompleted: open = keys.some(key => Config.changed(key))

    MoreHead {
        visible: !SettingsSearch.active
        hint: more.hint
        open: more.open
        onClicked: more.open = !more.open
    }
    ColumnLayout {
        id: body
        visible: more.open || SettingsSearch.active
        spacing: 0
    }
}
