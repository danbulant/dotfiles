import QtQuick
import Quickshell
import qs.Common
import qs.DCommon.Widgets

// Favicon for a site, theme icon for an application.
Item {
    id: root

    required property var desk
    property var entry: null
    property int size: 20

    readonly property bool web: entry?.kind === "web"
    readonly property string source: {
        if (!entry)
            return "";
        if (web)
            return desk.icons[entry.icon] ? "file://" + desk.icons[entry.icon] : "";
        return Paths.getAppIcon(entry.appId, DesktopEntries.byId(entry.desktopId) ?? DesktopEntries.heuristicLookup(entry.appId)) ?? "";
    }
    readonly property bool missing: source === "" || image.status === Image.Error

    implicitWidth: size
    implicitHeight: size
    opacity: entry?.unloaded ? 0.45 : 1

    Behavior on opacity {
        NumberAnimation { duration: Theme.shortDuration }
    }

    Image {
        id: image
        anchors.fill: parent
        visible: !root.missing && !spinner.visible
        source: root.source
        sourceSize: Qt.size(root.size * 2, root.size * 2)
        fillMode: Image.PreserveAspectFit
        asynchronous: true
        smooth: true
        mipmap: true
    }

    DIcon {
        anchors.centerIn: parent
        visible: root.missing && !spinner.visible
        name: root.web ? "public" : "deployed_code"
        size: root.size
        color: Theme.onSurfaceVariant
    }

    DSpinner {
        id: spinner
        anchors.centerIn: parent
        size: root.size
        visible: !!root.entry?.busy
        running: visible
    }
}
