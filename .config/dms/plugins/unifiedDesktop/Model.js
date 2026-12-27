// Pure model of the unified sidebar: merges Zen's tabs and the compositor's windows.
//
// Every entry has a key: "w:<tab id>" for a site, "a:<address>" for an application window,
// "p:<desktop id>" for a pinned application (running or not), "s:<id>" for one saved from an earlier
// session that has not been started yet, and "f:<folder id>" for a folder.
// Zen owns the order of sites, the shell owns where applications sit between them.

var DEFAULT_SPACE = "default";

function isWeb(key) { return key.charAt(0) === "w"; }
function idOf(key) { return key.slice(2); }

// Sites take the slots sites already had, in Zen's order; applications keep their slots.
// Zen puts new tabs on top by default, so unknown applications go there too.
function mergeOrder(stored, zenKeys, appKeys) {
    var known = {}, zen = {}, apps = {}, i;
    zenKeys.forEach(function(k) { zen[k] = true; });
    appKeys.forEach(function(k) { apps[k] = true; });
    var slots = (stored || []).filter(function(k) {
        if (known[k] || !(zen[k] || apps[k])) return false;
        known[k] = true;
        return true;
    });
    var placed = zenKeys.filter(function(k) { return known[k]; });
    var next = 0;
    var out = slots.map(function(k) { return zen[k] ? placed[next++] : k; });
    for (i = 0; i < zenKeys.length; i++) {
        if (known[zenKeys[i]]) continue;
        var before = i > 0 ? out.indexOf(zenKeys[i - 1]) : -1;
        if (before >= 0) {
            out.splice(before + 1, 0, zenKeys[i]);
        } else {
            var after = zenKeys.slice(i + 1).map(function(k) { return out.indexOf(k); }).filter(function(n) { return n >= 0; })[0];
            out.splice(after === undefined ? 0 : after, 0, zenKeys[i]);
        }
    }
    var fresh = appKeys.filter(function(k) { return !known[k]; });
    return fresh.concat(out);
}

// The order while Zen is not running: its sites are unknown then, but must find their places again.
function orderWithout(stored, current) {
    var out = {};
    Object.keys(Object.assign({}, stored, current)).forEach(function(name) {
        var sites = ((stored || {})[name] || []).filter(function(k) { return /^[wf]/.test(k); });
        out[name] = mergeOrder((stored || {})[name], sites, current[name] || []);
    });
    return out;
}

// Windows that count as entries: tiled ones, or floating ones that have a workspace to themselves.
function entryWindows(windows, host) {
    var tiled = {};
    windows.forEach(function(w) { if (!w.floating) tiled[w.workspace] = true; });
    return windows.filter(function(w) {
        return w.address !== host && w.mapped !== false && (!w.floating || !tiled[w.workspace]);
    });
}

// Gives pins without a window the first one of their class that has just opened. Windows already
// listed on their own (in known) stay where they are when a pinned one is closed.
function adoptPins(pins, windows, known) {
    var out = {}, taken = {};
    Object.keys(pins).forEach(function(key) { taken[pins[key].address] = true; });
    Object.keys(pins).forEach(function(key) {
        var pin = pins[key];
        if (!windows.some(function(w) { return w.address === pin.address; })) {
            var match = windows.filter(function(w) { return !taken[w.address] && !known[w.address] && sameApp(w.appId, pin); })[0];
            pin = Object.assign({}, pin, { address: match ? match.address : "" });
            taken[pin.address] = true;
        }
        out[key] = pin;
    });
    return out;
}

function sameApp(appId, pin) {
    var a = (appId || "").toLowerCase();
    return !!a && (a === (pin.appId || "").toLowerCase() || a === (pin.desktopId || "").toLowerCase());
}

