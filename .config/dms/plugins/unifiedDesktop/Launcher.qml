import QtQuick
import Quickshell
import qs.Services
import "Model.js" as Model

// Adds sites to the launcher, next to applications and files: what Zen's URL bar would suggest,
// open tabs, spaces, and an address from the clipboard.
Item {
    id: root

    property var pluginService: null
    property string trigger: ""
    readonly property var desk: PluginService.globalVars["unifiedDesktop"]?.daemon ?? null
    // Read by Dux when it sorts the sections: applications have 2, their settings 2.35.
    property real sectionPriority: 2.1

    signal itemsChanged

    function iconFor(entry) {
        if (entry.kind !== "app")
            return desk.icons[entry.icon] ? "image:" + desk.icons[entry.icon] : "material:public";
        return (DesktopEntries.byId(entry.desktopId) ?? DesktopEntries.heuristicLookup(entry.appId))?.icon || "material:deployed_code";
    }

    // The launcher wraps long names over the next rows.
    function shorten(title) {
        return title.length > 52 ? title.slice(0, 51).trim() + "…" : title;
    }

    function getItems(query) {
        const text = (query || "").trim();
        if (!desk)
            return [];
        if (!text) {
            sectionPriority = 0.5;
            if (!desk.copiedLink)
                return [];
            return [{ id: "unified:copied", name: shorten(desk.copiedLink), comment: "Open copied link", icon: "material:content_paste_go", action: "open", value: desk.copiedLink }];
        }
        desk.suggest(text);
        const isUrl = Model.looksLikeUrl(text);
        const names = DesktopEntries.applications.values.map(app => app.name);
        sectionPriority = !isUrl && Model.startsWord(names, text) ? 2.1 : 0.5;

        const zen = desk.suggestions.text === text ? desk.suggestions.items : [];
        return Model.launcherItems(text, isUrl, zen, desk.model, desk.activeKey, desk.space).map(item => {
            switch (item.action) {
            case "open":
                return Object.assign(item, { name: shorten(item.name), icon: item.id === "open" ? "material:public" : iconFor(item), typed: text });
            case "search":
                return Object.assign(item, { comment: item.comment || "Search with " + (desk.web?.engine || "the web"), icon: item.past ? "material:history" : item.id === "search" ? "material:travel_explore" : "material:search" });
            case "activate":
                return Object.assign(item, { name: shorten(item.name), icon: iconFor(desk.model.entries[item.value]) });
            default:
                return Object.assign(item, { icon: "material:workspaces" });
            }
        }).map(item => Object.assign(item, { id: "unified:" + item.id }));
    }

    function executeItem(item) {
        switch (item?.action) {
        case "open":
            desk.open(item.value, { typed: item.typed });
            break;
        case "search":
            desk.search(item.value);
            break;
        case "activate":
            desk.activate(item.value);
            break;
        case "space":
            desk.setSpace(item.value);
            break;
        }
    }

    function getContextMenuActions(item) {
        if (item?.action === "open" || item?.action === "search")
            return [
                { icon: "tab", text: "Open in background", closeLauncher: true, action: () => desk.openWith(item.action, item.value, { background: true }) },
                { icon: "preview", text: "Open in Glance", closeLauncher: true, action: () => desk.openWith(item.action, item.value, { glance: true }) }
            ];
        if (item?.action === "activate" && desk.activeKey)
            return [
                { icon: "splitscreen_right", text: "Split with current tab", closeLauncher: true, action: () => desk.split([desk.activeKey, item.value]) },
                { icon: "preview", text: "Glance", closeLauncher: true, action: () => desk.peek(item.value) }
            ];
        return [];
    }
}
