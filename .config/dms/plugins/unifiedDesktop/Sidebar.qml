import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Common
import qs.Widgets as Dux
import qs.DCommon.Widgets
import "Model.js" as Model

// The sidebar on one screen. Reserves space while shown; when toggled off it leaves a thin strip
// that slides it back in over the windows on hover, like Zen's compact mode.
PanelWindow {
    id: view

    required property var desk

    readonly property bool peeking: !desk.shown && desk.hoverReveal && !dismissed && (hover.hovered || dragKeys.length > 0 || menu.openState)
    // Hiding it with the pointer still on it must hide it.
    property bool dismissed: false
    readonly property bool open: desk.shown || peeking
    // Dux generates Hyprland's gaps from the same bar setting, so the panel lines up with windows.
    readonly property real gap: Math.max(4, SettingsData.getPrimaryBarConfig()?.spacing ?? 4)
    readonly property var entry: desk.activeEntry
    readonly property bool site: entry?.kind === "web"

    property var dragKeys: []
    property point dragPoint
    property string dropRow: ""
    property string dropContainer: ""
    property string dropPlace: ""
    property string renaming: "" // key of an entry, "f:<folder>" or "space:<id>"
    readonly property bool addressAbove: desk.topBar || desk.inBar(screen)

    WlrLayershell.namespace: "dms:unified-sidebar"
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.keyboardFocus: renaming || desk.selection.length ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None
    color: "transparent"
    anchors { left: true; top: true; bottom: true }
    implicitWidth: desk.sidebarWidth + gap
    // Hidden it takes 1 - 1 pixels: with none at all it would be placed after the top bar's space, and
    // change its height on every toggle.
    exclusiveZone: desk.shown ? implicitWidth : 1
    margins.left: desk.shown ? 0 : -1

    mask: Region {
        width: view.open ? view.width : view.desk.hoverReveal ? 4 : 0
        height: view.height
    }

    Dux.WindowBlur {
        targetWindow: view
        surfaceColor: surface.color
        blurX: surface.x
        blurY: surface.y
        blurWidth: surface.visible ? surface.width : 0
        blurHeight: surface.visible ? surface.height : 0
        blurRadius: surface.radius
    }

    // What other bars take at the top of the screen; this panel has the rest.
    readonly property real inset: Math.max(0, screen.height - height)

    // The list of the current space.
    readonly property var list: {
        for (let i = 0; i < pages.count; i++) {
            const page = pages.itemAt(i);
            if (page?.current)
                return page.item;
        }
        return null;
    }

    // The middle of a button, in the coordinates of all screens.
    function middleOf(item) {
        return view.screen.x + item.mapToItem(null, item.width / 2, 0).x;
    }

    // --- Actions of rows ---------------------------------------------------------------------

    function clicked(key, button, modifiers, item, x, y) {
        renaming = "";
        const folder = key[0] === "f";
        if (button === Qt.RightButton) {
            const at = item.mapToItem(null, x, y);
            openMenu(folder ? folderMenu(key) : entryMenu(key), at.x, at.y);
        } else if (button === Qt.MiddleButton) {
            if (!folder)
                desk.closeKeys([key], false);
        } else if (folder) {
            desk.send("folder", { action: "toggle", id: key.slice(2) });
        } else if (modifiers & Qt.ControlModifier) {
            desk.toggleSelected(key);
        } else if (modifiers & Qt.ShiftModifier) {
            desk.selectRange(key);
        } else if (modifiers & Qt.AltModifier) {
            desk.peek(key);
        } else {
            desk.clearSelection();
            desk.activate(key, view.screen.name);
        }
    }

    function openMenu(items, x, y) {
        menu.menuItems = items;
        // The panel starts below the bar, the menu works in screen coordinates.
        menuY = view.screen.y + y + view.screen.height - view.height;
        menu.open(view.screen, x, menuY - view.screen.y, false);
    }
    property real menuY: 0 // of the last menu, in the coordinates of all screens

    function item(text, icon, action, more) {
        return Object.assign({ type: "item", text: text, icon: icon, action: action }, more);
    }

    readonly property var separator: ({ type: "separator" })

    // Dux's menus have one level. This one shows another list in its place, with a way back.
    function submenu(text, icon, items, more) {
        return item(text, icon, () => {
            const before = menu.menuItems;
            const back = item("Back", "arrow_back", () => Qt.callLater(() => menu.menuItems = before), { keepOpen: true });
            Qt.callLater(() => menu.menuItems = [back, separator].concat(items));
        }, Object.assign({ keepOpen: true, trailingIcon: "chevron_right" }, more));
    }

    // Asks before something that takes tabs with it.
    function confirmed(text, icon, question, action, more) {
        return submenu(text, icon, [item(question, icon, action, { isDestructive: true })], Object.assign({ isDestructive: true }, more));
    }

    function entryMenu(key) {
        const keys = desk.selection.includes(key) ? desk.selection : [key];
        const entries = keys.map(k => desk.model.entries[k]);
        const entry = entries[0];
        const many = keys.length > 1;
        const container = desk.model.containerOf[key] ?? "";
        const sites = entries.filter(e => e.kind === "web");
        const ids = sites.map(e => e.id);
        const site = !many && sites.length === 1;
        const items = [];
        if (many) {
            items.push(item("Split side by side", "splitscreen_right", () => desk.split(keys, "vsep")));
            items.push(item("Split stacked", "splitscreen_bottom", () => desk.split(keys, "hsep")));
        } else {
            items.push(item("Glance", "preview", () => desk.peek(key)));
            if (desk.activeKey && desk.activeKey !== key && !(desk.model.groupOf[key] ?? []).includes(desk.activeKey))
                items.push(item("Split with current tab", "splitscreen_right", () => desk.split([desk.activeKey, key])));
            if (desk.model.groupOf[key])
                items.push(item("Take out of split", "call_split", () => desk.unsplit(key)));
        }
        if (sites.length) {
            items.push(separator);
            const loud = sites.some(e => !e.muted);
            items.push(item("Reload", "refresh", () => desk.send("reload", { ids: ids })));
            items.push(item(loud ? "Mute" : "Unmute", loud ? "volume_off" : "volume_up", () => desk.send("mute", { ids: ids, muted: loud })));
            items.push(item(many ? "Copy links" : "Copy link", "link", () => Quickshell.clipboardText = sites.map(e => e.url).join("\n")));
            items.push(item("Duplicate", "content_copy", () => desk.send("duplicate", { ids: ids })));
        }
        items.push(separator);
        if (container !== "essentials")
            items.push(item("Add to essentials", "star", () => desk.move(keys, "essentials", "", true)));
        if (!container.startsWith("pinned:"))
            items.push(item(container.startsWith("folder:") ? "Out of its folder" : "Pin to space", "keep", () => desk.move(keys, "pinned:" + desk.space, "", true)));
        if (!container.startsWith("tabs:"))
            items.push(item("Unpin", "keep_off", () => desk.move(keys, "tabs:" + desk.space, "", false)));
        items.push(submenu("Move to", "drive_file_move", moveMenu(keys, container)));
        if (site && container !== "essentials")
            items.push(item("Rename", "edit", () => view.renaming = key));
        if (site && entry.pinned && entry.strayed) {
            items.push(item("Back to pinned page", "undo", () => desk.send("pinnedPage", { id: entry.id })));
            items.push(item("Pin this page instead", "published_with_changes", () => desk.send("pinnedPage", { id: entry.id, replace: true })));
        }
        if (sites.length) {
            const more = [];
            for (const identity of desk.web?.identities ?? [])
                if (sites.some(e => e.container !== identity.id))
                    more.push(item("Reopen in " + identity.name, "tab_group", () => desk.send("reopenIn", { ids: ids, container: identity.id })));
            if (sites.some(e => e.container))
                more.push(item("Reopen without container", "tab", () => desk.send("reopenIn", { ids: ids, container: 0 })));
            if (more.length)
                more.push(separator);
            more.push(item("Bookmark", "bookmark", () => desk.inZen("bookmark", { ids: ids })));
            if (site && container !== "essentials" && /^https?:/.test(entry.url))
                more.push(item("Always open " + Model.hostOf(entry.url) + " here", "alt_route", () => desk.inZen("routeHere", { id: entry.id, space: desk.space })));
            if (site && entry.pinned)
                more.push(item("Edit pinned address", "edit_location_alt", () => desk.inZen("panel", { kind: "pinnedUrl", id: entry.id })));
            if (site) {
                more.push(item("Change icon", "add_reaction", () => desk.inZen("icon", { kind: "tab", id: entry.id })));
                more.push(item("All options of Zen", "open_in_new", () => desk.openNativeMenu("tab", entry.id, view.menuY)));
            }
            items.push(submenu("More", "more_horiz", more));
        }
        items.push(separator);
        if (sites.some(e => !e.unloaded))
            items.push(item("Unload", "bedtime", () => desk.send("unload", { ids: ids })));
        if (site)
            items.push(submenu("Close others", "tab_close", closeMenu(key)));
        if (entries.some(e => e.pinned))
            items.push(item("Remove", "delete", () => desk.closeKeys(keys, true)));
        items.push(item(many ? "Close " + keys.length + " tabs" : "Close", "close", () => desk.closeKeys(keys, false)));
        return items;
    }

    // For entries and folders.
    function moveMenu(keys, container) {
        const items = [
            item("Top", "vertical_align_top", () => desk.move(keys, container, "", false)),
            item("Bottom", "vertical_align_bottom", () => desk.move(keys, container, "", true))
        ];
        const within = desk.webReady ? Object.keys(desk.model.folders).filter(id => desk.model.folders[id].space === desk.space && container !== "folder:" + id && keys.every(k => Model.canHold(desk.model, "folder:" + id, k))) : [];
        if (desk.webReady)
            items.push(separator);
        within.forEach(id => items.push(item(desk.model.folders[id].name, "folder", () => desk.move(keys, "folder:" + id, "", true))));
        if (desk.webReady && keys.every(k => k[0] !== "f"))
            items.push(item("New folder…", "create_new_folder", () => desk.newFolder(keys, view)));
        if (keys.every(k => k[0] === "f") && container.startsWith("folder:"))
            items.push(item("Out of its folder", "drive_file_move_outline", () => desk.move(keys, "pinned:" + desk.space, "", true)));
        const spaces = container === "essentials" ? [] : desk.model.spaces.filter(s => s.id !== desk.space && !s.locked);
        if (spaces.length)
            items.push(separator);
        const kind = container.startsWith("tabs:") ? "tabs:" : "pinned:";
        spaces.forEach(s => items.push(item(s.name, "workspaces", () => desk.move(keys, kind + s.id, "", false))));
        return items;
    }

    // Only loose sites, like Zen. Applications have to be closed one by one or by selecting them.
    function closeMenu(key) {
        const items = [];
        for (const [which, text, icon] of [["others", "Other tabs", "tab_close"], ["above", "Tabs above", "vertical_align_top"], ["below", "Tabs below", "vertical_align_bottom"], ["duplicates", "Duplicates", "tab_close_inactive"]]) {
            const keys = Model.sitesAround(desk.model, key, which);
            items.push(item(text + " (" + keys.length + ")", icon, () => desk.closeKeys(keys, false), { enabled: keys.length > 0 }));
        }
        items.push(separator);
        items.push(item("Reopen last closed", "history", () => desk.reopen(), { enabled: desk.canReopen }));
        return items;
    }

    function folderMenu(key) {
        const id = key.slice(2);
        const folder = desk.model.folders[id];
        const count = Model.insideFolder(desk.model, id).filter(k => k[0] === "w").length;
        return [
            item("Rename", "edit", () => view.renaming = key),
            item("Change icon", "add_reaction", () => desk.inZen("icon", { kind: "folder", id: id })),
            item("New folder inside", "create_new_folder", () => desk.newFolder([], view, id)),
            submenu("Move to", "drive_file_move", moveMenu([key], desk.model.containerOf[key])),
            separator,
            item("Unload all", "bedtime", () => desk.send("folder", { action: "unload", id: id })),
            item("Unpack", "folder_off", () => desk.removeFolder(id, "unpack")),
            item("All options of Zen", "open_in_new", () => desk.openNativeMenu("folder", id, view.menuY)),
            separator,
            confirmed("Delete", "delete", count ? "Delete with " + count + (count === 1 ? " site" : " sites") : "Delete " + folder.name, () => desk.removeFolder(id, "delete"))
        ];
    }

    // Of a space: on its title, on the empty part of its list and on its button.
    function spaceMenu(id) {
        const space = desk.model.spaces.find(s => s.id === id);
        const here = id === desk.space;
        const count = ["tabs:", "pinned:"].reduce((all, kind) => all + desk.model.order[kind + id].reduce((n, k) => n + (k[0] === "f" ? Model.insideFolder(desk.model, k.slice(2)).filter(i => i[0] === "w").length : k[0] === "w" ? 1 : 0), 0), 0);
        const zen = { enabled: desk.webReady && !space.locked };
        const at = desk.model.spaces.indexOf(space);
        const last = desk.model.spaces.length - 1;
        const edit = (action, more) => desk.send("editSpace", Object.assign({ action: action, id: id }, more));
        const items = [];
        if (here) {
            items.push(item("New tab", "add", () => desk.openPalette()));
            items.push(item("New folder", "create_new_folder", () => desk.newFolder([], view), zen));
            items.push(item("Select all tabs", "select_all", () => desk.selection = desk.rows.tabs.reduce((all, r) => all.concat(r.members ?? []), [])));
            items.push(item("Reopen last closed", "history", () => desk.reopen(), { enabled: desk.canReopen }));
            items.push(separator);
        }
        items.push(item("Rename space", "edit", () => {
            desk.setSpace(id); // its name is only there to be changed while it shows
            view.renaming = "space:" + id;
        }, zen));
        items.push(item("Change icon", "add_reaction", () => desk.inZen("icon", { kind: "space", id: id }), zen));
        if (at > 0)
            items.push(item("Move left", "arrow_back", () => edit("move", { by: -1 }), zen));
        if (at < last)
            items.push(item("Move right", "arrow_forward", () => edit("move", { by: 1 }), zen));
        items.push(item("Unload its sites", "bedtime", () => edit("unload"), zen));
        items.push(item("New space", "library_add", () => desk.newSpace(), { enabled: desk.webReady }));

        const more = [];
        const identities = desk.web?.identities ?? [];
        if (identities.length)
            more.push(submenu("Container of new tabs", "tab_group", [{ id: 0, name: "None" }].concat(identities).map(i => item(i.name, i.id === (space.container ?? 0) ? "check" : "", () => edit("container", { container: i.id })))));
        more.push(item("Colours in Zen", "palette", () => desk.inZen("panel", { kind: "colours", id: id })));
        if (last > 0)
            more.push(item("Unload all other spaces", "bedtime", () => edit("unloadOthers")));
        more.push(separator);
        more.push(item("Sites that open in a space", "alt_route", () => desk.inZen("panel", { kind: "space-routing" })));
        more.push(item("Manage spaces", "space_dashboard", () => desk.inZen("panel", { kind: "spaces" })));
        more.push(item("All options of Zen", "open_in_new", () => desk.openNativeMenu("space", id, view.menuY)));
        items.push(submenu("More", "more_horiz", more, zen));
        items.push(separator);
        items.push(confirmed("Delete space", "delete", "Delete " + space.name + (count ? " with " + count + (count === 1 ? " site" : " sites") : ""), () => edit("delete"), { enabled: zen.enabled && last > 0 }));
        return items;
    }

    function hoverEntry(key, area) {
        const hovered = desk.model.entries[key];
        if (!hovered || !view.open) {
            tipDelay.stop(); // or it would come up after the pointer has gone
            tooltip.hide();
            return;
        }
        const at = area.mapToItem(null, area.width, area.height / 2);
        const place = hovered.kind === "web" ? Model.hostOf(hovered.url) : hovered.name;
        tipDelay.tip = [hovered.title, place !== hovered.title ? place : "", hovered.unloaded ? (hovered.kind === "web" ? "unloaded" : "not running") : "", desk.glanceOver(key) ? "glancing at " + desk.glanceOver(key).title : ""].filter(t => !!t).join("  ·  ");
        tipDelay.y = at.y + view.screen.height - view.height;
        tipDelay.restart();
    }

    Timer {
        id: tipDelay
        property string tip
        property real y
        interval: 600
        onTriggered: {
            if (!view.dragKeys.length && !menu.openState)
                tooltip.show(tip, view.width + Theme.spacingXS, y, view.screen, true, false);
        }
    }

    // Rows that move under a still pointer would leave the tooltip of another entry behind.
    readonly property string rowOrder: desk.rows.keys.join(" ")
    onRowOrderChanged: {
        tipDelay.stop();
        tooltip.hide();
    }

    Dux.DTooltip { id: tooltip }
    Dux.DContextMenu { id: menu; keyboardNavigable: true }
    Dux.DFocusGrab {
        windows: [menu.contextWindow]
        wanted: menu.openState
    }
    // Typing goes to a name being changed, wherever the keyboard was before. A click elsewhere ends it.
    // Often a menu led here, and that gives the keyboard back a moment after it has closed.
    Dux.DFocusGrab {
        windows: [view]
        wanted: view.renaming !== "" && !menuGone.running && !menu.openState
        onCleared: view.renaming = ""
    }
    Timer {
        id: menuGone
        interval: 120
    }
    Connections {
        target: menu
        function onOpenStateChanged() { menuGone.restart(); }
    }

    // --- Dragging ----------------------------------------------------------------------------

    function beginDrag(keys) {
        tooltip.hide();
        tipDelay.stop();
        dragKeys = keys;
    }

    function dragTo(area, x, y) {
        dragPoint = area.mapToItem(surface, x, y);
        dropRow = dropContainer = dropPlace = "";
        const groups = [[essentials, "essentials"]];
        // Rows scrolled out of sight lie under the essentials.
        if (list && lists.contains(area.mapToItem(lists, x, y)))
            groups.push([list.pinnedRows, "pinned:" + desk.space], [list.tabRows, "tabs:" + desk.space]);
        for (const [group, container] of groups) {
            const at = area.mapToItem(group, x, y);
            if (at.x < -view.gap * 2 || at.x > group.width + view.gap * 2 || at.y < -6 || at.y > group.height + 6)
                continue;
            dropContainer = container;
            for (let i = 0; i < group.count; i++) {
                const row = group.itemAt(i);
                if (!row || at.y < row.y - 2 || at.y > row.y + row.height + 2 || at.x < row.x - 4 || at.x > row.x + row.width + 4)
                    continue;
                if (dragKeys.includes(row.rowKey))
                    return;
                const part = group === essentials ? (at.x - row.x) / row.width : (at.y - row.y) / row.height;
                const folders = dragKeys.some(k => k[0] === "f");
                const into = folders && row.rowKey[0] !== "f" ? "" : "into";
                const place = part < 0.28 ? "before" : part > 0.72 ? "after" : into || (part < 0.5 ? "before" : "after");
                if (!dragKeys.every(k => Model.canHold(desk.model, place === "into" && row.rowKey[0] === "f" ? "folder:" + row.rowKey.slice(2) : row.modelData.container, k))) {
                    dropContainer = "";
                    return;
                }
                dropRow = row.rowKey;
                dropContainer = row.modelData.container;
                dropPlace = place;
                return;
            }
            return;
        }
    }

    function endDrag() {
        const keys = dragKeys;
        const [row, container, place] = [dropRow, dropContainer, dropPlace];
        cancelDrag();
        if (!container)
            return;
        if (place === "into") {
            if (row[0] === "f")
                desk.move(keys, "folder:" + row.slice(2), "", true);
            else
                desk.split([row].concat(keys));
            return;
        }
        if (!row && keys.every(k => desk.model.containerOf[k] === container))
            return;
        desk.move(keys, container, row, place !== "before");
    }

    function cancelDrag() {
        dragKeys = [];
        dropRow = dropContainer = dropPlace = "";
    }

    // --- Layout ------------------------------------------------------------------------------

    Item {
        anchors.fill: parent

        HoverHandler {
            id: hover
            onHoveredChanged: if (!hovered) view.dismissed = false
        }

        Connections {
            target: view.desk
            function onShownChanged() { view.dismissed = !view.desk.shown && hover.hovered; }
        }

        Rectangle {
            id: surface
            width: view.desk.sidebarWidth
            height: parent.height - view.gap * 2
            y: view.gap
            x: view.open ? view.gap : -width // as far as the windows move
            visible: x > -width
            radius: Theme.windowRadius
            color: Theme.floatingSurface
            border.width: 1
            border.color: Theme.outlineVariant

            focus: true
            Keys.onEscapePressed: view.desk.clearSelection()
            Keys.onDeletePressed: view.desk.closeKeys(view.desk.selection, false)

            Behavior on x { WindowMotion { desk: view.desk } }

            Column {
                id: head
                anchors { left: parent.left; right: parent.right; top: parent.top; margins: Theme.spacingS }
                spacing: Theme.spacingS

                // Navigation and address, unless the top bar has them.
                Item {
                    visible: !view.addressAbove
                    width: parent.width
                    height: 32

                    Row {
                        spacing: 2
                        DActionButton {
                            buttonSize: 32
                            iconSize: 18
                            iconName: "arrow_back"
                            tooltipText: "Back"
                            enabled: view.site && !!view.desk.web?.canGoBack
                            onClicked: view.desk.send("nav", { action: "back" })
                        }
                        DActionButton {
                            buttonSize: 32
                            iconSize: 18
                            iconName: "arrow_forward"
                            tooltipText: "Forward"
                            enabled: view.site && !!view.desk.web?.canGoForward
                            onClicked: view.desk.send("nav", { action: "forward" })
                        }
                        DActionButton {
                            buttonSize: 32
                            iconSize: 18
                            iconName: view.entry?.busy ? "close" : "refresh"
                            tooltipText: view.entry?.busy ? "Stop" : "Reload"
                            enabled: view.site
                            onClicked: view.desk.send("nav", { action: view.entry?.busy ? "stop" : "reload" })
                        }
                    }
                    Row {
                        anchors.right: parent.right
                        spacing: 2
                        DActionButton {
                            id: siteButton
                            buttonSize: 32
                            iconSize: 18
                            iconName: "tune"
                            tooltipText: "Extensions and site settings"
                            enabled: view.site
                            onClicked: view.desk.openSiteMenu(view.middleOf(siteButton))
                        }
                        SidebarButton { desk: view.desk }
                    }
                }

                // Address of the site, or the name of the application.
                Rectangle {
                    visible: !view.addressAbove
                    width: parent.width
                    height: 36
                    radius: Theme.cornerRadiusM
                    color: Theme.withAlpha(Theme.onSurface, 0.06)

                    DIcon {
                        id: addressIcon
                        anchors.left: parent.left
                        anchors.leftMargin: Theme.spacingM - 2
                        anchors.verticalCenter: parent.verticalCenter
                        size: 16
                        color: Theme.onSurfaceVariant
                        name: !view.entry ? "search" : !view.site ? "web_asset" : /^https:/.test(view.entry.url) ? "lock" : "public"
                    }
                    StyledText {
                        anchors.left: addressIcon.right
                        anchors.leftMargin: Theme.spacingS
                        anchors.right: parent.right
                        anchors.rightMargin: Theme.spacingS
                        anchors.verticalCenter: parent.verticalCenter
                        elide: Text.ElideRight
                        wrapMode: Text.NoWrap
                        textFormat: Text.PlainText
                        font.pixelSize: Theme.fontSizeSmall + 1
                        color: view.entry ? Theme.onSurface : Theme.onSurfaceVariant
                        text: view.site ? Model.hostOf(view.entry.glance?.url || view.entry.url) : view.entry?.name || "Search or enter address"
                    }
                    StateLayer {
                        stateColor: Theme.onSurface
                        onClicked: {
                            if (view.site)
                                view.desk.send("editUrl");
                            else
                                view.desk.openPalette();
                        }
                    }
                }

                Flow {
                    visible: !view.addressAbove && view.desk.extensions.length > 0
                    width: parent.width
                    spacing: 2
                    Repeater {
                        model: view.desk.extensions
                        delegate: ExtensionButton {
                            id: extension
                            enabled: view.site
                            onClicked: view.desk.runExtension(modelData.id, view.middleOf(extension))
                        }
                    }
                }
            }

            // The same in every space, so they stay while the lists below move.
            Grid {
                id: essentials
                readonly property int count: essentialTiles.count
                function itemAt(i) { return essentialTiles.itemAt(i); }
                anchors { left: parent.left; right: parent.right; top: head.bottom; margins: Theme.spacingS }
                columns: Math.max(1, Math.floor((width + spacing) / (52 + spacing)))
                spacing: Theme.spacingXS + 2
                // Stays a drop target while something is being dragged.
                height: count ? implicitHeight : view.dragKeys.length ? 44 : 0
                visible: height > 0

                Repeater {
                    id: essentialTiles
                    model: ScriptModel {
                        values: view.desk.rows.essentials
                        objectProp: "key"
                    }
                    delegate: Rectangle {
                        id: tile
                        required property var modelData
                        readonly property string rowKey: modelData.key
                        readonly property var entry: view.desk.model.entries[rowKey] ?? null
                        readonly property real emphasis: Math.max(...modelData.members.map(k => view.desk.emphasis(k)))
                        readonly property bool active: emphasis > 0.5
                        readonly property bool glanced: !!view.desk.glance && modelData.members.includes(view.desk.glance.key)
                        readonly property var over: modelData.members.map(k => view.desk.glanceOver(k)).find(e => !!e) ?? null
                        readonly property bool target: view.dropRow === rowKey && view.dropContainer === "essentials"

                        width: (essentials.width - (essentials.columns - 1) * essentials.spacing) / essentials.columns
                        height: 44
                        radius: Theme.cornerRadiusM
                        opacity: view.dragKeys.includes(rowKey) ? 0.4 : 1
                        color: view.desk.selection.includes(rowKey) ? Theme.primaryContainer : emphasis > 0 ? Qt.tint(Theme.withAlpha(Theme.onSurface, 0.06 * (1 - emphasis)), Theme.withAlpha(Theme.selectedContainer, Theme.selectedContainer.a * emphasis)) : Theme.withAlpha(Theme.onSurface, 0.06)
                        border.width: active || target || glanced ? (target && view.dropPlace === "into" ? 2 : 1) : 0
                        border.color: Theme.withAlpha(Theme.primary, target ? 1 : 0.6)

                        EntryArea {
                            panel: view
                            entryKey: tile.rowKey
                            dragKeys: tile.modelData.members
                            radius: tile.radius
                        }
                        Row {
                            anchors.centerIn: parent
                            spacing: 3
                            Repeater {
                                model: tile.modelData.members.slice(0, 2)
                                delegate: EntryIcon {
                                    required property string modelData
                                    desk: view.desk
                                    entry: view.desk.model.entries[modelData] ?? null
                                    size: tile.modelData.members.length > 1 ? 16 : 22
                                }
                            }
                        }
                        // What is glanced at on top of it, like Zen shows it.
                        Rectangle {
                            visible: tile.over !== null
                            x: parent.width / 2 + 5
                            y: parent.height / 2 - 18
                            width: 18
                            height: 18
                            radius: 6
                            color: Theme.surfaceContainerHighest
                            border.width: 1
                            border.color: Theme.outlineVariant
                            EntryIcon {
                                anchors.centerIn: parent
                                desk: view.desk
                                entry: tile.over
                                size: 12
                            }
                        }
                        Rectangle {
                            visible: tile.target && view.dropPlace !== "into"
                            width: 2
                            height: parent.height
                            radius: 1
                            color: Theme.primary
                            x: view.dropPlace === "before" ? -4 : parent.width + 2
                        }
                    }
                }
            }

            // One list per space, side by side. They stay built: making the rows of another space takes
            // several frames, which would show halfway through a swipe.
            Item {
                id: lists
                anchors { left: parent.left; right: parent.right; top: essentials.bottom; bottom: foot.top; margins: 1 }
                anchors.topMargin: essentials.visible ? Theme.spacingS : 0
                clip: true

                Repeater {
                    id: pages
                    model: ScriptModel { values: view.desk.model.spaces.map(s => s.id) }
                    delegate: Loader {
                        id: page
                        required property string modelData
                        readonly property bool current: modelData === view.desk.space
                        readonly property real place: view.desk.placeOf(modelData)
                        width: lists.width
                        height: lists.height
                        x: Math.round(place * width)
                        visible: Math.abs(place) < 1
                        asynchronous: !current
                        sourceComponent: SpaceList {
                            panel: view
                            space: page.modelData
                        }
                    }
                }
            }

            Column {
                id: foot
                anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: Theme.spacingS }
                spacing: Theme.spacingS

                // Glance controls
                Rectangle {
                    visible: view.desk.glance !== null
                    width: parent.width
                    height: 40
                    radius: Theme.cornerRadiusM
                    color: Theme.secondaryContainer
                    StyledText {
                        anchors.left: parent.left
                        anchors.leftMargin: Theme.spacingM
                        anchors.right: glanceButtons.left
                        anchors.verticalCenter: parent.verticalCenter
                        elide: Text.ElideRight
                        text: "Glancing"
                        font.pixelSize: Theme.fontSizeSmall + 1
                        color: Theme.onSurface
                    }
                    Row {
                        id: glanceButtons
                        anchors.right: parent.right
                        anchors.rightMargin: Theme.spacingXS
                        anchors.verticalCenter: parent.verticalCenter
                        DActionButton { buttonSize: 32; iconSize: 18; iconName: "splitscreen_right"; tooltipText: "Split"; tooltipSide: "top"
                            onClicked: { const { key, underKey } = view.desk.glance; view.desk.endGlance(false); view.desk.split([underKey, key]); } }
                        DActionButton { buttonSize: 32; iconSize: 18; iconName: "open_in_full"; tooltipText: "Open"; tooltipSide: "top"; onClicked: view.desk.endGlance(true) }
                        DActionButton { buttonSize: 32; iconSize: 18; iconName: "close"; tooltipText: "Dismiss"; tooltipSide: "top"; onClicked: view.desk.dismissGlance() }
                    }
                }

                // Mass actions
                Rectangle {
                    visible: view.desk.selection.length > 0
                    width: parent.width
                    height: 40
                    radius: Theme.cornerRadiusM
                    color: Theme.primaryContainer
                    StyledText {
                        anchors.left: parent.left
                        anchors.leftMargin: Theme.spacingM
                        anchors.verticalCenter: parent.verticalCenter
                        text: view.desk.selection.length + " selected"
                        font.pixelSize: Theme.fontSizeSmall + 1
                        font.weight: Font.Medium
                        color: Theme.onPrimaryContainer
                    }
                    Row {
                        anchors.right: parent.right
                        anchors.rightMargin: Theme.spacingXS
                        anchors.verticalCenter: parent.verticalCenter
                        DActionButton { buttonSize: 32; iconSize: 18; iconColor: Theme.onPrimaryContainer; iconName: "splitscreen_right"; tooltipText: "Split"; tooltipSide: "top"; enabled: view.desk.selection.length > 1; onClicked: view.desk.split(view.desk.selection) }
                        DActionButton { buttonSize: 32; iconSize: 18; iconColor: Theme.onPrimaryContainer; iconName: "create_new_folder"; tooltipText: "New folder"; tooltipSide: "top"; enabled: view.desk.webReady; onClicked: view.desk.newFolder(view.desk.selection, view) }
                        DActionButton { buttonSize: 32; iconSize: 18; iconColor: Theme.onPrimaryContainer; iconName: "tab_close"; tooltipText: "Close all"; tooltipSide: "top"; onClicked: view.desk.closeKeys(view.desk.selection, false) }
                        DActionButton { buttonSize: 32; iconSize: 18; iconColor: Theme.onPrimaryContainer; iconName: "close"; tooltipText: "Clear selection"; tooltipSide: "top"; onClicked: view.desk.clearSelection() }
                    }
                }

                // Spaces
                Item {
                    width: parent.width
                    height: 32
                    Row {
                        anchors.centerIn: parent
                        spacing: Theme.spacingXS
                        Repeater {
                            model: view.desk.model.spaces
                            delegate: Rectangle {
                                id: spaceButton
                                required property var modelData
                                // Grows and lights up with the fingers during a swipe between spaces.
                                readonly property real share: view.desk.carousel.kind === "spaces" ? view.desk.carousel.closeness(modelData.id) : modelData.id === view.desk.model.space ? 1 : 0
                                readonly property bool current: share > 0.5
                                width: 32 + 12 * share
                                height: 32
                                radius: height / 2
                                color: Theme.withAlpha(Theme.selectedContainer, Theme.selectedContainer.a * share)
                                Behavior on width {
                                    enabled: !view.desk.sliding
                                    NumberAnimation { duration: Theme.shortDuration; easing.type: Easing.OutCubic }
                                }
                                SpaceIcon {
                                    anchors.centerIn: parent
                                    icon: spaceButton.modelData.locked ? "zen:lock" : spaceButton.modelData.icon
                                    size: 16
                                    current: spaceButton.current
                                }
                                StateLayer {
                                    stateColor: Theme.onSurface
                                    tooltipText: spaceButton.modelData.name
                                    tooltipSide: "top"
                                    onClicked: view.desk.setSpace(spaceButton.modelData.id)
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    acceptedButtons: Qt.RightButton
                                    onClicked: mouse => {
                                        const at = mapToItem(null, mouse.x, mouse.y);
                                        view.openMenu(view.spaceMenu(spaceButton.modelData.id), at.x, at.y);
                                    }
                                }
                            }
                        }
                    }
                    DActionButton {
                        anchors.right: parent.right
                        buttonSize: 32
                        iconSize: 18
                        iconName: "add"
                        tooltipText: "New space"
                        tooltipSide: "top"
                        enabled: view.desk.webReady
                        onClicked: view.desk.newSpace()
                    }
                    WheelHandler {
                        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                        onWheel: event => {
                            if (wheelPause.running)
                                return;
                            wheelPause.start();
                            view.desk.stepSpace(event.angleDelta.y < 0 || event.angleDelta.x < 0 ? 1 : -1);
                        }
                    }
                    Timer {
                        id: wheelPause
                        interval: 250
                    }
                }
            }

            // What is being dragged
            Rectangle {
                visible: view.dragKeys.length > 0
                x: Math.min(view.dragPoint.x + 10, surface.width - width - 4)
                y: view.dragPoint.y + 8
                width: Math.min(200, ghost.implicitWidth + 24)
                height: 32
                radius: Theme.cornerRadiusM
                color: Theme.surfaceContainerHighest
                border.width: 1
                border.color: Theme.outlineVariant
                Row {
                    id: ghost
                    anchors.left: parent.left
                    anchors.leftMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 8
                    EntryIcon {
                        visible: !ghostFolder.visible
                        desk: view.desk
                        entry: view.desk.model.entries[view.dragKeys[0] ?? ""] ?? null
                        size: 16
                    }
                    DIcon {
                        id: ghostFolder
                        visible: view.dragKeys[0]?.[0] === "f"
                        name: "folder"
                        size: 16
                        color: Theme.primary
                    }
                    StyledText {
                        width: Math.min(implicitWidth, 150)
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                        font.pixelSize: Theme.fontSizeSmall
                        text: view.dragKeys.length > 1 ? view.dragKeys.length + " tabs" : view.desk.model.entries[view.dragKeys[0] ?? ""]?.title ?? view.desk.model.folders[(view.dragKeys[0] ?? "").slice(2)]?.name ?? ""
                    }
                }
            }
        }
    }
}
