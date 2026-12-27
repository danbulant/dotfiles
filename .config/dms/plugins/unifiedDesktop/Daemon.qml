import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import qs.Common
import qs.Services
import qs.Modules.Plugins
import "Model.js" as Model

// Holds the state of the unified desktop and performs every action on it.
//
// Zen owns the tabs and Hyprland owns the windows; this only remembers what neither can know:
// where applications sit between tabs, which are pinned, and which site shares a workspace with
// which window. All sites live in one Zen window ("the host"), which moves to the workspace that
// needs it. Gecko stops rendering it while that workspace is hidden.
PluginComponent {
    id: root

    readonly property string stateId: "unifiedDesktop"
    // Not pluginData, which only follows changes that also make Dux load the plugin again; see Settings.
    readonly property var settings: SettingsData.pluginSettings[stateId] ?? {}
    readonly property string browser: settings.browser || "zen-beta"
    readonly property int idleMinutes: { // 0 for never
        const minutes = Number(settings.idleMinutes ?? 20);
        return settings.unloadIdle ?? minutes > 0 ? minutes || 20 : 0;
    }
    readonly property bool hoverReveal: settings.hoverReveal ?? true
    readonly property bool topBar: settings.topBar ?? true
    readonly property int addressWidth: Number(settings.addressWidth) || 480
    readonly property int sidebarWidth: Number(settings.sidebarWidth) || 264
    readonly property int swipeDistance: Number(settings.swipeDistance) || 300 // pixels of finger movement from one tab to the next
    readonly property bool slides: settings.slides ?? true

    property var web: null
    property var icons: ({})
    property var extensions: []
    property var pages: ({}) // tab id -> picture of the page, for the carousel
    property var suggestions: ({ text: "", items: [] }) // what Zen's URL bar would list for a text
    property string copiedUrl: ""
    readonly property string copiedLink: copiedUrl === activeEntry?.url ? "" : copiedUrl // offered by the launcher
    // The launcher keeps what it shows for an empty search.
    onCopiedLinkChanged: AppSearchService.invalidateLauncherCache()
    property var windows: []
    property string activeAddress: ""
    property string host: ""
    property string space: ""
    property var layout: ({})
    property bool shown: true
    property bool ready: false

    property var model: Model.build(null, [], "", {}, "")
    property var rows: Model.layoutRows(model)
    property var rowsOf: ({}) // by space; rows are those of the current one
    property var selection: []
    property string selectionAnchor: ""
    // fresh: opened only for this glance, so dismissing it closes the site again.
    property var glance: null // {key, address, from, under, underKey, previous, since, fresh}
    property string lookingFor: ""

    property var _mru: []
    property var _lastKey: ({})
    property var _urgent: ({})
    property var _queue: []
    property bool _awaitSpace: false
    property var _lastOn: ({}) // monitor name -> window last focused there
    property var _ownMoves: ({})
    property real _holdOrder: 0
    property bool _windowsMoved: false
    property bool _windowClosed: false
    property bool _focusLost: false
    property bool _firstRead: true
    property var _pendingSplit: null
    property var _spots: ({}) // where windows sit when they share a workspace, see framesOf
    property var _onWindows: []
    property var _newFolder: null // {id, apps, panel}: just made, to be filled and named once Zen lists it
    property var _waking: ({}) // saved applications that have been started and have no window yet
    property real _closedAt: 0

    readonly property bool connected: socket.connected
    readonly property bool webReady: !!web?.ready
    readonly property string selectedTab: web?.selected ?? ""
    readonly property bool hostActive: host !== "" && activeAddress === host
    readonly property string activeKey: hostActive ? (selectedTab ? "w:" + selectedTab : "") : (model.keyOfAddress[activeAddress] ?? "")
    readonly property var activeEntry: model.entries[activeKey] ?? null

    // --- Persistence -------------------------------------------------------------------------

    onPluginServiceChanged: restore()
    Component.onCompleted: restore()
    Component.onDestruction: {
        PluginService.setGlobalVar(stateId, "daemon", null);
        if (!SettingsData.getPluginSetting(stateId, "enabled", false))
            switchDesktop(false);
    }

    // The flag file is what Hyprland's bindings and Zen go by. It follows the plugin, so that turning
    // that off in Dux turns off all of it. The unified-desktop command has changed it already.
    function switchDesktop(on) {
        const change = on ? '[ -e "$1" ] || { mkdir -p "$(dirname "$1")" && touch "$1" && hyprctl reload; }' : '[ ! -e "$1" ] || { rm "$1" && hyprctl reload; }';
        const state = Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state";
        Quickshell.execDetached(["sh", "-c", change, "sh", state + "/unified-desktop/enabled"]);
    }

    function restore() {
        if (ready || !pluginService)
            return;
        const session = Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE") ?? "";
        const stored = Object.assign({ order: {}, apps: {}, asleep: {}, pins: {}, attach: {}, spaces: [], closed: [], session: session }, pluginService.loadPluginState(stateId, "layout", {}));
        layout = Object.assign(stored.session === session ? stored : Model.putToSleep(stored, Date.now().toString(36)), { session: session });
        space = pluginService.loadPluginState(stateId, "space", "");
        shown = pluginService.loadPluginState(stateId, "shown", true);
        ready = true;
        // Without this Dux would put the launcher part behind its default "!" trigger.
        if (pluginService.loadPluginData(stateId, "noTrigger", null) === null)
            pluginService.savePluginData(stateId, "noTrigger", true);
        PluginService.setGlobalVar(stateId, "daemon", root);
        switchDesktop(true);
        refreshWindows.start();
    }

    function setLayout(changes) {
        layout = Object.assign({}, layout, changes);
        save();
        rebuild();
    }

    // Logging out closes every window before it ends the shell. Waiting after a window has closed
    // keeps those applications saved.
    function save() {
        saveTimer.interval = Date.now() - _closedAt < 10000 ? 10000 : 700;
        saveTimer.restart();
    }

    Timer {
        id: saveTimer
        interval: 700
        onTriggered: {
            root.pluginService.savePluginState(root.stateId, "layout", root.layout);
            root.pluginService.savePluginState(root.stateId, "space", root.space);
        }
    }

    onSpaceChanged: if (ready) save()

    function setShown(on) {
        shown = on;
        pluginService.savePluginState(stateId, "shown", on);
    }

    // --- Model -------------------------------------------------------------------------------

    function rebuild() {
        // Until the host is identified, the oldest Zen window stands in for it.
        const browserWindow = host || (webReady ? windows.find(w => isBrowser(w.appId))?.address ?? "" : "");
        model = Model.build(web, windows, browserWindow, layout, space);
        for (const id in _waking)
            if (model.entries["s:" + id])
                model.entries["s:" + id].busy = true;
        if (space !== model.space)
            space = model.space;
        rowsOf = model.spaces.reduce((all, s) => Object.assign(all, { [s.id]: Model.layoutRows(Object.assign({}, model, { space: s.id })) }), {});
        if (selection.length)
            selection = selection.filter(key => model.entries[key]);
        // Zen needs a moment to report a move; until then keep the order the user just made.
        if (Date.now() >= _holdOrder && webReady)
            settleTimer.restart();
    }

    Timer {
        id: settleTimer
        interval: 800
        onTriggered: {
            if (!root.webReady || Date.now() < root._holdOrder)
                return;
            // Windows opened before Zen reported its spaces join the one they are listed in.
            const apps = Object.assign({}, root.layout.apps);
            for (const address in apps)
                apps[address] = Object.assign({}, apps[address], { space: root.model.spaceOf["a:" + address] ?? apps[address].space });
            const next = Object.assign({}, root.layout, { order: root.model.order, spaces: root.model.spaces, apps: apps });
            if (JSON.stringify(next) === JSON.stringify(root.layout))
                return;
            root.layout = next;
            root.save();
        }
    }

    // --- Compositor --------------------------------------------------------------------------

    Timer {
        id: refreshWindows
        interval: 30
        onTriggered: clientsQuery.running ? refreshWindows.restart() : clientsQuery.running = true
    }

    Process {
        id: clientsQuery
        command: ["hyprctl", "clients", "-j"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    root.acceptWindows(JSON.parse(text));
                } catch (e) {
                    console.warn("unifiedDesktop: cannot read windows:", e);
                }
            }
        }
    }

    function acceptWindows(clients) {
        windows = clients.filter(c => c.mapped && !Paths.isDmsAppId(c.class)).map(c => ({
            address: c.address,
            pid: c.pid,
            appId: c.class || c.initialClass || "",
            title: c.title,
            x: c.at[0],
            y: c.at[1],
            width: c.size[0],
            height: c.size[1],
            monitor: c.monitor,
            fullscreen: c.fullscreen === 2,
            everywhere: c.pinned,
            workspace: c.workspace.id > 0 ? String(c.workspace.id) : c.workspace.name,
            special: c.workspace.name.startsWith("special"), // these have no number
            floating: c.floating,
            recent: c.focusHistoryID,
            urgent: !!_urgent[c.address]
        })).sort((a, b) => parseInt(a.address, 16) - parseInt(b.address, 16));
        if (_firstRead)
            activeAddress = clients.find(c => c.focusHistoryID === 0)?.address ?? "";
        _firstRead = false;
        if (_focusLost && !windowAt(activeAddress)?.special && windowAt(activeAddress)?.workspace !== String(Hyprland.focusedWorkspace?.id))
            activeAddress = "";
        _focusLost = false;
        const alive = {};
        windows.forEach(w => alive[w.address] = true);
        // The model is still the one from before. A pin removed with its window has been remembered as such.
        const gone = Object.keys(layout.apps).filter(a => !alive[a] && model.keyOfAddress[a] && !isBrowser(layout.apps[a].appId) && !layout.closed.some(r => r.pin?.address === a))
            .map(a => Model.closing(model, layout, fullOrder(), model.keyOfAddress[a], Date.now()));
        if (host && !alive[host])
            host = "";
        // A query already under way can still show the window where it was.
        if (glance && (!alive[glance.address] || (!windowAt(glance.address).special && Date.now() - glance.since > 1000)))
            glance = null;

        // Started from their saved entry: they take its place.
        for (const w of windows.filter(w => !w.floating && w.address !== host && !layout.apps?.[w.address])) {
            const id = Model.likeliest(layout.asleep, Object.keys(_waking), w);
            if (id)
                wakeAs(id, w.address);
        }
        // Windows belong to the space they were opened in.
        const apps = {};
        windows.forEach(w => apps[w.address] = layout.apps?.[w.address] ?? { space: model.space });
        const attach = {};
        for (const id in layout.attach ?? {})
            if ((alive[layout.attach[id]] || layout.asleep[layout.attach[id].slice(2)]) && (!webReady || web.tabs[id]))
                attach[id] = layout.attach[id];
        if (_windowsMoved)
            followMoves(attach);
        _windowsMoved = false;
        setLayout({ apps: apps, attach: attach, closed: gone.length ? Model.remember(layout.closed, gone) : layout.closed, pins: Model.adoptPins(layout.pins ?? {}, windows.filter(w => w.address !== host), layout.apps ?? {}) });
        findHost();
        rememberSpots();
        if (windows.some(w => w.address !== host && !apps[w.address].launch))
            describeSoon.restart();
        const waiting = _onWindows;
        _onWindows = [];
        waiting.forEach(callback => callback());
        if (_pendingSplit)
            finishPendingSplit();
        if (_windowClosed) {
            _windowClosed = false;
            fallBackIfEmpty();
        }
    }

    // --- Saved applications ------------------------------------------------------------------
    //
    // For every window the layout has what starts it again. In a new session these are entries that
    // are not running, in the space and place the window had.

    Timer {
        id: describeSoon
        interval: 1500 // a terminal needs a moment to start its shell
        onTriggered: root.describe()
    }

    // Nothing tells when a terminal changes its folder.
    Timer {
        interval: 60000
        repeat: true
        running: root.ready && root.windows.length > 0
        onTriggered: root.describe()
    }

    function describe() {
        const pids = windows.filter(w => w.address !== host && w.pid > 0).map(w => String(w.pid));
        if (!pids.length || describeQuery.running)
            return;
        describeQuery.command = ["sh", Paths.strip(Qt.resolvedUrl("describe.sh"))].concat(pids.filter((p, i) => pids.indexOf(p) === i));
        describeQuery.running = true;
    }

    Process {
        id: describeQuery
        stdout: StdioCollector {
            onStreamFinished: root.keepLaunches(Model.parseLaunches(text))
        }
    }

    function keepLaunches(launches) {
        const before = JSON.stringify(layout);
        for (const w of windows) {
            const launch = launches[w.pid];
            const known = layout.apps[w.address];
            if (!launch || !known || w.address === host)
                continue;
            if (!known.launch && model.keyOfAddress[w.address]?.[0] === "a")
                recognise(w, launch);
            const partners = w.floating || w.special ? [] : windows.filter(o => !o.floating && o.address !== host && o.workspace === w.workspace);
            const app = Object.assign({}, layout.apps[w.address], { title: w.title, name: w.appId, appId: w.appId, launch: launch, group: partners.length > 1 ? w.workspace : "" });
            layout = Object.assign({}, layout, { apps: Object.assign({}, layout.apps, { [w.address]: app }) });
        }
        if (JSON.stringify(layout) === before)
            return;
        save();
        rebuild();
    }

    // An application that came back by itself, or was started in the usual way, is the saved one. A
    // new terminal is a new terminal, unless it shows the same tmux session.
    function recognise(w, launch) {
        const restoring = _startedAt + 60000 > Date.now() || !!Model.likeliest(layout.asleep, Object.keys(_waking), w) || windows.some(o => o.pid === w.pid && o.address !== w.address);
        const id = Model.likeliest(layout.asleep, Object.keys(layout.asleep).filter(id => {
            const saved = layout.asleep[id];
            if (!restoring && saved.space !== layout.apps[w.address].space)
                return false;
            return launch.terminal ? !!launch.session && launch.session === saved.launch.session && launch.created === saved.launch.created
                : !saved.launch.terminal && JSON.stringify(saved.launch.args) === JSON.stringify(launch.args);
        }), w);
        if (id)
            wakeAs(id, w.address);
    }
    readonly property real _startedAt: Date.now()

    function wakeAs(id, address) {
        layout = Model.wake(layout, id, address);
        const waking = Object.assign({}, _waking);
        delete waking[id];
        _waking = waking;
        if (_pendingSplit)
            _pendingSplit.keys = _pendingSplit.keys.map(k => k === "s:" + id ? "a:" + address : k);
    }

    Timer {
        id: wakeTimer
        interval: 20000
        onTriggered: {
            root._waking = {};
            root.rebuild();
        }
    }

    // The user moved a window by hand: sharing a workspace with the host means a split.
    function followMoves(attach) {
        const hostWindow = windowAt(host);
        if (!hostWindow || !selectedTab || hostWindow.special)
            return;
        const beside = windows.filter(w => !w.floating && w.address !== host && w.workspace === hostWindow.workspace);
        const partner = attachedTo(selectedTab, attach);
        if (beside.length && !beside.some(w => w.address === partner))
            attach[selectedTab] = beside[0].address;
        else if (!beside.length && partner)
            splitTabs(selectedTab).forEach(id => delete attach[id]);
    }

    // What was used before something that is gone now, in this space and without taking it from
    // another monitor.
    function previousKey(gone) {
        return _mru.find(k => k !== gone && model.entries[k] && !model.entries[k].unloaded && (model.spaceOf[k] ?? space) === space && reachable(k)) ?? "";
    }

    // Leaves an empty workspace behind a closed window for whatever was used before it.
    function fallBackIfEmpty() {
        const here = Hyprland.focusedWorkspace;
        if (!here || windows.some(w => w.workspace === String(here.id) && !w.everywhere))
            return;
        const key = previousKey("") || (host && webReady && selectedTab && !visibleElsewhere(host) ? "w:" + selectedTab : "");
        if (key)
            activate(key);
    }

    // Closing the current site leaves Zen on its neighbour. Goes on to what was used before instead,
    // which may be an application.
    function leaveClosed(before) {
        const was = before?.selected;
        if (!hostActive || glance || !before?.ready || !was || was === selectedTab || (web.tabs[was] && !web.tabs[was].unloaded))
            return;
        if (before.tabs[was]?.unloaded || before.activeSpace !== web.activeSpace)
            return;
        const key = previousKey("w:" + was);
        if (!key || key === "w:" + selectedTab)
            return;
        activate(key, "", "", true);
    }

    Connections {
        target: Hyprland
        function onRawEvent(event) {
            const data = event.data;
            switch (event.name) {
            case "activewindowv2":
                // A focused panel or launcher also reports "no window"; the entry stays current then.
                if (!data || data === ",") {
                    root._focusLost = true;
                    refreshWindows.restart();
                    break;
                }
                root.activeAddress = "0x" + data;
                root._lastOn[Hyprland.focusedMonitor?.name] = root.activeAddress;
                if (root._urgent[root.activeAddress]) {
                    delete root._urgent[root.activeAddress];
                    refreshWindows.restart();
                }
                break;
            case "windowtitlev2": {
                // Terminals animate their titles, so this must stay free of queries.
                const address = "0x" + data.slice(0, data.indexOf(","));
                const title = data.slice(data.indexOf(",") + 1);
                const at = root.windows.findIndex(w => w.address === address);
                if (at < 0)
                    break;
                if (root.lookingFor && title.includes(root.lookingFor)) {
                    root.adoptHost(address);
                    break;
                }
                root.windows[at] = Object.assign({}, root.windows[at], { title: title });
                titleTimer.start();
                break;
            }
            case "custom":
                if (data.startsWith("unified:"))
                    carousel.handle(data.slice(8).split(" "));
                break;
            case "activespecial":
                if (data[0] === ",")
                    carousel.barsClosed();
                // The compositor puts a glance away by itself after a swipe down.
                if (root.glance && data[0] === "," && Date.now() - root.glance.since > 300)
                    root.dismissGlance();
                break;
            case "urgent":
                root._urgent["0x" + data] = true;
                refreshWindows.restart();
                break;
            case "movewindowv2": {
                const moved = "0x" + data.split(",")[0];
                if (!(root._ownMoves[moved] > Date.now()))
                    root._windowsMoved = true;
                refreshWindows.restart();
                break;
            }
            case "closewindow":
                root._windowClosed = true;
                root._closedAt = Date.now();
                refreshWindows.restart();
                break;
            case "monitorremovedv2":
                // The window used there keeps the focus, but on a workspace that is not shown anywhere.
                root._onWindows.push(() => {
                    const at = root.windowAt(root.activeAddress);
                    if (at && !at.special && !Hyprland.workspaces.values.some(w => String(w.id) === at.workspace && w.active))
                        root.activate(root.activeKey);
                });
                refreshWindows.restart();
                break;
            case "openwindow":
            case "changefloatingmode":
            case "togglegroup":
            case "fullscreen":
            case "configreloaded":
                motionQuery.running = true;
                refreshWindows.restart();
                break;
            }
        }
    }

    Timer {
        id: titleTimer
        interval: 150
        onTriggered: root.rebuild()
    }

    function windowAt(address) {
        return windows.find(w => w.address === address) ?? null;
    }

    function dispatch(call) {
        Hyprland.dispatch("hl.dsp." + call);
    }

    function focusWindow(address) {
        dispatch(`focus({ window = "address:${address}" })`);
    }

    // Numbers a workspace itself, because where "empty" leads is only known a query later.
    function freeWorkspace() {
        const used = Hyprland.workspaces.values.map(w => String(w.id)).concat(windows.map(w => w.workspace));
        for (let i = 1; ; i++)
            if (!used.includes(String(i)))
                return String(i);
    }

    // Focuses a window, on the monitor the user picked it from. Without one (keys, launcher) it stays
    // on the monitor that is showing it already and otherwise comes to the focused one.
    function showWindow(address, monitor) {
        const at = windowAt(address)?.workspace;
        const workspace = Hyprland.workspaces.values.find(w => String(w.id) === at);
        const target = monitor || (workspace?.active ? "" : here);
        if (target && at && !windowAt(address).special && Hyprland.monitors.values.length > 1 && workspace?.monitor?.name !== target)
            dispatch(`workspace.move({ workspace = "${at}", monitor = "${target}" })`);
        focusWindow(address);
    }

    // The monitor that keys and swipes are for. A slide sticks to the one it began on: raising its
    // panel gives the focus back to wherever the pointer is.
    readonly property string here: (carousel.running ? carousel.screen?.name : Hyprland.focusedMonitor?.name) ?? ""

    // On another monitor than this. A window is in one place, so what is there is not for this one.
    function visibleElsewhere(address) {
        const at = windowAt(address)?.workspace;
        return Hyprland.workspaces.values.some(w => String(w.id) === at && w.active && w.monitor?.name !== here);
    }

    // What this monitor can go through without taking anything from another one, or going there.
    function reachable(key) {
        const group = model.groupOf[key] ?? [key];
        return group.includes(activeKey) || !group.some(k => visibleElsewhere(k[0] === "w" ? host : model.addressOf[k]));
    }

    // The entry a monitor shows: the active one, or the last one used there.
    function keyOn(monitor) {
        if (!monitor || monitor.focused || Hyprland.monitors.values.length < 2)
            return activeKey;
        const here = windows.filter(w => w.workspace === String(monitor.activeWorkspace?.id));
        const top = here.find(w => w.address === _lastOn[monitor.name]) ?? here[0];
        return !top ? "" : top.address === host ? (selectedTab ? "w:" + selectedTab : "") : model.keyOfAddress[top.address] ?? "";
    }

    function moveWindow(address, workspace, follow) {
        if (workspace === "empty")
            workspace = freeWorkspace();
        _ownMoves[address] = Date.now() + 600;
        dispatch(`window.move({ window = "address:${address}", workspace = "${workspace}", follow = ${!!follow} })`);
        const at = windows.findIndex(w => w.address === address);
        if (at >= 0)
            windows[at] = Object.assign({}, windows[at], { workspace: String(workspace), special: String(workspace).startsWith("special") });
    }

    // --- Zen ---------------------------------------------------------------------------------

    Socket {
        id: socket
        path: Quickshell.env("XDG_RUNTIME_DIR") + "/unified-desktop/zen.sock"
        parser: SplitParser {
            onRead: line => {
                try {
                    root.receive(JSON.parse(line));
                } catch (e) {
                    console.warn("unifiedDesktop: bad message from Zen:", e);
                }
            }
        }
        onConnectionStateChanged: {
            if (connected) {
                root.send("config", { idleMinutes: root.idleMinutes });
                return;
            }
            root.web = null;
            root.host = "";
            root.pages = {};
            root.rebuild();
        }
    }

    Timer {
        interval: 1000
        repeat: true
        running: root.ready && !socket.connected && (root._queue.length > 0 || root.windows.some(w => /^zen/i.test(w.appId)))
        onTriggered: socket.connected = true
    }

    onIdleMinutesChanged: send("config", { idleMinutes: idleMinutes })

    function send(cmd, args) {
        if (!socket.connected)
            return false;
        socket.write(JSON.stringify(Object.assign({ cmd: cmd }, args)) + "\n");
        socket.flush();
        return true;
    }

    // Commands given while Zen is closed start it and run once its window is known.
    function sendOrStart(cmd, args) {
        if (webReady && host) {
            send(cmd, args);
            return true;
        }
        _queue = _queue.concat([{ cmd: cmd, args: args }]);
        if (!connected)
            startBrowser();
        return false;
    }

    // Through its desktop entry Zen gets a systemd scope of its own, so a shell restart leaves it running.
    function startBrowser() {
        const app = DesktopEntries.byId(browser);
        if (app)
            SessionService.launchDesktopEntry(app);
        else
            Quickshell.execDetached([browser]);
    }

    function receive(message) {
        switch (message.type) {
        case "icon":
            icons = Object.assign({}, icons, { [message.id]: message.path });
            break;
        case "state": {
            const before = web;
            web = message.state;
            const sites = before?.ready && webReady ? Model.followSites(model, layout, before, web, Date.now()) : null;
            if (sites) {
                layout = Object.assign({}, layout, { closed: sites.closed, order: sites.order });
                save();
            }
            if (webReady && hostActive && before?.ready && before.activeSpace !== web.activeSpace && web.activeSpace !== space)
                space = web.activeSpace;
            rebuild();
            findHost();
            if (webReady && host && before?.selected !== web.selected) {
                if (selectedTab)
                    followSelected(before);
                placeHost();
                leaveClosed(before);
            }
            if (_awaitSpace && before && before.activeSpace !== web.activeSpace) {
                _awaitSpace = false;
                setSpace(web.activeSpace);
            }
            if (sites?.back.length)
                goBackTo(sites.back[sites.back.length - 1]);
            break;
        }
        case "page": {
            const next = Object.assign({}, pages);
            message.ids.forEach(id => next[id] = message.path);
            pages = next;
            break;
        }
        case "shown":
            carousel.shown(message.token);
            break;
        case "reopenApp": // closed after the last site
            reopenApp();
            break;
        case "extensions":
            extensions = message.items;
            break;
        case "link": // from another application, or opened on purpose in what Zen calls Little Zen
            openLink(message.link);
            break;
        case "glancing":
            if (glance?.fresh && !glance.key)
                glance = Object.assign({}, glance, { key: "w:" + message.id });
            break;
        case "launcher":
            openPalette();
            break;
        case "expand":
            if (glance)
                endGlance(true);
            break;
        case "toggleSidebar": // Zen's own key for its sidebar
            toggleSidebar();
            break;
        case "folder":
            _newFolder = Object.assign({ id: message.id }, _folderRequests[message.token]);
            delete _folderRequests[message.token];
            break;
        case "rename": { // chosen in a menu of Zen
            if (!shown)
                setShown(true);
            const panel = sidebars.instances.find(s => s.screen.name === here);
            if (message.key[0] === "f") // may be a new one
                _newFolder = { id: message.key.slice(2), apps: [], panel: panel };
            else if (panel)
                panel.renaming = message.key;
            break;
        }
        case "suggestions":
            suggestions = message;
            PluginService.requestLauncherUpdate(stateId);
            break;
        case "error":
            console.warn("unifiedDesktop: Zen:", message.message);
            break;
        }
    }

    // Zen cannot tell its compositor address, so it shows a one-off title to be recognised by.
    function findHost() {
        if (!webReady || host || identifyTimer.running)
            return;
        lookingFor = "unified-" + Math.random().toString(36).slice(2);
        send("identify", { token: lookingFor });
        identifyTimer.start();
    }

    Timer {
        id: identifyTimer
        interval: 1500
        onTriggered: {
            root.lookingFor = "";
            root.findHost();
        }
    }

    function adoptHost(address) {
        lookingFor = "";
        host = address;
        rebuild();
        placeHost();
        const queued = _queue;
        _queue = [];
        queued.forEach(q => send(q.cmd, q.args));
        if (queued.length)
            focusWindow(host);
        reportVisible();
    }

    function splitTabs(id) {
        const split = web?.tabs[id]?.split;
        return split ? Object.keys(web.tabs).filter(t => web.tabs[t].split === split) : [id];
    }

    function attachedTo(id, attach) {
        const from = attach ?? layout.attach ?? {};
        return splitTabs(id).map(t => from[t]).find(a => !!a) ?? "";
    }

    // Moves the Zen window beside the application its tab is split with, or to its own workspace.
    function placeHost(id) {
        const hostWindow = windowAt(host);
        const tab = id ?? selectedTab;
        if (!hostWindow || glance?.address === host)
            return;
        const partner = windowAt(tab ? attachedTo(tab) : "");
        if (partner) {
            if (partner.workspace !== hostWindow.workspace)
                moveWindow(host, partner.workspace, hostActive);
        } else if (windows.some(w => !w.floating && w.address !== host && w.workspace === hostWindow.workspace)) {
            moveWindow(host, "empty", hostActive);
        }
    }

    readonly property bool hostVisible: {
        const at = windows.find(w => w.address === host);
        return !!at && (at.special ? glance !== null : Hyprland.workspaces.values.some(w => w.active && String(w.id) === at.workspace));
    }
    onHostVisibleChanged: reportVisible()

    function reportVisible() {
        if (host)
            send("visible", { on: hostVisible });
    }

    // --- Activation --------------------------------------------------------------------------

    onActiveKeyChanged: Qt.callLater(noteActive)

    function noteActive() {
        const key = activeKey;
        usedTimer.restart();
        if (!key)
            return;
        const home = model.spaceOf[key];
        if (home && home !== space && !glance) {
            space = home;
            rebuild();
        }
    }

    // Zen shows its last site for a moment before the one that was asked for, or that follows a
    // closed one. Only what stays has been used.
    Timer {
        id: usedTimer
        interval: 350
        onTriggered: {
            const key = root.activeKey;
            if (!key || root.glance)
                return;
            root._mru = [key].concat(root._mru.filter(k => k !== key)).slice(0, 60);
            root._lastKey[root.model.spaceOf[key] ?? root.space] = key;
        }
    }

    // monitor: name of the monitor whose sidebar was clicked, if any.
    // token: set by the carousel, which is covering the windows and wants to know when Zen is done.
    function activate(key, monitor, token, still) {
        const entry = model.entries[key];
        if (!entry)
            return;
        if (!token && !still && canSlideTo(key, monitor) && carousel.slideTo("tabs", stopOf(key)))
            return;
        if (glance && glance.key !== key)
            endGlance(false);
        const home = model.spaceOf[key];
        if (home && home !== space) {
            space = home;
            rebuild();
        }
        if (entry.kind === "web") {
            send("activate", { id: entry.id, report: token });
            placeHost(entry.id);
            showWindow(host, monitor);
            return;
        }
        if (!entry.address) {
            // What it was split with comes along.
            if (entry.asleep && model.groupOf[key])
                split(model.groupOf[key]);
            else
                launch(entry);
            return;
        }
        // The site split with this window may not be the one Zen is showing.
        const site = (model.groupOf[key] ?? []).find(k => k[0] === "w" && attachedTo(k.slice(2)));
        if (site && host) {
            if (!splitTabs(site.slice(2)).includes(selectedTab))
                send("activate", { id: site.slice(2) });
            placeHost(site.slice(2));
        }
        showWindow(entry.address, monitor);
    }

    function launch(entry) {
        const app = DesktopEntries.byId(entry.desktopId) ?? DesktopEntries.heuristicLookup(entry.appId);
        if (entry.asleep) {
            const id = entry.key.slice(2);
            if (_waking[id])
                return;
            const plan = Model.launchPlan(entry.launch, app ? Array.from(app.command) : null);
            if (!plan) {
                ToastService.showError("Cannot start " + entry.name);
                return;
            }
            _waking = Object.assign({}, _waking, { [id]: true });
            wakeTimer.restart();
            rebuild();
            const command = ["sh", Paths.strip(Qt.resolvedUrl("resume.sh")), plan.folder || app?.workingDirectory || "", entry.launch?.session ?? "", entry.launch?.created ?? ""].concat(plan.command);
            SessionService.launchDesktopEntry({ id: app?.id ?? entry.appId, command: command, workingDirectory: "", runInTerminal: !!app?.runInTerminal });
            return;
        }
        if (app)
            SessionService.launchDesktopEntry(app);
        else
            ToastService.showError("Cannot start " + entry.name);
    }

    function activateNth(n) {
        const key = n === 9 ? rows.keys[rows.keys.length - 1] : rows.keys[n - 1];
        if (key)
            activate(key);
    }

    // The member of a split, or the entry itself, that can be gone to without starting anything.
    function awake(key) {
        return [key].concat(model.groupOf[key] ?? []).find(k => k[0] === "w" || model.addressOf[k]) ?? "";
    }

    // Walks the sidebar like Ctrl+Tab in Zen. Applications that are not running are passed over.
    function step(direction) {
        const keys = rows.keys.map(k => awake(k)).filter(k => k && reachable(k));
        if (!keys.length)
            return;
        const from = carousel.kind === "tabs" ? carousel.heading : activeKey;
        const group = model.groupOf[from] ?? [from];
        const at = keys.findIndex(k => group.includes(k));
        activate(keys[at < 0 ? 0 : (at + direction + keys.length) % keys.length]);
    }

    // Goes to an empty workspace with nothing selected, and back.
    function showDesktop() {
        if (glance)
            dismissGlance();
        clearSelection();
        const at = Hyprland.focusedWorkspace;
        if (at && !windows.some(w => w.workspace === String(at.id) && !w.everywhere)) {
            const key = previousKey("");
            if (key)
                activate(key, "", "", true);
            return;
        }
        dispatch(`focus({ workspace = "${freeWorkspace()}" })`);
    }

    function setSpace(id, token) {
        if (id === space || (!token && slides && carousel.slideTo("spaces", id)))
            return;
        const key = restingKey(id);
        space = id;
        clearSelection();
        send("space", { id: id, report: token });
        rebuild();
        if (key && key[0] !== "w") {
            if (key !== activeKey)
                activate(key, "", token);
        } else if (host && !visibleElsewhere(host)) {
            focusWindow(host);
        }
    }

    // Zen switches to the space it creates; the next state that shows a new space is followed.
    function newSpace() {
        _awaitSpace = true;
        send("newSpace", { name: "Space " + (model.spaces.length + 1) });
    }

    function stepSpace(direction) {
        const ids = model.spaces.map(s => s.id);
        const from = carousel.kind === "spaces" ? carousel.heading : space;
        setSpace(ids[(ids.indexOf(from) + direction + ids.length) % ids.length]);
    }

    // --- Sliding -----------------------------------------------------------------------------

    function canSlide() {
        return !glance && ready && !windowAt(activeAddress)?.special;
    }

    // Only within the focused monitor: elsewhere the tab may be on screen already.
    function canSlideTo(key, monitor) {
        const entry = model.entries[key];
        if (!slides || !canSlide() || (monitor && monitor !== here) || (entry.kind === "web" ? !host || !webReady : !entry.address))
            return false;
        const from = carousel.running ? carousel.heading : activeKey;
        if (key === from || (model.groupOf[key] ?? []).includes(from))
            return false;
        return reachable(key);
    }

    // The member of a split that stands for all of it: the one in use, or its first.
    function stopOf(key) {
        const group = model.groupOf[key];
        if (!group)
            return key;
        return group.includes(activeKey) ? activeKey : awake(key);
    }

    // What a swipe can reach, in the order of the sidebar. "" is an empty desktop.
    function carouselKeys(kind) {
        if (kind === "spaces")
            return model.spaces.filter(s => !s.locked || s.id === space).map(s => s.id);
        const keys = rows.keys.filter(k => awake(k) && reachable(k)).map(k => stopOf(k));
        const here = carouselKey(kind);
        return keys.includes(here) ? keys : [here].concat(keys);
    }

    // Where a swipe starts. A dialog is no entry of its own; what it floats over is.
    function carouselKey(kind) {
        if (kind === "spaces")
            return space;
        if (activeKey)
            return activeKey;
        const below = windows.filter(w => !w.floating && w.workspace === String(Hyprland.focusedWorkspace?.id));
        return below.some(w => w.address === host) && selectedTab ? "w:" + selectedTab : model.keyOfAddress[below[0]?.address] ?? "";
    }

    // What going to a space shows: the application used there last, or the site Zen has there. With
    // the browser on another monitor the site appears there, and this one stays as it is.
    function restingKey(id) {
        if (id === space)
            return activeKey;
        const last = _lastKey[id];
        if (last && last[0] !== "w" && model.entries[last] && (model.spaceOf[last] ?? id) === id && reachable(last))
            return last;
        if (host && visibleElsewhere(host))
            return activeKey;
        const site = "w:" + (model.spaces.find(s => s.id === id)?.last ?? "");
        return model.entries[site] ? site : "";
    }

    function sitesOf(kind, stop) {
        const key = kind === "spaces" ? restingKey(stop) : stop;
        const sites = (model.groupOf[key] ?? [key]).filter(k => k[0] === "w").map(k => k.slice(2));
        return sites.filter(id => web?.tabs[id] && !web.tabs[id].unloaded);
    }

    // Switches the windows for real. Returns the address of the window that will have the focus, the
    // token when Zen is going to report, or "" when there is nothing to wait for.
    function land(kind, stop, token) {
        if (kind === "spaces") {
            if (stop === space)
                return "";
            const key = restingKey(stop);
            const stays = key === activeKey;
            setSpace(stop, token);
            return key && key[0] !== "w" ? (stays ? "" : model.addressOf[key] ?? "") : host && !visibleElsewhere(host) ? token : "";
        }
        const entry = model.entries[stop];
        if (!entry || stop === activeKey)
            return "";
        activate(stop, "", token);
        return entry.kind === "web" ? token : entry.address;
    }

    function withFreshWindows(callback) {
        _onWindows.push(callback);
        if (clientsQuery.running)
            return;
        refreshWindows.stop();
        clientsQuery.running = true;
    }

    function toplevelAt(address) {
        return Hyprland.toplevels.values.find(t => "0x" + t.address === address)?.wayland ?? null;
    }

    // Tiling is up to the compositor, so what a workspace looks like is known only once seen.
    function rememberSpots() {
        const at = {};
        windows.filter(w => !w.floating && !w.special && !w.fullscreen).forEach(w => (at[w.workspace] = at[w.workspace] ?? []).push(w));
        for (const workspace in at) {
            const apps = at[workspace].filter(w => w.address !== host);
            const spots = {};
            at[workspace].forEach(w => spots[w.address === host ? "host" : w.address] = { x: w.x, y: w.y, width: w.width, height: w.height });
            _spots[(apps[0]?.address ?? "") + (spots.host ? "+" : "")] = spots;
        }
    }

    // The windows an entry consists of, for drawing: [{key, window, site, x, y, width, height, ...}].
    // window is empty where the browser window shows another site at the moment. Positions are on the screen.
    function framesOf(kind, stop) {
        const key = kind === "spaces" ? restingKey(stop) : stop;
        const entry = model.entries[key];
        const space = kind === "spaces" ? model.spaces.find(s => s.id === stop) : null;
        if (!entry && (kind !== "spaces" || !host || visibleElsewhere(host)))
            return [];
        const group = model.groupOf[key] ?? [key];
        const siteKey = !entry || entry.kind === "web" ? key : group.find(k => k[0] === "w") ?? "";
        const withSite = !entry || siteKey !== "";
        const anchor = !entry ? null : windowAt(entry.address || (siteKey ? attachedTo(siteKey.slice(2)) : ""));
        const apps = anchor ? windows.filter(w => w.workspace === anchor.workspace && w.address !== host && !w.everywhere) : [];
        const hostWindow = windowAt(host);
        const there = hostWindow && (anchor ? hostWindow.workspace === anchor.workspace : !windows.some(w => !w.floating && w.address !== host && w.workspace === hostWindow.workspace));
        const id = siteKey.slice(2);
        const showing = there && splitTabs(id).includes(selectedTab) && !web?.parked;
        // Zen's window is as the site in it wants it, which says nothing about the others.
        const full = showing ? hostWindow.fullscreen : !!web?.tabs[id]?.fullscreen;
        const spots = there === withSite && (!there || !hostWindow.fullscreen) ? null : _spots[(apps.find(w => !w.floating)?.address ?? "") + (withSite ? "+" : "")] ?? null;
        const monitor = Hyprland.monitors.values.find(m => m.id === (anchor ?? hostWindow)?.monitor) ?? Hyprland.focusedMonitor;
        const screen = carousel.screen;
        const gap = Math.max(4, SettingsData.getPrimaryBarConfig()?.spacing ?? 4) + 1;
        const place = (rect, more) => Object.assign({
            x: rect.x - (monitor?.x ?? 0), y: rect.y - (monitor?.y ?? 0), width: rect.width, height: rect.height,
            key: key, window: "", site: "", label: space?.name ?? "", icon: space?.icon ?? "", focused: false, fullscreen: false
        }, more);
        const { offsetX, offsetY } = carousel;
        const all = { x: monitor?.x ?? 0, y: monitor?.y ?? 0, width: screen.width, height: screen.height };
        const whole = { x: (monitor?.x ?? 0) + offsetX + gap, y: (monitor?.y ?? 0) + offsetY + gap, width: screen.width - offsetX - gap * 2, height: screen.height - offsetY - gap * 2 };
        const frames = apps.slice().sort((a, b) => a.fullscreen - b.fullscreen || a.floating - b.floating || b.recent - a.recent).map(w => place(w.fullscreen ? w : spots?.[w.address] ?? w, {
            key: model.keyOfAddress[w.address] ?? key, window: w.address, focused: w.address === entry?.address, fullscreen: w.fullscreen
        }));
        if (withSite) {
            const usual = spots?.host ?? (anchor ? { x: whole.x + whole.width / 2, y: whole.y, width: whole.width / 2, height: whole.height } : _spots["+"]?.host ?? whole);
            const site = place(full ? all : there && !hostWindow.fullscreen ? hostWindow : usual, {
                key: siteKey, window: id && showing ? host : "", site: id || "none", focused: entry?.kind !== "app", fullscreen: full
            });
            full ? frames.push(site) : frames.unshift(site);
        }
        return frames;
    }

    function pinnedFrames() {
        const monitor = Hyprland.focusedMonitor;
        return windows.filter(w => w.everywhere && w.monitor === monitor?.id).map(w => ({
            x: w.x - monitor.x, y: w.y - monitor.y, width: w.width, height: w.height,
            key: "", window: w.address, site: "", label: "", icon: "", focused: w.address === activeAddress, fullscreen: false
        }));
    }

    // How strongly the sidebar marks an entry, from 0 to 1.
    function emphasis(key) {
        if (!carousel.running)
            return (glance?.underKey || activeKey) === key ? 1 : 0; // a glance does not lead away
        // Reads the position only for the two entries it matters to; every row asks this in every frame.
        return (key === carousel.leftKey ? 1 - carousel.share : 0) + (key === carousel.rightKey ? carousel.share : 0);
    }
    readonly property bool sliding: carousel.running

    // What is being glanced at over an entry, with the icon to show for it: the shell's own glance or
    // the one inside Zen, which stays with its tab.
    function glanceOver(key) {
        if (glance?.underKey === key)
            return model.entries[glance.key] ?? null;
        const inside = model.entries[key]?.glance;
        return inside ? { kind: "web", icon: inside.icon, title: inside.title } : null;
    }
    readonly property string viewedKey: !carousel.running ? activeKey : carousel.kind === "tabs" ? carousel.nearest : restingKey(carousel.nearest)

    // Where the sidebar has the list of a space: 0 in sight, 1 one width to the right.
    function placeOf(id) {
        if (!carousel.running || carousel.kind !== "spaces")
            return id === space ? 0 : 9;
        const at = carousel.keys.indexOf(id);
        return at < 0 ? 9 : at - carousel.at;
    }
    readonly property alias carousel: carousel

    Carousel {
        id: carousel
        desk: root
    }

    // --- Launcher ----------------------------------------------------------------------------

    function openPalette() {
        Quickshell.execDetached(["dms", "ipc", "call", "spotlight", "toggle"]);
    }

    // Asks Zen what its URL bar would suggest; the answer refreshes the launcher.
    function suggest(text) {
        if (!webReady || suggestions.text === text || suggestTimer.text === text)
            return;
        suggestTimer.text = text;
        suggestTimer.restart();
    }

    Timer {
        id: suggestTimer
        property string text
        interval: 50
        onTriggered: root.send("suggest", { text: text })
    }

    // The launcher cannot wait for the clipboard when it opens, so remember a copied address.
    Connections {
        target: DMSService
        function onClipboardStateUpdate() { clipboardQuery.running = true; }
    }

    Process {
        id: clipboardQuery
        command: ["dms", "clipboard", "paste"]
        running: true
        stdout: StdioCollector {
            onStreamFinished: {
                const copied = text.length < 4096 ? text.trim() : "";
                root.copiedUrl = Model.looksLikeUrl(copied) ? copied : "";
            }
        }
    }

    // --- Opening and closing -----------------------------------------------------------------

    function open(text, options) {
        openWith("open", text, options);
    }

    function search(text, options) {
        openWith("search", text, options);
    }

    // Glances at a link that Zen was given. Of several at once only the first can be: all become tabs.
    property real _linkedAt: 0
    function openLink(link) {
        const several = Date.now() - _linkedAt < 1500;
        _linkedAt = Date.now();
        openWith("open", "", { link: link, glance: webReady && host !== "" && !glance && !several && !!windowAt(activeAddress) });
    }

    function openWith(cmd, text, options) {
        const known = webReady ? { space: space } : {};
        if (glance)
            endGlance(false);
        const under = windowAt(activeAddress);
        // Beside the window it is split with, Zen stays and shows the glance itself.
        if (options?.glance && webReady && host && !hostActive && under && under.workspace !== windowAt(host)?.workspace) {
            startGlance("", host, true);
            send(cmd, Object.assign({ text: text }, known, options, { glance: false, report: true }));
            return;
        }
        if (sendOrStart(cmd, Object.assign({ text: text }, known, options)) && !options?.background)
            focusWindow(host);
    }

    function newTab() {
        if (sendOrStart("newTab", {}))
            focusWindow(host);
    }

    function closeKeys(keys, remove) {
        const sites = keys.filter(k => k[0] === "w").map(k => k.slice(2));
        if (sites.length)
            send("close", { ids: sites, remove: !!remove });
        const pins = Object.assign({}, layout.pins);
        const asleep = Object.assign({}, layout.asleep);
        // Windows are remembered once they have really closed.
        const gone = keys.filter(k => k[0] === "s" || (remove && k[0] === "p")).map(k => Model.closing(model, layout, fullOrder(), k, Date.now()));
        keys.filter(k => k[0] !== "w").forEach(k => {
            const address = model.addressOf[k];
            delete asleep[k.slice(2)];
            if (address)
                dispatch(`window.close({ window = "address:${address}" })`);
            if (remove)
                delete pins[k];
        });
        if (remove || keys.some(k => k[0] === "s"))
            setLayout({ pins: pins, asleep: asleep, closed: Model.remember(layout.closed, gone) });
        clearSelection();
    }

    readonly property bool canReopen: webReady || Model.lastClosedApp(layout.closed) !== null

    // Brings back what was closed last, a site or an application. Zen knows when it closed its last one.
    function reopen() {
        if (webReady && host)
            send("reopen", { since: Model.lastClosedApp(layout.closed)?.at ?? 0 });
        else
            reopenApp();
    }

    function reopenApp() {
        const record = Model.lastClosedApp(layout.closed);
        if (!record)
            return;
        const back = Model.restoreApp(layout, fullOrder(), record, Date.now().toString(36));
        _holdOrder = Date.now() + 1200;
        setLayout(back.layout);
        // What was not running when it was taken off the list only returns to it.
        if (record.run)
            goBackTo({ key: back.key, group: record.group.map(k => k === record.key ? back.key : k) });
    }

    // Goes to what has just been reopened, beside what it was split with as far as that is still open.
    function goBackTo(entry) {
        const group = entry.group.filter(k => k === entry.key || (model.entries[k] && awake(k) === k));
        if (group.length > 1 && !model.groupOf[entry.key])
            split(group);
        else
            activate(entry.key, "", "", true);
    }

    // Sites keep their places in it while Zen is not running.
    function fullOrder() {
        return webReady ? model.order : Model.orderWithout(layout.order, model.order);
    }

    function isBrowser(appId) {
        return /^zen/i.test(appId);
    }

    // Super+Q on the Zen window: closes the site, never the whole browser.
    function closeSite() {
        if (!hostActive)
            return;
        if (glance || activeEntry?.glance) {
            dismissGlance();
            return;
        }
        if (selectedTab) {
            send("close", { ids: [selectedTab] });
            return;
        }
        const key = _mru.find(k => model.entries[k]);
        if (key)
            activate(key);
    }

    // Zen's own popups, below the button at screenX. They close when Zen loses focus, so it has to
    // have it first.
    function runExtension(id, screenX) {
        openPopup("extension", { id: id }, screenX);
    }

    function openSiteMenu(screenX) {
        openPopup("siteMenu", {}, screenX);
    }

    // Zen's menu for a tab, a folder or the current space, beside the sidebar at the height of screenY.
    function openNativeMenu(kind, id, screenY) {
        openPopup("nativeMenu", { kind: kind, id: id }, NaN, screenY);
    }

    // For what opens something in Zen that needs its window in sight and with the focus.
    function inZen(command, args) {
        openPopup(command, args);
    }

    function openPopup(command, args, screenX, screenY) {
        // Hiding the sidebar moves the window without an event.
        const open = () => withFreshWindows(() => send(command, Object.assign({ x: isFinite(screenX) ? screenX - (windowAt(host)?.x ?? 0) : null, y: isFinite(screenY) ? screenY - (windowAt(host)?.y ?? 0) : null }, args)));
        if (activeAddress === host) {
            open();
            return;
        }
        focusWindow(host);
        popupTimer.open = open;
        popupTimer.restart();
    }

    Timer {
        id: popupTimer
        property var open
        interval: 250
        onTriggered: open()
    }

    // --- Selection ---------------------------------------------------------------------------

    function toggleSelected(key) {
        if (!selection.length && activeKey && activeKey !== key && rows.keys.includes(activeKey))
            selection = [activeKey];
        selection = selection.includes(key) ? selection.filter(k => k !== key) : selection.concat([key]);
        selectionAnchor = key;
    }

    function selectRange(key) {
        const from = selectionAnchor || activeKey || key;
        selectionAnchor = from;
        selection = Model.range(rows.keys, from, key).reduce((all, k) => all.concat(model.groupOf[k] ?? [k]), []);
    }

    function clearSelection() {
        selection = [];
        selectionAnchor = "";
    }

    // Hyprland reports the modifiers of a click just before the click itself; see unified.lua.
    property int _modifiers: 0
    property real _modifiersAt: 0

    function holdModifier(modifier) {
        _modifiers = (Date.now() - _modifiersAt < 100 ? _modifiers : 0) | modifier;
        _modifiersAt = Date.now();
    }

    function takeModifiers() {
        const held = Date.now() - _modifiersAt < 100 ? _modifiers : 0;
        _modifiers = 0;
        return held;
    }

    // --- Arranging ---------------------------------------------------------------------------

    function move(keys, container, target, after) {
        const pins = Object.assign({}, layout.pins);
        const apps = Object.assign({}, layout.apps);
        const asleep = Object.assign({}, layout.asleep);
        const kind = container.split(":")[0];
        keys = keys.filter(k => Model.canHold(model, container, k));
        const sites = keys.filter(k => /^[wf]/.test(k)).map(k => k.slice(2)); // and folders
        const renamed = keys.map(key => {
            const entry = model.entries[key];
            if (!entry || entry.kind === "web")
                return key;
            if (kind === "tabs") {
                if (entry.asleep) {
                    asleep[key.slice(2)] = Object.assign({}, asleep[key.slice(2)], { space: container.slice(5) });
                    return key;
                }
                delete pins[key];
                if (!entry.address)
                    return "";
                apps[entry.address] = Object.assign({}, apps[entry.address], { space: container.slice(5) });
                return "a:" + entry.address;
            }
            const app = DesktopEntries.heuristicLookup(entry.appId);
            let pin = key;
            delete asleep[key.slice(2)];
            if (key[0] !== "p") {
                const base = "p:" + (app?.id ?? entry.appId);
                pin = base;
                for (let i = 2; pins[pin]; i++)
                    pin = base + "#" + i;
            }
            pins[pin] = Object.assign({ name: app?.name ?? entry.name, desktopId: app?.id ?? "", appId: entry.appId, address: entry.address }, pins[pin], { container: container });
            return pin;
        }).filter(key => !!key);
        const result = Model.moveKeys(fullOrder(), renamed, container, target, after);
        for (const name in result.order)
            result.order[name] = result.order[name].filter(k => !keys.includes(k) || renamed.includes(k));
        _holdOrder = Date.now() + 1200;
        setLayout({ pins: pins, apps: apps, asleep: asleep, order: result.order });
        if (sites.length)
            send("move", Object.assign({ ids: sites, container: container }, result.hint));
        clearSelection();
    }

    // panel: the sidebar that asks for its name. parent: the folder to put it in, if any.
    property var _folderRequests: ({})
    function newFolder(keys, panel, parent) {
        const token = Math.random().toString(36).slice(2);
        _folderRequests[token] = { apps: keys.filter(k => k[0] !== "w"), panel: panel };
        send("folder", { action: "create", ids: keys.filter(k => k[0] === "w").map(k => k.slice(2)), space: space, parent: parent, token: token });
        clearSelection();
    }

    on_NewFolderChanged: finishFolder()
    onWebChanged: Qt.callLater(finishFolder)
    function finishFolder() {
        if (!_newFolder || !model.folders[_newFolder.id])
            return;
        const { id, apps, panel } = _newFolder;
        _newFolder = null;
        if (apps.length)
            move(apps, "folder:" + id, "", true);
        if (panel?.open)
            panel.renaming = "f:" + id;
    }

    // Applications in it are ours to keep; what Zen has in it goes the way of the folder.
    function removeFolder(id, action) {
        const inside = Model.insideFolder(model, id).filter(k => k[0] === "p");
        if (inside.length)
            move(inside, "pinned:" + (model.folders[id]?.space ?? space), "", true);
        send("folder", { action: action, id: id });
    }

    function split(keys, grid) {
        const all = keys.reduce((list, k) => list.concat(model.groupOf[k] ?? [k]), []).filter((k, i, list) => list.indexOf(k) === i);
        const sites = all.filter(k => k[0] === "w").map(k => k.slice(2));
        const apps = all.filter(k => k[0] !== "w");
        clearSelection();
        const missing = apps.filter(k => !model.addressOf[k]);
        if (missing.length) {
            _pendingSplit = { keys: all, grid: grid, until: Date.now() + 15000 };
            missing.forEach(k => launch(model.entries[k]));
            return;
        }
        if (all.length < 2)
            return;
        if (sites.length > 1)
            send("split", { ids: sites, grid: grid ?? "vsep" });
        if (apps.length) {
            const workspace = windowAt(model.addressOf[apps[0]]).workspace;
            apps.slice(1).forEach(k => moveWindow(model.addressOf[k], workspace, false));
            if (sites.length)
                setLayout({ attach: Object.assign({}, layout.attach, { [sites[0]]: model.addressOf[apps[0]] }) });
        }
        rebuild();
        if (sites.length > 1) {
            // Zen shows the new split by itself, with a copy in place of a pinned site.
            placeHost(sites[0]);
            showWindow(host);
        } else {
            activate(sites.length ? "w:" + sites[0] : apps[0]);
        }
        refreshWindows.restart();
    }

    function finishPendingSplit() {
        const pending = _pendingSplit;
        if (Date.now() > pending.until) {
            _pendingSplit = null;
        } else if (pending.keys.every(k => k[0] === "w" || model.addressOf[k])) {
            _pendingSplit = null;
            split(pending.keys, pending.grid);
        }
    }

    // Takes one member out of its split.
    function unsplit(key) {
        const entry = model.entries[key];
        const attach = Object.assign({}, layout.attach);
        if (entry.kind === "web") {
            // The rest of a Zen split stays beside the window it was attached to.
            const rest = splitTabs(entry.id).filter(id => id !== entry.id);
            const partner = attachedTo(entry.id);
            splitTabs(entry.id).forEach(id => delete attach[id]);
            if (rest.length && partner)
                attach[rest[0]] = partner;
            if (web.tabs[entry.id].split)
                send("unsplit", { ids: [entry.id] });
            setLayout({ attach: attach });
            placeHost();
            return;
        }
        for (const id in attach)
            if (attach[id] === entry.address)
                delete attach[id];
        setLayout({ attach: attach });
        if (windows.some(w => !w.floating && w.address !== host && w.address !== entry.address && w.workspace === entry.workspace))
            moveWindow(entry.address, "empty", false);
        placeHost();
        refreshWindows.restart();
    }

    // --- Glance ------------------------------------------------------------------------------

    // Shows an entry over the current one without going there.
    function peek(key) {
        const entry = model.entries[key];
        if (!entry || key === activeKey || model.groupOf[key] || (entry.kind === "app" && !entry.address)) {
            activate(key);
            return;
        }
        if (glance)
            endGlance(false);
        if (entry.kind === "web" && hostActive) {
            // Zen itself is underneath, so its own glance has to do it.
            send("open", { text: entry.url, glance: true });
            return;
        }
        if (!startGlance(key, entry.kind === "web" ? host : entry.address, false))
            return;
        if (entry.kind === "web")
            send("activate", { id: entry.id });
    }

    function startGlance(key, address, fresh) {
        const from = windowAt(address)?.workspace;
        if (!from)
            return false;
        glance = { key: key, address: address, from: from, under: activeAddress, underKey: activeKey, previous: address === host ? selectedTab : "", since: Date.now(), fresh: fresh };
        moveWindow(address, "special:glance", true);
        focusWindow(address);
        return true;
    }

    // Zen switched to another tab, on request or by itself.
    function followSelected(before) {
        const key = "w:" + selectedTab;
        if (glance?.address === host) {
            if (glance.key && !web.tabs[glance.key.slice(2)])
                endGlance(false); // closed from within Zen
            else if (glance.key && glance.key !== key && Date.now() - glance.since > 1000) // on its way it may pass another
                activate(key);
        } else if (before?.ready && !before.tabs[selectedTab] && !hostActive) {
            activate(key); // a link from another application
        }
    }

    // Closes a glance over a window, or the one Zen shows inside its own.
    function dismissGlance() {
        const was = glance;
        if (!was) {
            if (activeEntry?.glance)
                send("closeGlance");
            return;
        }
        endGlance(false);
        if (was.fresh && was.key)
            send("close", { ids: [was.key.slice(2)] });
    }

    // keep: go to the entry instead of back to what was below it.
    function endGlance(keep) {
        const was = glance;
        if (!was)
            return;
        glance = null;
        moveWindow(was.address, was.from, false);
        if (keep) {
            activate(was.key);
            return;
        }
        if (windowAt(was.under))
            focusWindow(was.under);
        if (was.previous && was.previous !== selectedTab)
            send("activate", { id: was.previous });
    }

    // --- Keys and scripting ------------------------------------------------------------------

    function toggleSidebar() {
        setShown(!shown);
    }

    GlobalShortcut { appid: "unified"; name: "sidebar"; description: "Toggle the unified sidebar"; onPressed: root.toggleSidebar() }
    GlobalShortcut { appid: "unified"; name: "close-site"; description: "Close the current site"; onPressed: root.closeSite() }
    GlobalShortcut { appid: "unified"; name: "reopen"; description: "Reopen what was closed last"; onPressed: root.reopen() }
    GlobalShortcut { appid: "unified"; name: "next"; description: "Next tab"; onPressed: root.step(1) }
    GlobalShortcut { appid: "unified"; name: "previous"; description: "Previous tab"; onPressed: root.step(-1) }
    GlobalShortcut { appid: "unified"; name: "next-space"; description: "Next space"; onPressed: root.stepSpace(1) }
    GlobalShortcut { appid: "unified"; name: "previous-space"; description: "Previous space"; onPressed: root.stepSpace(-1) }
    GlobalShortcut { appid: "unified"; name: "desktop"; description: "Show the desktop, or go back"; onPressed: root.showDesktop() }
    GlobalShortcut { appid: "unified"; name: "browser"; description: "New browser tab"; onPressed: root.newTab() }
    GlobalShortcut { appid: "unified"; name: "dismiss"; description: "Dismiss glance and selection"; onPressed: { root.dismissGlance(); root.clearSelection(); } }
    GlobalShortcut { appid: "unified"; name: "expand"; description: "Open what is being glanced at"; onPressed: root.glance ? root.endGlance(true) : undefined }
    GlobalShortcut { appid: "unified"; name: "click-ctrl"; onPressed: root.holdModifier(Qt.ControlModifier) }
    GlobalShortcut { appid: "unified"; name: "click-shift"; onPressed: root.holdModifier(Qt.ShiftModifier) }
    GlobalShortcut { appid: "unified"; name: "click-alt"; onPressed: root.holdModifier(Qt.AltModifier) }
    Instantiator {
        model: 9
        delegate: GlobalShortcut {
            required property int index
            appid: "unified"
            name: "tab-" + (index + 1)
            description: "Go to tab " + (index + 1)
            onPressed: root.activateNth(index + 1)
        }
    }

    IpcHandler {
        target: "unified"

        function toggle(): void { root.toggleSidebar(); }
        function open(text: string): void { root.open(text); }
        function search(text: string): void { root.search(text); }
        function activate(key: string): void { root.activate(key); }
        function peek(key: string): void { root.peek(key); }
        function split(keys: string): void { root.split(keys.split(",")); }
        function unsplit(key: string): void { root.unsplit(key); }
        function reopen(): void { root.reopen(); }
        function move(keys: string, container: string): void { root.move(keys.split(","), container, "", true); }
        function space(id: string): void { root.setSpace(id); }
        function extension(id: string): void { root.runExtension(id); }
        function status(): string {
            return JSON.stringify({
                connected: root.connected, host: root.host, space: root.space, active: root.activeKey, shown: root.shown, glance: root.glance,
                rows: ["essentials", "pinned", "tabs"].reduce((all, part) => Object.assign(all, { [part]: root.rows[part].map(r => ({
                    key: r.key, type: r.type, members: (r.members ?? []).map(k => root.model.entries[k].title), unloaded: root.model.entries[r.key]?.unloaded
                })) }), {}),
                layout: root.layout
            });
        }
    }

    Variants {
        id: sidebars
        model: Quickshell.screens
        delegate: Sidebar {
            required property var modelData
            screen: modelData
            desk: root
        }
    }
    // Around a glance: a click there dismisses it. The gaps are those of special:glance in unified.lua.
    PanelWindow {
        id: backdrop
        visible: root.glance !== null
        onVisibleChanged: {
            if (visible)
                screen = Quickshell.screens.find(s => s.name === Hyprland.focusedMonitor?.name) ?? Quickshell.screens[0];
        }
        WlrLayershell.namespace: "dms:unified-glance"
        WlrLayershell.layer: WlrLayer.Top
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        color: "transparent"
        anchors { left: true; right: true; top: true; bottom: true }
        mask: Region {
            width: backdrop.width
            height: backdrop.height
            Region {
                intersection: Intersection.Subtract
                x: 116
                y: 44
                width: backdrop.width - 232
                height: backdrop.height - 88
            }
        }
        MouseArea {
            anchors.fill: parent
            onClicked: root.dismissGlance()
        }
    }

    // How the compositor moves windows, for the panels beside them.
    property var windowMotion: ({ duration: 500, curve: [0.05, 0.9, 0.1, 1.05, 1, 1] })

    Process {
        id: motionQuery
        command: ["hyprctl", "animations", "-j"]
        running: true
        stdout: StdioCollector {
            onStreamFinished: root.windowMotion = Model.motionOf(text) ?? root.windowMotion
        }
    }

    // Whether the address bar is in one of Dux's own bars on a screen.
    function inBar(screen) {
        return (ShellLayout.forScreen(screen)?.bars ?? []).some(b => b.config.position < 2 // top or bottom
            && ["leftWidgets", "centerWidgets", "rightWidgets"].some(part => (b.config[part] ?? []).some(w => (w.id ?? w) === stateId && w.enabled !== false)));
    }

    // The height of what is above the windows on a screen.
    function takenAbove(screen) {
        return (sidebars.instances.find(s => s.screen === screen)?.inset ?? 0) + (topBar && !inBar(screen) ? topBarHeight : 0);
    }

    // The compositor hands out space in the order panels appear: first the sidebar over the whole
    // height, then the bar beside it.
    readonly property real topBarHeight: 40 + Math.max(4, SettingsData.getPrimaryBarConfig()?.spacing ?? 4)
    property bool sidebarsMapped: false
    Timer {
        interval: 400
        running: true
        onTriggered: root.sidebarsMapped = true
    }
    Variants {
        model: root.topBar && root.sidebarsMapped ? Quickshell.screens.filter(s => !root.inBar(s)) : []
        delegate: Scope {
            id: top
            required property var modelData

            // Only keeps the space free. On the level of the other bars, or it would get its place first.
            PanelWindow {
                id: reserve
                screen: top.modelData
                WlrLayershell.namespace: "dms:unified-reserve"
                WlrLayershell.layer: WlrLayer.Top
                WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
                color: "transparent"
                anchors { left: true; right: true; top: true }
                implicitHeight: 1
                exclusiveZone: root.topBarHeight
                mask: Region {}
            }

            TopBar {
                screen: top.modelData
                desk: root
                inset: sidebars.instances.find(s => s.screen === top.modelData)?.inset ?? 0
            }
        }
    }
}
