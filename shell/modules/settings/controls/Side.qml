import QtQuick
import QtQuick.Layouts

// One of the two columns of a page (Columns.qml): Groups under each other. It hides while the search finds none.
ColumnLayout {
    id: side
    readonly property bool hasHit: {
        const c = side.children;
        for (let i = 0; i < c.length; ++i)
            if (c[i].hasHit === true)
                return true;
        return false;
    }
    visible: hasHit
    Layout.fillWidth: true
    Layout.alignment: Qt.AlignTop
    spacing: 14
}
