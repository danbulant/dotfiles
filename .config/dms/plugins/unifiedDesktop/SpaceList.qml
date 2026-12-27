import QtQuick
import Quickshell
import qs.Common
import qs.DCommon.Widgets

// The pinned rows and tabs of one space.
DFlickable {
    id: root

    required property var panel
    required property string space

    readonly property var desk: panel.desk
    readonly property var rows: desk.rowsOf[space] ?? ({ pinned: [], tabs: [] })
    readonly property alias pinnedRows: pinnedRows
    readonly property alias tabRows: tabRows

    contentHeight: body.height

    // Rows and buttons take their own clicks; this gets those beside and below them.
    MouseArea {
        width: root.width
        height: Math.max(root.height, body.height)
        acceptedButtons: Qt.RightButton
        onClicked: mouse => {
            const at = mapToItem(null, mouse.x, mouse.y);
            root.panel.openMenu(root.panel.spaceMenu(root.space), at.x, at.y);
        }
    }

    // --- Keeping the current entry in sight --------------------------------------------------

    readonly property string shownKey: space !== desk.space ? desk.restingKey(space) : desk.carousel.kind === "spaces" ? desk.activeKey : desk.viewedKey
    onShownKeyChanged: Qt.callLater(reveal)
    Component.onCompleted: Qt.callLater(reveal)

    function reveal() {
        for (const group of [pinnedRows, tabRows]) {
            for (let i = 0; i < group.count; i++) {
                const row = group.itemAt(i);
                if (!row?.modelData.members?.includes(shownKey))
                    continue;
                const top = group.mapToItem(body, 0, row.y).y;
                const wanted = Math.max(top + row.height + revealInsetBottom - height, Math.min(top - revealInsetTop, contentY));
                scrollTo(Math.max(0, Math.min(contentHeight - height, wanted)));
                return;
            }
        }
    }

    function scrollTo(y) {
        if (Math.abs(y - contentY) < 1)
            return;
        stopMomentum();
        scrolling.stop();
        if (Theme.reduceMotion || !visible) {
            contentY = y;
            return;
        }
        scrolling.to = y;
        scrolling.start();
    }

    NumberAnimation {
        id: scrolling
        target: root
        property: "contentY"
        duration: 180
        easing.type: Easing.OutCubic
    }

    // --- Rows --------------------------------------------------------------------------------

    Column {
        id: body
        x: Theme.spacingS
        width: parent.width - 2 * x
        spacing: Theme.spacingS

        // Space title
        Item {
            width: parent.width
            height: 28
            id: title
            readonly property var current: root.desk.model.spaces.find(s => s.id === root.space)

            HoverHandler { id: titleHover }

            SpaceIcon {
                id: titleIcon
                anchors.left: parent.left
                anchors.leftMargin: Theme.spacingM - 2
                anchors.verticalCenter: parent.verticalCenter
                icon: parent.current?.icon ?? ""
                size: 16
            }
            RenameField {
                id: rename
                panel: root.panel
                entryKey: "space:" + root.space
                current: title.current?.name ?? ""
                anchors.left: titleIcon.right
                anchors.leftMargin: Theme.spacingXS
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                onRenamed: name => root.desk.send("editSpace", { action: "rename", id: root.space, name: name })
            }
            StyledText {
                visible: !rename.visible
                anchors.left: titleIcon.right
                anchors.leftMargin: Theme.spacingS
                anchors.right: titleButtons.left
                anchors.verticalCenter: parent.verticalCenter
                elide: Text.ElideRight
                text: parent.current?.name ?? ""
                textFormat: Text.PlainText
                font.pixelSize: Theme.fontSizeSmall
                font.weight: Font.Medium
                color: Theme.onSurfaceVariant
            }
            Row {
                id: titleButtons
                visible: titleHover.hovered && !rename.visible && !root.panel.dragKeys.length
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                DActionButton {
                    buttonSize: 26
                    iconSize: 16
                    iconName: "create_new_folder"
                    tooltipText: "New folder"
                    enabled: root.desk.webReady
                    onClicked: root.desk.newFolder([], root.panel)
                }
                DActionButton {
                    buttonSize: 26
                    iconSize: 16
                    iconName: "more_horiz"
                    tooltipText: "Space menu"
                    onClicked: {
                        const at = mapToItem(null, 0, height);
                        root.panel.openMenu(root.panel.spaceMenu(root.space), at.x, at.y);
                    }
                }
            }
        }

        Column {
            id: pinnedColumn
            width: parent.width
            spacing: 2
            visible: pinnedRepeater.count > 0 || root.panel.dragKeys.length > 0

            Item {
                id: pinnedRows
                readonly property int count: pinnedRepeater.count
                function itemAt(i) { return pinnedRepeater.itemAt(i); }
                width: parent.width
                height: Math.max(pinnedList.implicitHeight, root.panel.dragKeys.length ? 20 : 0)
                Column {
                    id: pinnedList
                    width: parent.width
                    spacing: 2
                    Repeater {
                        id: pinnedRepeater
                        model: ScriptModel {
                            values: root.rows.pinned
                            objectProp: "key"
                        }
                        delegate: EntryRow {
                            panel: root.panel
                            width: pinnedList.width
                        }
                    }
                }
            }
        }

        // Zen's "Clear": closes the loose sites of this space. Applications stay.
        Item {
            id: divider
            width: parent.width
            height: 16
            Rectangle {
                anchors.left: parent.left
                anchors.right: clear.visible ? clear.left : parent.right
                anchors.rightMargin: clear.visible ? Theme.spacingS : 0
                anchors.verticalCenter: parent.verticalCenter
                height: 1
                color: Theme.outlineVariant
            }
            HoverHandler {
                id: dividerHover
                margin: 10
            }
            StyledText {
                id: clear
                visible: dividerHover.hovered && root.rows.tabs.some(r => r.key[0] === "w")
                anchors.right: parent.right
                anchors.rightMargin: Theme.spacingXS
                anchors.verticalCenter: parent.verticalCenter
                text: "Clear"
                font.pixelSize: Theme.fontSizeSmall
                color: clearArea.containsMouse ? Theme.primary : Theme.onSurfaceVariant
                MouseArea {
                    id: clearArea
                    anchors.fill: parent
                    anchors.margins: -4
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.desk.send("clear", { space: root.space })
                }
            }
        }

        Rectangle {
            width: parent.width
            height: 36
            radius: Theme.cornerRadiusM
            color: "transparent"
            DIcon {
                id: plus
                anchors.left: parent.left
                anchors.leftMargin: Theme.spacingM - 2
                anchors.verticalCenter: parent.verticalCenter
                name: "add"
                size: 18
                color: Theme.onSurfaceVariant
            }
            StyledText {
                anchors.left: plus.right
                anchors.leftMargin: Theme.spacingS + 2
                anchors.verticalCenter: parent.verticalCenter
                text: "New tab"
                font.pixelSize: Theme.fontSizeSmall + 1
                color: Theme.onSurfaceVariant
            }
            StateLayer {
                stateColor: Theme.onSurface
                onClicked: root.desk.openPalette()
            }
        }

        Item {
            id: tabRows
            readonly property int count: tabRepeater.count
            function itemAt(i) { return tabRepeater.itemAt(i); }
            width: parent.width
            height: Math.max(tabList.implicitHeight, root.panel.dragKeys.length ? 60 : 0)
            Column {
                id: tabList
                width: parent.width
                spacing: 2
                Repeater {
                    id: tabRepeater
                    model: ScriptModel {
                        values: root.rows.tabs
                        objectProp: "key"
                    }
                    delegate: EntryRow {
                        panel: root.panel
                        width: tabList.width
                    }
                }
            }
        }
    }
}