function groupsOf(tabs, windows, keyOfAddress, attach, host, asleep) {
    var parent = {};
    function find(k) { while (parent[k] !== undefined && parent[k] !== k) k = parent[k]; return k; }
    function join(a, b) { parent[a] = parent[a] || a; parent[b] = parent[b] || b; parent[find(b)] = find(a); }
    var bySplit = {}, byWorkspace = {};
    Object.keys(tabs).forEach(function(id) {
        var split = tabs[id].split;
        if (!split) return;
        if (bySplit[split]) join(bySplit[split], "w:" + id); else bySplit[split] = "w:" + id;
    });
    windows.forEach(function(w) {
        if (w.floating || w.special || w.address === host || !keyOfAddress[w.address]) return;
        var key = keyOfAddress[w.address];
        if (byWorkspace[w.workspace]) join(byWorkspace[w.workspace], key); else byWorkspace[w.workspace] = key;
    });
    var bySaved = {};
    Object.keys(asleep).forEach(function(id) {
        var group = asleep[id].group;
        if (!group) return;
        if (bySaved[group]) join(bySaved[group], "s:" + id); else bySaved[group] = "s:" + id;
    });
    Object.keys(attach).forEach(function(id) {
        var key = isAsleep(attach[id]) ? attach[id] : keyOfAddress[attach[id]];
        if (tabs[id] && key && (!isAsleep(key) || asleep[idOf(key)])) join(key, "w:" + id);
    });
    var groups = {};
    Object.keys(parent).forEach(function(k) { (groups[find(k)] = groups[find(k)] || []).push(k); });
    var of = {};
    Object.keys(groups).forEach(function(root) {
        if (groups[root].length > 1) groups[root].forEach(function(k) { of[k] = groups[root]; });
    });
    return of;
}

// --- Applications of earlier sessions ---

function isAsleep(key) { return (key || "").slice(0, 2) === "s:"; }

function renameKeys(order, names) {
    var out = {};
    for (var container in order || {}) out[container] = order[container].map(function(k) { return names[k] || k; });
    return out;
}

function renameClosed(closed, names) {
    return (closed || []).map(function(r) {
        var as = function(k) { return names[k] || k; };
        return Object.assign({}, r, { order: r.order.map(as), group: r.group.map(as) });
    });
}

// Window addresses mean nothing once the compositor is gone. What was open under them stays in its
// place as an entry that starts it again. stamp keeps ids of different sessions apart.
function putToSleep(layout, stamp) {
    var asleep = Object.assign({}, layout.asleep), names = {}, attach = {}, pins = {};
    Object.keys(layout.apps || {}).forEach(function(address) {
        var app = layout.apps[address];
        if (!app.launch) return;
        var id = stamp + "-" + address.slice(2);
        asleep[id] = Object.assign({}, app, { group: app.group ? stamp + "-" + app.group : "" });
        names["a:" + address] = "s:" + id;
    });
    Object.keys(layout.pins || {}).forEach(function(key) {
        var address = layout.pins[key].address;
        if (address) names["a:" + address] = key;
        pins[key] = Object.assign({}, layout.pins[key], { address: "" });
    });
    Object.keys(layout.attach || {}).forEach(function(tab) {
        var partner = layout.attach[tab], key = isAsleep(partner) ? partner : names["a:" + partner];
        if (isAsleep(key)) attach[tab] = key;
    });
    return Object.assign({}, layout, { apps: {}, asleep: asleep, pins: pins, attach: attach, order: renameKeys(layout.order, names), closed: renameClosed(layout.closed, names) });
}

// Lets a window take the place of a saved application.
function wake(layout, id, address) {
    var asleep = Object.assign({}, layout.asleep), saved = asleep[id], attach = {}, order = {}, names = {};
    delete asleep[id];
    names["s:" + id] = "a:" + address;
    for (var container in layout.order || {})
        order[container] = layout.order[container].filter(function(k) { return k !== "a:" + address; }); // listed on its own until now
    for (var tab in layout.attach || {})
        attach[tab] = layout.attach[tab] === "s:" + id ? address : layout.attach[tab];
    var apps = Object.assign({}, layout.apps);
    apps[address] = Object.assign({}, apps[address], { space: saved.space });
    return Object.assign({}, layout, { asleep: asleep, apps: apps, attach: attach, order: renameKeys(order, names), closed: renameClosed(layout.closed, names) });
}

