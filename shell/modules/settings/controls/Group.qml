import QtQuick
import QtQuick.Layouts
import qs
import qs.components
import qs.services

Rectangle {
    id: grp
    default property alias rows: inner.data
    property string title: ""
    // from the rows' `hit`, not `visible`: a row's visible is also false while this group is hidden,
    // so a hidden group would never come back
    readonly property bool hasHit: {
        const c = inner.children;
        for (let i = 0; i < c.length; ++i)
            if (c[i].hit === true)
                return true;
        return false;
    }
    visible: hasHit
    Layout.fillWidth: true
    implicitHeight: inner.implicitHeight + (title ? 34 : 8)
    radius: 22
    color: Theme.container
    Txt {
        visible: grp.title !== ""
        x: 18; y: 12
        text: grp.title
        font.pixelSize: 12
        font.weight: Font.DemiBold
        color: Theme.subtext
    }
    ColumnLayout {
        id: inner
        anchors.fill: parent
        anchors.margins: 4
        anchors.topMargin: grp.title ? 30 : 4
        spacing: 0
    }
}
