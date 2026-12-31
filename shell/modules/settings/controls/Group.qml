import QtQuick
import qs.components.settings

// A card of SettingRows. It hides while none of them matches the search.
SGroup {
    id: grp
    // from the rows' `hit`, not `visible`: a row's visible is also false while this group is hidden,
    // so a hidden group would never come back
    readonly property bool hasHit: {
        const c = grp.content.children;
        for (let i = 0; i < c.length; ++i)
            if (c[i].hit === true)
                return true;
        return false;
    }
    visible: hasHit
}