// --- Closed entries ---
//
// layout.closed, oldest first. Of an application it has all that is needed to start it again. Zen
// keeps the closed sites itself and gives them a new id when they return; here is where they were.

var CLOSED_APPS = 25, CLOSED_SITES = 60;

// order: that of the model, with the sites in it even while Zen is not running.
function closing(model, layout, order, key, now) {
    var container = model.containerOf[key], address = model.addressOf[key];
    return {
        key: key, at: now, container: container, order: order[container] || [], group: model.groupOf[key] || [], run: !!address,
        app: isAsleep(key) ? layout.asleep[idOf(key)] : key.charAt(0) === "a" ? layout.apps[address] : undefined,
        pin: (layout.pins || {})[key],
    };
}

function remember(closed, records) {
    records = records.filter(function(r) { return r.container && (isWeb(r.key) || r.pin || (r.app && r.app.launch)); });
    var all = (closed || []).filter(function(old) { return !records.some(function(r) { return r.key === old.key; }); }).concat(records);
    var sites = all.filter(function(r) { return isWeb(r.key); }).slice(-CLOSED_SITES), apps = all.filter(function(r) { return !isWeb(r.key); }).slice(-CLOSED_APPS);
    return all.filter(function(r) { return sites.indexOf(r) >= 0 || apps.indexOf(r) >= 0; });
}

function lastClosedApp(closed) {
    return (closed || []).filter(function(r) { return !isWeb(r.key); }).pop() || null;
}

// Puts key where the entry of a record was: behind the nearest one before it that is still there.
function putBack(list, record, key) {
    var out = list.filter(function(k) { return k !== key; }), at = record.order.indexOf(record.key), i, near;
    for (i = at - 1; i >= 0; i--) {
        near = out.indexOf(record.order[i]);
        if (near >= 0) { out.splice(near + 1, 0, key); return out; }
    }
    for (i = at + 1; i < record.order.length; i++) {
        near = out.indexOf(record.order[i]);
        if (near >= 0) { out.splice(near, 0, key); return out; }
    }
    return [key].concat(out);
}

// Lists a closed application again, not running: {layout, key}.
function restoreApp(layout, order, record, stamp) {
    var key = record.key, names = {}, change = {}, container = record.container;
    if (record.pin) {
        if (!layout.pins[key]) {
            change.pins = Object.assign({}, layout.pins);
            change.pins[key] = Object.assign({}, record.pin, { address: "" });
        }
    } else {
        if (!isAsleep(key)) key = "s:" + stamp + "-" + idOf(key).slice(2);
        change.asleep = Object.assign({}, layout.asleep);
        change.asleep[idOf(key)] = Object.assign({}, record.app, { space: container.slice(5), group: "" });
    }
    if (change.pins || change.asleep) {
        change.order = Object.assign({}, order);
        change.order[container] = putBack(order[container] || [], record, key);
    }
    names[record.key] = key;
    change.closed = renameClosed((layout.closed || []).filter(function(r) { return r !== record; }), names);
    return { layout: Object.assign({}, layout, change), key: key };
}

