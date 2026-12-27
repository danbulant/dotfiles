import QtQuick
import Quickshell.Hyprland
import qs.Common
import qs.DCommon.Widgets

// Zen's separate toolbar for the whole desktop: navigation, the address of the site or the name of
// the application a screen shows, and the extension buttons pinned in Zen. Either in a bar of its
// own (TopBar) or as a widget in one of Dux's (BarWidget).
Item {
    id: root

    required property var desk
    required property var screen
    property real size: 32 // height of the buttons
    property color fieldColor: Theme.withAlpha(Theme.onSurface, 0.06)

    readonly property bool sliding: desk.sliding && desk.carousel.screen === screen
    readonly property string entryKey: sliding ? desk.viewedKey : desk.keyOn(Hyprland.monitorFor(screen))
    readonly property real clarity: sliding ? desk.carousel.sharpness : 1 // the text changes where it is invisible
    readonly property var entry: desk.model.entries[entryKey] ?? null
    readonly property bool site: entry?.kind === "web"
    readonly property string url: entry?.glance?.url || (entry?.url ?? "") // a glance inside Zen covers the site
    readonly property var address: /^([a-z-]+:\/\/)?(?:www\.)?([^\/?#]*)(.*)$/i.exec(url)
    readonly property int iconSize: Math.round(size * 0.56)

    implicitHeight: size

    // The middle of a button, in the coordinates of all screens.
    function middleOf(item) {
        return item.mapToItem(null, item.width / 2, 0).x + screen.x;
    }

    Row {
        id: navigation
        anchors.verticalCenter: parent.verticalCenter
        spacing: 2
        SidebarButton {
            desk: root.desk
            buttonSize: root.size
            iconSize: root.iconSize
            tooltipSide: "right" // below or above it would not fit into the panel
        }
        DActionButton {
            buttonSize: root.size
            iconSize: root.iconSize
            iconName: "arrow_back"
            tooltipText: "Back"
            tooltipSide: "right"
            enabled: root.site && !!root.desk.web?.canGoBack
            onClicked: root.desk.send("nav", { action: "back" })
        }
        DActionButton {
            buttonSize: root.size
            iconSize: root.iconSize
            iconName: "arrow_forward"
            tooltipText: "Forward"
            tooltipSide: "right"
            enabled: root.site && !!root.desk.web?.canGoForward
            onClicked: root.desk.send("nav", { action: "forward" })
        }
        DActionButton {
            buttonSize: root.size
            iconSize: root.iconSize
            iconName: root.entry?.busy ? "close" : "refresh"
            tooltipText: root.entry?.busy ? "Stop" : "Reload"
            tooltipSide: "right"
            enabled: root.site
            onClicked: root.desk.send("nav", { action: root.entry?.busy ? "stop" : "reload" })
        }
    }

    Rectangle {
        id: field
        anchors.left: navigation.right
        anchors.leftMargin: Theme.spacingXS
        anchors.right: buttons.left
        anchors.rightMargin: buttons.visible ? Theme.spacingXS : 0
        anchors.verticalCenter: parent.verticalCenter
        height: root.size
        radius: Theme.cornerRadiusM
        color: root.fieldColor
        clip: true

        DIcon {
            id: lock
            opacity: root.clarity
            visible: root.site || !root.entry
            anchors.left: parent.left
            anchors.leftMargin: Theme.spacingS + 2
            anchors.verticalCenter: parent.verticalCenter
            size: 16
            color: Theme.onSurfaceVariant
            name: !root.entry ? "search" : /^https:/.test(root.url) ? "lock" : "public"
        }
        EntryIcon {
            opacity: root.clarity
            visible: !lock.visible
            anchors.left: lock.left
            anchors.verticalCenter: parent.verticalCenter
            desk: root.desk
            entry: lock.visible ? null : root.entry
            size: 18
        }
        StyledText {
            id: main
            opacity: root.clarity
            anchors.left: lock.right
            anchors.leftMargin: Theme.spacingS
            anchors.verticalCenter: parent.verticalCenter
            width: Math.max(0, Math.min(implicitWidth, parent.width - x - Theme.spacingS))
            text: root.site ? root.address?.[2] || root.url : root.entry?.name || "Search or enter address"
            textFormat: Text.PlainText
            wrapMode: Text.NoWrap
            elide: Text.ElideRight
            font.pixelSize: Theme.fontSizeSmall + 1
            font.weight: root.entry && !root.site ? Font.Medium : Font.Normal
            color: root.entry ? Theme.onSurface : Theme.onSurfaceVariant
        }
        StyledText {
            opacity: root.clarity
            anchors.left: main.right
            anchors.leftMargin: root.site ? 0 : Theme.spacingS
            anchors.right: parent.right
            anchors.rightMargin: Theme.spacingS
            anchors.verticalCenter: parent.verticalCenter
            text: root.site ? (root.address?.[3] ?? "").replace(/^\/$/, "") : root.entry && root.entry.title !== root.entry.name ? root.entry.title : ""
            textFormat: Text.PlainText
            wrapMode: Text.NoWrap
            elide: Text.ElideRight
            font.pixelSize: Theme.fontSizeSmall + 1
            color: Theme.onSurfaceVariant
        }
        StateLayer {
            stateColor: Theme.onSurface
            cornerRadius: field.radius
            onClicked: {
                if (!root.site) {
                    root.desk.openPalette();
                    return;
                }
                root.desk.focusWindow(root.desk.host);
                root.desk.send("editUrl");
            }
        }
    }

    Row {
        id: buttons
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        width: visible ? implicitWidth : 0
        visible: root.site
        spacing: 2

        Repeater {
            model: root.desk.extensions
            delegate: ExtensionButton {
                id: extension
                width: root.size
                height: root.size
                tooltipSide: "left"
                onClicked: root.desk.runExtension(modelData.id, root.middleOf(extension))
            }
        }
        DActionButton {
            id: siteButton
            buttonSize: root.size
            iconSize: root.iconSize
            iconName: "tune"
            tooltipText: "Extensions and site settings"
            tooltipSide: "left"
            onClicked: root.desk.openSiteMenu(root.middleOf(siteButton))
        }
    }
}
