import QtQuick
import QtQuick.Layouts
import qs.services

// The two columns of a page, each a Side. In a narrow window and in the search results they stand under each other.
GridLayout {
    id: cols
    readonly property bool hasHit: {
        const c = cols.children;
        for (let i = 0; i < c.length; ++i)
            if (c[i].hasHit === true)
                return true;
        return false;
    }
    columns: width < 820 || SettingsSearch.active ? 1 : 2
    uniformCellWidths: true
    columnSpacing: 14
    rowSpacing: 14
}