// Compares two states of Zen: {closed, order, back: [{key, group}]}, or null. Sites that are gone are
// remembered, those that are back (was: their id before) get their place among the applications.
function followSites(model, layout, before, web, now) {
    var gone = Object.keys(before.tabs).filter(function(id) { return !web.tabs[id]; });
    if (!gone.length && !Object.keys(web.tabs).some(function(id) { return web.tabs[id].was && !before.tabs[id]; })) return null;
    var closed = remember(layout.closed, gone.map(function(id) { return closing(model, layout, model.order, "w:" + id, now); }));
    var order = layout.order, back = [];
    Object.keys(web.tabs).forEach(function(id) {
        var was = web.tabs[id].was, key = "w:" + id, names = {};
        if (!was || before.tabs[id]) return;
        var record = closed.filter(function(r) { return r.key === "w:" + was; })[0];
        if (record && (web.containers[record.container] || []).indexOf(key) >= 0) {
            var base = back.length ? order : Object.assign({}, order, model.order);
            order = Object.assign({}, base);
            order[record.container] = putBack(base[record.container] || [], record, key);
        }
        names["w:" + was] = key;
        closed = renameClosed(closed.filter(function(r) { return r !== record; }), names);
        back.push({ key: key, group: record ? record.group.map(function(k) { return names[k] || k; }) : [] });
    });
    return { closed: closed, order: order, back: back };
}

// The saved application among ids that a window most likely is: the one with its title, or the first.
function likeliest(asleep, ids, window) {
    var same = ids.filter(function(id) { return asleep[id] && sameApp(window.appId, asleep[id]); });
    return same.filter(function(id) { return asleep[id].title === window.title; })[0] || same[0] || "";
}

// "/nix/store/…/bin/.kitty-wrapped" -> "kitty"
function programName(path) {
    return (path || "").split("/").pop().replace(/^\.(.*)-wrapped$/, "$1");
}

