import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import Quickshell.Widgets
import qs.Common
import qs.DCommon.Widgets
import "Model.js" as Model

// Slides from one tab to the next, following the fingers on the touchpad or a spring after a key.
//
// Sites share one window and workspaces have an order of their own, so the compositor cannot slide
// tabs in sidebar order itself. This covers the windows with pictures of them for as long as
// something moves, switches the real windows underneath, and steps aside once they are on screen.
//
// It lies between the windows and the bars, so leaving a full screen window brings those back right
// away. Going to one, its picture arrives beside them like any other, grows over them, and only then
// the real one comes up. While one is up this lies on the topmost level: the compositor may draw
// nothing else over it, and without being drawn this could not go on.
PanelWindow {
    id: root

    required property var desk

    property string kind: "" // "tabs" or "spaces"
    property var keys: [] // entry keys, or space ids: what lies side by side
    property real at: 0 // where in keys the view is; between two of them while moving
    property string phase: "" // hold: fingers down, settle: on its way to goal, leave: fading out
    readonly property bool running: phase !== ""
    readonly property string nearest: keys[Math.max(0, Math.min(keys.length - 1, Math.round(at)))] ?? ""
    readonly property string heading: keys[phase === "hold" ? Math.max(0, Math.min(keys.length - 1, Math.round(at))) : _goal] ?? "" // where it will stop
    // The entries on both sides of the position, and how far it is from the left to the right one.
    readonly property int _left: Math.floor(at)
    readonly property real share: at - _left
    readonly property string leftKey: entryAt(_left)
    readonly property string rightKey: entryAt(_left + 1)
    // 1 on an entry, 0 halfway to the next.
    readonly property real sharpness: running ? 1 - 2 * Math.min(0.5, Math.abs(at - Math.round(at))) : 1

    // What the bars leave to the windows.
    readonly property real offsetX: desk.shown ? desk.sidebarWidth + Math.max(4, SettingsData.getPrimaryBarConfig()?.spacing ?? 4) : 0
    readonly property real offsetY: desk.takenAbove(screen)

    property int _rest: 0 // frames still to draw after the end
    property var _full: [] // for each of keys whether it is in full screen
    property real _cover: 0 // how far those extend over the bars
    property bool _above: false // over the bars
    property int _drawnAbove: 0 // frames since then
    property real _waited: 0 // since the windows were switched
    property bool _bars: false // whether they are shown over a full screen window
    property bool _fingers: false
    property real _pulled: 0
    property var _samples: []
    property int _goal: 0
    property real _speed: 0 // entries per second
    property int _frames: 0 // drawn since every picture of the current entry was there
    property real _patience: 0
    property bool _committed: false
    property bool _landed: false
    property string _token: ""
    property string _address: ""
    property var _asked: ({})
    property real _fade: 1

    signal measured() // the windows' positions were read again
    signal held() // pictures of the browser window have to stay as they are from here on

    // Creating a window takes longer than a finger needs to be noticed, so it stays, empty and
    // behind everything, where it costs nothing.
    visible: desk.sidebarsMapped
    WlrLayershell.namespace: "dms:unified-carousel"
    WlrLayershell.layer: !running ? WlrLayer.Bottom : _above ? WlrLayer.Overlay : WlrLayer.Top
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    anchors { left: true; right: true; top: true; bottom: true }
    mask: Region {}

    function entryAt(index) {
        const key = keys[index] ?? "";
        return kind === "spaces" && key ? desk.restingKey(key) : key;
    }

    // How far an entry is from its place. Between two that leave room for the bars only the part beside
    // them moves; one in full screen takes the whole width along.
    function shiftOf(place) {
        const [from, to] = [Math.min(place, at), Math.max(place, at)];
        let sum = 0;
        for (let i = Math.floor(from); i < to; i++)
            sum += (Math.min(to, i + 1) - Math.max(from, i)) * (_full[i] || _full[i + 1] ? width : width - offsetX);
        return Math.round(place < at ? -sum : sum);
    }

    function measureFull() {
        const next = keys.map(k => desk.framesOf(kind, k).some(f => f.fullscreen));
        if (String(next) !== String(_full))
            _full = next;
    }

    // How much of what is on screen belongs to one of keys, from 0 to 1.
    function closeness(key) {
        const index = keys.indexOf(key);
        return index < 0 ? 0 : Math.max(0, 1 - Math.abs(index - at));
    }

    // --- Input -------------------------------------------------------------------------------

    // From unified.lua: "<kind> start", "<kind> move <pixels> <ms>", "<kind> end <cancelled> <ms>".
    function handle(words) {
        if (words[1] === "start") {
            _fingers = grab(words[0]);
        } else if (_fingers && words[1] === "move") {
            const pixels = Number(words[2]);
            _pulled -= pixels / desk.swipeDistance;
            _samples = _samples.filter(s => s.time > Number(words[3]) - 80).concat([{ time: Number(words[3]), pixels: pixels }]);
            ask();
        } else if (_fingers && words[1] === "end") {
            _fingers = false;
            const recent = _samples.filter(s => s.time > Number(words[3]) - 80);
            const span = recent.length > 1 ? Math.max(16, recent[recent.length - 1].time - recent[0].time) : 0;
            const speed = span ? -recent.slice(1).reduce((sum, s) => sum + s.pixels, 0) / desk.swipeDistance / span * 1000 : 0;
            settle(words[2] === "1" ? Math.round(at) : Model.landing(_pulled, speed, keys.length), speed);
        }
    }

    // Takes hold of the strip, also of one that is still moving.
    function grab(wanted) {
        if (running && kind !== wanted)
            return false;
        if (!running && !open(wanted, desk.carouselKeys(wanted), desk.carouselKey(wanted)))
            return false;
        if (wanted === "tabs")
            relist(desk.carouselKeys(wanted));
        _pulled = at;
        _samples = [];
        _speed = 0;
        _fade = 1;
        phase = "hold";
        ask();
        return true;
    }

    // Slides to a key without fingers. False when it has to be a plain switch.
    function slideTo(wanted, key) {
        if (_fingers || Theme.reduceMotion || (running && kind !== wanted))
            return false;
        const group = desk.model.groupOf[key] ?? [];
        const all = desk.carouselKeys(wanted).map(k => group.includes(k) ? key : k);
        const from = running ? nearest : desk.carouselKey(wanted);
        if (!running && !open(wanted, Model.neighbours(all, from, key), from))
            return false;
        if (running)
            relist(Model.neighbours(all, from, key));
        settle(keys.indexOf(key), _speed);
        ask();
        return true;
    }

    // --- Movement ----------------------------------------------------------------------------

    function open(wanted, list, key) {
        if (!desk.canSlide() || !list.includes(key))
            return false;
        const here = Quickshell.screens.find(s => s.name === Hyprland.focusedMonitor?.name);
        if (here && here !== screen)
            screen = here;
        keys = list;
        at = _pulled = list.indexOf(key);
        kind = wanted; // after the position, or the sidebar would take the first space for the current one
        measureFull();
        _cover = _full[at] ? 1 : 0;
        _above = _full[at] ?? false;
        _drawnAbove = 0;
        _speed = _frames = 0;
        _fade = 1;
        _asked = {};
        _committed = _landed = false;
        phase = "hold";
        return true;
    }

    // Swaps the list without moving what is on screen.
    function relist(list) {
        const near = Math.round(at);
        const index = list.indexOf(keys[near]);
        if (index < 0)
            return;
        at = index + at - near;
        keys = list;
        measureFull();
    }

    function settle(goal, speed) {
        _goal = Math.max(0, Math.min(keys.length - 1, goal));
        _speed = speed;
        _committed = _landed = false;
        _token = _address = ""; // what the last goal still reports is not about this one
        landTimeout.stop();
        windowPause.stop();
        _patience = 0.09;
        _fade = 1;
        phase = "settle";
    }

    // Asks Zen for pictures of the sites around the current position.
    function ask() {
        const middle = phase === "settle" ? _goal : Math.round(_pulled);
        const ids = [];
        const widths = [];
        for (let i = Math.max(0, middle - 1); i <= Math.min(keys.length - 1, middle + 1); i++) {
            for (const id of desk.sitesOf(kind, keys[i])) {
                if (_asked[id])
                    continue;
                _asked[id] = true;
                ids.push(id);
                widths.push(desk.framesOf(kind, keys[i]).find(f => f.site)?.width ?? 0);
            }
        }
        if (ids.length)
            desk.send("pages", { ids: ids, widths: widths });
    }

    // Switches the real windows, hidden behind the pictures.
    function commit() {
        _committed = true;
        _waited = 0;
        held();
        _token = "t" + Date.now();
        _address = "";
        showBars(false); // first, because going to another workspace closes it too
        const expected = desk.land(kind, keys[_goal], _token);
        if (expected === "")
            _landed = true;
        else if (expected !== _token)
            [_address, _token] = [expected, ""];
        landTimeout.restart();
        checkWindow();
    }

    // The compositor hides the bars for as long as the workspace has a full screen window and nothing
    // else is over it. An empty special workspace is enough, and leaves the window as it is.
    function barsClosed() {
        _bars = false;
    }
    function showBars(on) {
        if (on === _bars)
            return;
        _bars = on;
        desk.dispatch('workspace.toggle_special("bars")');
    }

    function shown(token) {
        if (token === _token)
            _landed = true;
    }

    function checkWindow() {
        if (_committed && _address && desk.activeAddress === _address)
            windowPause.restart();
    }

    Connections {
        target: root.desk
        function onActiveAddressChanged() { root.checkWindow(); }
    }
    Timer {
        id: windowPause // until the compositor has drawn it
        interval: 50
        onTriggered: root._landed = true
    }
    Timer {
        id: landTimeout
        interval: 1000
        onTriggered: root._landed = true
    }
    Timer {
        id: coverTimeout // a window that gives no picture must not hold up the switch
        interval: 200
        running: root.running && root._frames === 0
        onTriggered: root._frames = 1
    }

    function step(seconds) {
        if (!cards.covering && _frames === 0)
            return;
        _frames++;
        // The known positions are right unless windows were just resized; asking first would be felt.
        if (_frames === 1)
            desk.withFreshWindows(() => {
                if (running && !_committed) {
                    measureFull();
                    measured();
                }
            });
        const left = Math.floor(at);
        if (!_committed && !_bars && (phase === "hold" || _full[_goal]) && desk.windowAt(desk.activeAddress)?.fullscreen && at - left > 0.01 && at - left < 0.99 && !(_full[left] && _full[left + 1]))
            showBars(true);
        const arrived = phase !== "hold" && _full[_goal] && Math.abs(at - _goal) < 0.004;
        const below = _committed ? _full[_goal] : desk.windowAt(desk.activeAddress)?.fullscreen;
        // Quickly over the bars, and off them as slowly as they come up.
        if (arrived ? _above : !_above)
            _cover = Math.max(0, Math.min(1, _cover + (arrived ? seconds / 0.12 : -seconds / 0.3)));
        _above = !!(arrived || (below && !_bars));
        _drawnAbove = _above ? _drawnAbove + 1 : 0;
        if (phase === "hold") {
            // Evens out the pace of touchpad events, and at first what they were ahead of the pictures.
            const delay = 0.02 + 0.05 * Math.max(0, 1 - _frames / 12);
            at += (Model.stretch(_pulled, keys.length) - at) * (1 - Math.exp(-seconds / delay));
            return;
        }
        // Two frames in, the pictures are certainly on screen.
        if (!_committed && _frames > 2 && (!_full[_goal] || (_drawnAbove > 3 && _cover === 1)))
            commit();
        _patience -= seconds;
        if (_patience > 0 && _speed === 0 && Math.abs(at - Math.round(at)) < 0.001 && !cards.goalReady)
            return;
        const next = Model.spring(at - _goal, _speed, seconds);
        at = _goal + next.distance;
        _speed = next.speed;
        if (Math.abs(next.distance) < 0.0004)
            at = _goal;
        _waited += seconds;
        // The bars fade under this, for as long as unified.lua says, and should not show through its end.
        if (phase === "settle" && _committed && _landed && Math.abs(next.distance) < 0.004 && (!_full[_goal] || _waited > 0.3))
            phase = "leave";
        else if (phase === "leave" && (_fade -= seconds / 0.1) <= 0)
            phase = "";
    }

    FrameAnimation {
        running: root.running || root._rest > 0
        onTriggered: {
            noFrames.restart();
            root.running ? root.step(Math.min(frameTime, 0.034)) : root._rest--;
        }
    }
    Timer {
        id: noFrames // a panel the compositor has hidden gets none, and still has to come to an end
        interval: 120
        running: root.running || root._rest > 0
        repeat: true
        onTriggered: root.running ? root.step(0.034) : root._rest--
    }
    // Going back behind the windows takes effect with the next frame, so there have to be some.
    Item {
        width: 1
        height: 1
        Rectangle {
            width: 1
            height: 1
            x: root._rest % 2
            visible: root._rest > 0
            color: "#01000000"
        }
    }

    onRunningChanged: {
        _rest = running ? 0 : 6;
        if (running)
            return;
        showBars(false);
        landTimeout.stop();
        windowPause.stop();
        keys = [];
        at = 0;
        kind = "";
    }

    // --- Pictures ----------------------------------------------------------------------------

    Item {
        id: cards
        anchors.fill: parent
        opacity: root.running && (covering || root._frames > 0) ? root._fade : 0
        clip: true
        layer.enabled: root._fade < 1 // fade as one picture

        property int pending: 0
        readonly property bool covering: repeater.count > 0 && pending === 0
        property bool goalReady: true

        // What is left of and above this belongs to the bars.
        readonly property real cutX: root.offsetX * (1 - root._cover)
        readonly property real cutY: root.offsetY * (1 - root._cover)

        Item {
            x: cards.cutX
            y: cards.cutY
            width: cards.width - x
            height: cards.height - y
            clip: true
            Item {
                x: -cards.cutX
                y: -cards.cutY
                width: cards.width
                height: cards.height

                Rectangle {
                    anchors.fill: parent
                    color: String(wallpaper.path).startsWith("#") ? wallpaper.path : "black"
                }
                // What shows through translucent windows: the wallpaper blurred, drawn once and kept. It lies
                // under the sharp one, because hidden items are not drawn.
                MultiEffect {
                    id: frosted
                    anchors.fill: wallpaper
                    source: wallpaper
                    autoPaddingEnabled: false
                    blurEnabled: true
                    blurMax: 48
                    blur: 1
                    layer.enabled: true
                }
                // The same picture Dux shows behind the windows, in the same place.
                Image {
                    id: wallpaper
                    readonly property string path: root.screen ? SessionData.getMonitorWallpaperImage(root.screen.name) || "" : ""
                    width: root.screen?.width ?? 0
                    height: root.screen?.height ?? 0
                    source: path && !path.startsWith("#") ? (path.startsWith("file:") ? path : "file://" + path) : ""
                    sourceSize: Qt.size(width, height)
                    fillMode: Theme.getFillMode(SessionData.getMonitorWallpaperFillMode(root.screen?.name ?? ""))
                    asynchronous: true
                }
            }
        }
        Repeater {
            id: repeater
            model: ScriptModel {
                values: {
                    const first = Math.max(0, Math.floor(root.at + 0.001) - 1);
                    return root.keys.slice(first, first + 4);
                }
            }
            delegate: Item {
                id: slot
                required property string modelData
                readonly property int place: root.keys.indexOf(modelData)
                readonly property bool isGoal: root.phase === "settle" && place === root._goal
                readonly property bool full: root._full[place] ?? false
                readonly property int shift: root.shiftOf(place)
                property var frames: []

                x: full ? cards.cutX : root.offsetX
                y: full ? cards.cutY : root.offsetY
                width: cards.width - x
                height: cards.height - y
                clip: true
                visible: place >= 0 && Math.abs(shift) < cards.width
                function measure() {
                    const next = root.desk.framesOf(root.kind, modelData);
                    if (JSON.stringify(next) !== JSON.stringify(frames))
                        frames = next;
                }
                Component.onCompleted: measure()
                Connections {
                    target: root
                    function onMeasured() { slot.measure(); }
                    function onOffsetYChanged() { slot.measure(); }
                    function onOffsetXChanged() { slot.measure(); }
                }

                Item {
                    x: slot.shift - slot.x
                    y: -slot.y
                    Repeater {
                        model: slot.frames
                        delegate: Frame { card: slot }
                    }
                }
            }
        }

        // Pinned windows are on every workspace.
        Repeater {
            model: root.running ? root.desk.pinnedFrames() : []
            delegate: Frame { card: null }
        }
    }

    // One window. A site that is not in the browser window right now is a picture from Zen.
    component Frame: Item {
        id: frame
        required property var modelData
        required property var card
        readonly property var entry: root.desk.model.entries[modelData.key] ?? null
        readonly property string page: modelData.site ? root.desk.pages[modelData.site] ?? "" : ""
        readonly property bool copies: source !== null
        // The strip may appear only once the entry it starts from looks like the real one.
        readonly property bool blocking: copies && !copied && (!card || Math.abs(card.place - root.at) < 0.5)
        readonly property bool ready: copied || picture.status === Image.Ready
        readonly property var source: modelData.window && !again.running ? root.desk.toplevelAt(modelData.window) : null
        property bool copied: false
        property bool still: false

        Timer {
            id: again
            interval: 30
        }

        x: modelData.x
        y: modelData.y
        width: modelData.width
        height: modelData.height

        property bool _counted: false
        function count() {
            if (blocking === _counted)
                return;
            _counted = blocking;
            cards.pending += blocking ? 1 : -1;
        }
        onBlockingChanged: count()
        Component.onCompleted: count()
        Component.onDestruction: if (_counted) cards.pending--

        Binding {
            target: cards
            property: "goalReady"
            value: frame.ready
            when: !!frame.card?.isGoal && (frame.copies || frame.page !== "" || (frame.entry?.kind === "web" && !frame.entry.unloaded))
        }

        Connections {
            target: root
            enabled: frame.modelData.site !== ""
            function onHeld() { frame.still = true; }
        }

        // On its own, because a window picture replaces what is under it in the same layer.
        ClippingRectangle {
            anchors.fill: parent
            visible: frame.modelData.site === ""
            radius: outline.radius
            color: "transparent"
            ShaderEffectSource {
                sourceItem: frosted
                x: -frame.x - (frame.card?.shift ?? 0)
                y: -frame.y
                width: wallpaper.width
                height: wallpaper.height
            }
        }
        ClippingRectangle {
            id: outline
            anchors.fill: parent
            radius: frame.modelData.fullscreen ? 0 : Theme.windowRadius
            color: "transparent"

            Rectangle {
                anchors.fill: parent
                visible: !frame.copied && (picture.opacity < 1 || picture.width < width - 8)
                color: Theme.surfaceContainer
                Column {
                    anchors.centerIn: parent
                    spacing: Theme.spacingM
                    EntryIcon {
                        visible: !!frame.entry
                        anchors.horizontalCenter: parent.horizontalCenter
                        desk: root.desk
                        entry: frame.entry
                        size: 48
                    }
                    SpaceIcon {
                        visible: !frame.entry && frame.modelData.label !== ""
                        anchors.horizontalCenter: parent.horizontalCenter
                        icon: frame.modelData.icon
                        size: 48
                    }
                    StyledText {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: frame.entry?.title ?? frame.modelData.label
                        textFormat: Text.PlainText
                        width: Math.min(implicitWidth, frame.width - 80)
                        elide: Text.ElideRight
                        wrapMode: Text.NoWrap
                        color: Theme.onSurfaceVariant
                        font.pixelSize: Theme.fontSizeMedium
                    }
                }
            }
            Image {
                id: picture
                // In its own size: a page drawn at another width gets cut off rather than blown up.
                width: implicitWidth / root.devicePixelRatio
                height: implicitHeight / root.devicePixelRatio
                visible: !frame.copied
                source: frame.page ? "file://" + frame.page : ""
                cache: false
                asynchronous: true
                retainWhileLoading: true
                opacity: status === Image.Ready ? 1 : 0
                Behavior on opacity {
                    enabled: frame.card !== null && frame.card.visible
                    NumberAnimation { duration: 90 }
                }
            }
            ScreencopyView {
                id: copy
                anchors.fill: parent
                captureSource: frame.source
                live: !frame.still && (!frame.card || frame.card.visible)
                onHasContentChanged: {
                    if (hasContent)
                        frame.copied = true;
                    else if (frame.copied && !frame.still)
                        again.restart();
                }
            }
            // Copying ends with an error when the window changes size, and takes its picture along.
            // This one stays until there is another.
            ShaderEffectSource {
                anchors.fill: parent
                visible: frame.copied
                sourceItem: copy
                hideSource: true
                live: copy.hasContent
            }
        }
        Rectangle {
            visible: !frame.modelData.fullscreen
            anchors.fill: parent
            anchors.margins: -1
            radius: Theme.windowRadius + 1
            color: "transparent"
            border.width: 1
            border.color: frame.modelData.focused ? Theme.primary : Theme.outlineVariant
        }
    }
}