// Reads what describe.sh prints: {pid: {program, args, whole, folder, terminal, session, created}}
function parseLaunches(text) {
    var out = {};
    text.split("\x1e").forEach(function(record) {
        var fields = record.split("\x1f");
        if (fields.length < 6) return;
        var argv = fields.slice(5);
        if (argv[argv.length - 1] === "") argv.pop();
        // Electron writes its whole command line into the first argument.
        var path = (argv[0] || "").split(" ")[0];
        var args = argv.slice(1).filter(function(a) { return a !== ""; });
        // Paths into the store are gone after an update, and those into /tmp after a restart.
        var whole = args.concat(argv[0] === path ? [] : [argv[0]]).every(function(a) { return !/\/nix\/store\/|\/tmp\//.test(a); });
        out[fields[0]] = {
            program: path[0] === "/" && path.indexOf("/nix/store/") !== 0 ? path : programName(path),
            args: whole ? args : [], whole: whole,
            folder: fields[1], terminal: fields[2] === "1", session: fields[3], created: fields[4],
        };
    });
    return out;
}

// How to start a saved application: {command, folder}, or null when nobody knows. own is the
// command of its desktop entry, which outlives updates; the saved arguments are added if they fit it.
function launchPlan(launch, own) {
    var known = own && own.length > 0;
    if (!launch) return known ? { command: own, folder: "" } : null;
    var fits = known && programName(own[0]) === programName(launch.program);
    if (!known && (!launch.whole || !launch.program)) return null;
    var command = !known ? [launch.program].concat(launch.args) : fits && launch.args.length ? [own[0]].concat(launch.args) : own;
    return { command: command, folder: launch.terminal || (command !== own) ? launch.folder : "" };
}

/**
 * web:     last state from Zen, or null when it is not running
 * windows: [{address, appId, title, workspace, floating, special, urgent}]
 * layout:  {order: {container: [key]}, apps: {address: {space, title, name, appId, group, launch}},
 *           asleep: {id: the same}, pins: {"p:id": {container, name, desktopId, appId, address}},
 *           attach: {tabId: address or "s:id"}, spaces: [..], closed: [see closing]}
 */
function build(web, windows, host, layout, space) {
    var ready = !!(web && web.ready);
    var tabs = ready ? web.tabs : {};
    var folders = ready ? web.folders : {};
    var zen = ready ? web.containers : {};
    var spaces = ready ? web.spaces : (layout.spaces && layout.spaces.length ? layout.spaces : [{ id: DEFAULT_SPACE, name: "Desktop", icon: "" }]);
    var current = spaces.some(function(s) { return s.id === space; }) ? space : (ready && web.activeSpace) || spaces[0].id;
    var shown = entryWindows(windows, host);
    var byAddress = {}, keyOfAddress = {}, entries = {}, addressOf = {}, spaceOf = {};
    shown.forEach(function(w) { byAddress[w.address] = w; });

    var pins = layout.pins || {};
    Object.keys(pins).forEach(function(key) {
        var w = byAddress[pins[key].address];
        if (w) { keyOfAddress[w.address] = key; addressOf[key] = w.address; }
        entries[key] = {
            key: key, kind: "app", title: w ? w.title || pins[key].name : pins[key].name, name: pins[key].name,
            appId: pins[key].appId, desktopId: pins[key].desktopId, address: w ? w.address : "", workspace: w ? w.workspace : "",
            unloaded: !w, attention: !!(w && w.urgent), pinned: true,
        };
    });
    shown.forEach(function(w) {
        if (keyOfAddress[w.address]) return;
        var key = "a:" + w.address;
        keyOfAddress[w.address] = key;
        addressOf[key] = w.address;
        entries[key] = {
            key: key, kind: "app", title: w.title || w.appId, name: w.appId, appId: w.appId, desktopId: "",
            address: w.address, workspace: w.workspace, unloaded: false, attention: !!w.urgent, pinned: false,
        };
    });
    var asleep = layout.asleep || {};
    Object.keys(asleep).forEach(function(id) {
        var app = asleep[id];
        entries["s:" + id] = {
            key: "s:" + id, kind: "app", title: app.title || app.name, name: app.name, appId: app.appId, desktopId: "",
            address: "", workspace: "", unloaded: true, asleep: true, attention: false, pinned: false, launch: app.launch,
        };
    });
    Object.keys(tabs).forEach(function(id) {
        var t = tabs[id];
        entries["w:" + id] = Object.assign({ key: "w:" + id, kind: "web", id: id }, t);
        if (t.space) spaceOf["w:" + id] = t.space;
    });

    var appsIn = {};
    function put(container, key) { (appsIn[container] = appsIn[container] || []).push(key); }
    Object.keys(pins).forEach(function(key) {
        var container = pins[key].container || "essentials";
        var target = container.slice(container.indexOf(":") + 1);
        // A folder or space that Zen no longer has must not swallow the application.
        if (container.indexOf("folder:") === 0) {
            if (folders[target]) spaceOf[key] = folders[target].space;
            else container = "pinned:" + current;
        } else if (container !== "essentials" && !spaces.some(function(s) { return s.id === target; })) {
            container = "pinned:" + spaces[0].id;
        }
        if (container.indexOf("pinned:") === 0) spaceOf[key] = container.slice(7);
        put(container, key);
    });
    Object.keys(entries).forEach(function(key) {
        if (key.charAt(0) !== "a" && !isAsleep(key)) return;
        var own = isAsleep(key) ? asleep[idOf(key)] : layout.apps && layout.apps[idOf(key)];
        var home = own && spaces.some(function(s) { return s.id === own.space; }) ? own.space : current;
        spaceOf[key] = home;
        put("tabs:" + home, key);
    });

    var names = ["essentials"];
    spaces.forEach(function(s) { names.push("pinned:" + s.id, "tabs:" + s.id); });
    Object.keys(folders).forEach(function(id) { names.push("folder:" + id); });
    var order = {}, containerOf = {};
    names.forEach(function(name) {
        order[name] = mergeOrder(layout.order && layout.order[name], zen[name] || [], appsIn[name] || []);
        order[name].forEach(function(k) { containerOf[k] = name; });
    });

    return {
        ready: ready, spaces: spaces, space: current, entries: entries, folders: folders, order: order,
        containerOf: containerOf, spaceOf: spaceOf, addressOf: addressOf, keyOfAddress: keyOfAddress,
        groupOf: groupsOf(tabs, windows, keyOfAddress, layout.attach || {}, host, asleep),
    };
}

// Flattens one container into sidebar rows. A split shows once, where its first member sits.
function rows(model, container, depth, done) {
    var out = [];
    done = done || {};
    (model.order[container] || []).forEach(function(key) {
        if (done[key]) return;
        if (key.charAt(0) === "f") {
            var folder = model.folders[idOf(key)];
            var inside = rows(model, "folder:" + idOf(key), depth + 1, done);
            out.push({ type: "folder", key: key, container: container, depth: depth, folder: folder, count: inside.length });
            if (!folder.collapsed) out = out.concat(inside);
            return;
        }
        var group = model.groupOf[key];
        var members = group ? group.slice() : [key];
        if (group) {
            // Keep the member order stable: as they appear in the sidebar's containers.
            members.sort(function(a, b) { return place(model, a) - place(model, b); });
        }
        members.forEach(function(k) { done[k] = true; });
        out.push({ type: members.length > 1 ? "split" : "tab", key: key, container: container, depth: depth, members: members });
    });
    return out;
}

function place(model, key) {
    var names = Object.keys(model.order), base = 0;
    for (var i = 0; i < names.length; i++) {
        var at = model.order[names[i]].indexOf(key);
        if (at >= 0) return base + at;
        base += 1000;
    }
    return base;
}

// The rows of a space, with the keys in the order the eye (and Super+1..9) walks them.
function layoutRows(model) {
    var done = {};
    var essentials = rows(model, "essentials", 0, done);
    var pinned = rows(model, "pinned:" + model.space, 0, done);
    var tabs = rows(model, "tabs:" + model.space, 0, done);
    var keys = [];
    essentials.concat(pinned, tabs).forEach(function(r) { if (r.type !== "folder") keys.push(r.key); });
    return { essentials: essentials, pinned: pinned, tabs: tabs, keys: keys };
}

// Reorders keys inside the stored order and reports the site neighbour Zen should move next to.
function moveKeys(order, keys, container, target, after) {
    var next = {}, name;
    for (name in order) next[name] = order[name].filter(function(k) { return keys.indexOf(k) < 0; });
    var list = next[container] = next[container] || [];
    var at = target ? list.indexOf(target) : -1;
    at = at < 0 ? (after ? list.length : 0) : at + (after ? 1 : 0);
    var hint = {};
    for (var i = at - 1; i >= 0 && !hint.after; i--) if (/^[wf]/.test(list[i])) hint.after = list[i];
    for (i = at; i < list.length && !hint.after && !hint.before; i++) if (/^[wf]/.test(list[i])) hint.before = list[i];
    list.splice.apply(list, [at, 0].concat(keys));
    return { order: next, hint: hint };
}

// Everything in a folder and the folders in it, those included.
function insideFolder(model, id) {
    return (model.order["folder:" + id] || []).reduce(function(all, k) {
        return all.concat([k], k.charAt(0) === "f" ? insideFolder(model, idOf(k)) : []);
    }, []);
}

// Folders are pinned, and never inside themselves.
function canHold(model, container, key) {
    if (key.charAt(0) !== "f") return true;
    if (container.indexOf("folder:") === 0)
        return container !== "folder:" + idOf(key) && insideFolder(model, idOf(key)).indexOf("f:" + container.slice(7)) < 0;
    return container.indexOf("pinned:") === 0;
}

// What "close others", "above", "below" and "duplicates" of a site mean: loose sites of its space.
function sitesAround(model, key, which) {
    var entry = model.entries[key], list = (model.order["tabs:" + (model.spaceOf[key] || model.space)] || []).filter(isWeb);
    var at = list.indexOf(key);
    return list.filter(function(k, i) {
        if (k === key) return false;
        if (which === "above") return i < at;
        if (which === "below") return at >= 0 && i > at;
        return which === "others" || (model.entries[k].url === entry.url && model.entries[k].container === entry.container);
    });
}

function range(keys, from, to) {
    var a = keys.indexOf(from), b = keys.indexOf(to);
    if (a < 0 || b < 0) return [to];
    return keys.slice(Math.min(a, b), Math.max(a, b) + 1);
}

function hostOf(url) {
    if (/^moz-extension:/.test(url || "")) return "Extension page";
    var match = /^[a-z][a-z0-9+.-]*:\/\/(?:[^\/@]*@)?([^\/?#]*)/i.exec(url || "");
    return match ? match[1].replace(/^www\./, "") : (url || "").replace(/^about:/, "");
}

// Deliberately strict: "foo.nix" or "3.14" should stay a file or an application search.
function looksLikeUrl(text) {
    var t = text.trim();
    if (!t || /\s/.test(t)) return false;
    if (/^(https?|file|about|moz-extension|view-source|ftp):/i.test(t)) return t.length > t.indexOf(":") + 1;
    if (/^(localhost|\d{1,3}(\.\d{1,3}){3}|\[[0-9a-f:]+\])(:\d+)?([\/?#].*)?$/i.test(t)) return true;
    var m = /^([a-z0-9-]+\.)+([a-z]{2,24})(:\d+)?([\/?#].*)?$/i.exec(t);
    if (!m) return false;
    return !!(m[3] || m[4]) || !/^(nix|js|ts|qml|lua|rs|py|go|c|h|cpp|md|txt|json|toml|yaml|yml|png|jpg|jpeg|svg|pdf|zip|sh|css|html|conf|log|lock|mp4|mkv|mp3|xpi)$/i.test(m[2]);
}

function matches(entry, words) {
    var text = ((entry.title || "") + " " + (entry.name || "") + " " + (entry.url || "")).toLowerCase();
    return words.every(function(w) { return text.indexOf(w) >= 0; });
}

// Whether a word in any of the names starts with the text.
function startsWord(names, text) {
    var t = text.toLowerCase();
    return names.some(function(n) { return (" " + (n || "").toLowerCase()).indexOf(" " + t) >= 0; });
}

// What the launcher lists for a text, best first. The address or search Zen would go to on Enter
// leads, then open tabs, then Zen's suggestions in Zen's order. The launcher shows ten at most.
function launcherItems(text, isUrl, zen, model, activeKey, space) {
    var items = [], seen = {};
    function add(item, key) {
        if (seen[key]) return;
        seen[key] = true;
        items.push(item);
    }
    function urlKey(url) { return "u:" + url.replace(/^https?:\/\/(www\.)?/, "").replace(/\/$/, "").toLowerCase(); }
    function site(item) {
        var place = item.url.replace(/^https?:\/\/(www\.)?/, "").replace(/\/$/, "");
        add({ id: item.url, action: "open", value: item.url, name: item.title || place, kind: "web", icon: item.icon,
            comment: (item.bookmark ? "Bookmark" : "History") + " · " + place }, urlKey(item.url));
    }
    function search(id, value, past) {
        add({ id: id, action: "search", value: value, name: value, past: !!past, comment: past ? "Searched before" : "" }, "s:" + value.toLowerCase());
    }
    var first = zen.filter(function(i) { return i.heuristic; })[0];
    if (isUrl) add({ id: "open", action: "open", value: text, name: text, comment: "Open site" }, urlKey(text));
    else if (first && first.kind === "url") site(first);
    search("search", text);

    var words = text.toLowerCase().split(/\s+/);
    Object.keys(model.entries).filter(function(k) { return k !== activeKey && matches(model.entries[k], words); }).slice(0, 4).forEach(function(key) {
        var entry = model.entries[key];
        var place = entry.kind === "web" ? "Open tab · " + hostOf(entry.url) : entry.asleep ? "Not running" : entry.unloaded ? "Pinned application" : "Open window";
        // A tab that is open already beats opening its address again.
        var twin = entry.kind === "web" ? urlKey(entry.url) : "";
        items = items.filter(function(i) { return !(i.id !== "open" && i.action === "open" && urlKey(i.value) === twin); });
        seen[twin || key] = false;
        add({ id: key, action: "activate", value: key, name: entry.title, comment: place }, twin || key);
    });
    model.spaces.filter(function(s) {
        return s.id !== space && words.every(function(w) { return ("space " + s.name).toLowerCase().indexOf(w) >= 0; });
    }).slice(0, 2).forEach(function(s) {
        add({ id: "s:" + s.id, action: "space", value: s.id, name: s.name, comment: "Go to space" }, "space:" + s.id);
    });
    zen.forEach(function(i) {
        if (i.kind === "url") site(i);
        else search("search:" + i.text, i.text, i.past);
    });
    return items.slice(0, 10);
}

// --- Sliding between entries ---

// The list to slide through from one key to another: what lies between them is left out, so a far
// jump passes no more than one boundary. Super+Tab from the last to the first slides on, not back.
function neighbours(keys, from, to) {
    var a = keys.indexOf(from), b = keys.indexOf(to);
    if (keys.length > 2 && a === keys.length - 1 && b === 0) return [from, to];
    if (keys.length > 2 && a === 0 && b === keys.length - 1) return [to, from];
    if (a < 0 || b < 0) return [from, to];
    return keys.filter(function(k, i) { return i <= Math.min(a, b) || i >= Math.max(a, b); });
}

// Beyond either end the strip gives way less and less, up to an eighth of an entry.
function stretch(at, count) {
    var last = Math.max(0, count - 1);
    var over = at < 0 ? at : at > last ? at - last : 0;
    return Math.max(0, Math.min(last, at)) + 0.12 * over / (Math.abs(over) + 0.5);
}

// Where fingers lifted at a position and speed (entries per second) mean to go. A flick is enough
// to leave an entry, but never carries further than the next one.
function landing(at, speed, count) {
    var goal = Math.round(at + speed * 0.12);
    if (Math.abs(speed) > 1) goal = speed > 0 ? Math.max(goal, Math.ceil(at)) : Math.min(goal, Math.floor(at));
    goal = Math.max(Math.floor(at), Math.min(Math.ceil(at), goal));
    return Math.max(0, Math.min(count - 1, goal));
}

// One step of a critically damped spring towards 0. It takes over the speed of the fingers, less
// what would carry it past the goal.
function spring(distance, speed, seconds) {
    var stiffness = 17;
    if (distance * speed < 0) speed = Math.sign(speed) * Math.min(Math.abs(speed), stiffness * Math.abs(distance));
    var push = speed + stiffness * distance, fall = Math.exp(-stiffness * seconds);
    return { distance: (distance + push * seconds) * fall, speed: (speed - stiffness * push * seconds) * fall };
}

// Reads "hyprctl animations -j": how windows move, as {duration, curve} for a QML animation.
function motionOf(text) {
    try {
        var all = JSON.parse(text);
        var move = all[0].filter(function(a) { return a.name === "windowsMove"; })[0];
        var curve = all[1].filter(function(b) { return b.name === move.bezier; })[0];
        if (!move.overridden || !curve) return null;
        return { duration: move.enabled ? move.speed * 100 : 0, curve: [curve.X0, curve.Y0, curve.X1, curve.Y1, 1, 1] };
    } catch (e) {
        return null;
    }
}

if (typeof module !== "undefined") {
    module.exports = { insideFolder: insideFolder, canHold: canHold, sitesAround: sitesAround, orderWithout: orderWithout, motionOf: motionOf, sameApp: sameApp, putToSleep: putToSleep, wake: wake, closing: closing, remember: remember, lastClosedApp: lastClosedApp, restoreApp: restoreApp, followSites: followSites, likeliest: likeliest, parseLaunches: parseLaunches, launchPlan: launchPlan, adoptPins: adoptPins, mergeOrder: mergeOrder, build: build, layoutRows: layoutRows, moveKeys: moveKeys, range: range,
        hostOf: hostOf, looksLikeUrl: looksLikeUrl, matches: matches,
        startsWord: startsWord, launcherItems: launcherItems, neighbours: neighbours, stretch: stretch, landing: landing, spring: spring };
}
