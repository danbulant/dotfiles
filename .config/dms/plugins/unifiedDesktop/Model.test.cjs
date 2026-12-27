const test = require("node:test");
const assert = require("node:assert/strict");
const M = require("./Model.js");

const tab = (title, extra) => ({ title, url: "", space: "s1", split: null, ...extra });
const win = (address, workspace, extra) => ({ address, appId: "kitty", title: address, workspace, floating: false, ...extra });
const web = (extra = {}) => ({
  ready: true, activeSpace: "s1", spaces: [{ id: "s1", name: "One" }, { id: "s2", name: "Two" }],
  tabs: { t1: tab("one"), t2: tab("two"), t3: tab("three") }, folders: {},
  containers: { essentials: [], "pinned:s1": [], "tabs:s1": ["w:t1", "w:t2", "w:t3"], "pinned:s2": [], "tabs:s2": [] }, ...extra,
});
const shape = (rows) => rows.map((r) => (r.type === "split" ? r.members.join("+") : r.key));

test("applications keep their place while Zen reorders its tabs", () => {
  assert.deepEqual(M.mergeOrder(["w:1", "a:x", "w:2"], ["w:2", "w:1"], ["a:x"]), ["w:2", "a:x", "w:1"]);
});

test("new tabs follow their Zen neighbour and new applications go on top", () => {
  assert.deepEqual(M.mergeOrder(["w:1", "a:x"], ["w:1", "w:n"], ["a:x"]), ["w:1", "w:n", "a:x"]);
  assert.deepEqual(M.mergeOrder(["a:x", "w:1"], ["w:n", "w:1"], ["a:x"]), ["a:x", "w:n", "w:1"]);
  assert.deepEqual(M.mergeOrder(["w:1"], ["w:1"], ["a:y"]), ["a:y", "w:1"]);
  assert.deepEqual(M.mergeOrder(["w:gone", "a:gone", "w:1", "w:1"], ["w:1"], []), ["w:1"]);
});

test("windows sharing a workspace become one split row", () => {
  const m = M.build(web(), [win("0x1", "4"), win("0x2", "4"), win("0x3", "5")], "", { order: { "tabs:s1": ["a:0x3", "w:t1", "a:0x1", "a:0x2"] } }, "s1");
  assert.deepEqual(shape(M.layoutRows(m).tabs), ["a:0x3", "w:t1", "w:t2", "w:t3", "a:0x1+a:0x2"]);
});

test("a site attached to a window, and Zen's own split, join the same row", () => {
  const w = web({ tabs: { t1: tab("one", { split: "g" }), t2: tab("two", { split: "g" }), t3: tab("three") } });
  const m = M.build(w, [win("0x1", "4"), win("0xz", "4", { appId: "zen-beta" })], "0xz", { attach: { t1: "0x1" }, order: { "tabs:s1": ["w:t1"] } }, "s1");
  const rows = M.layoutRows(m).tabs;
  assert.equal(rows.filter((r) => r.type === "split").length, 1);
  assert.deepEqual(rows.find((r) => r.type === "split").members.slice().sort(), ["a:0x1", "w:t1", "w:t2"]);
  assert.equal(m.entries["a:0xz"], undefined, "the Zen window itself is never an entry");
});

test("floating windows are only listed when nothing else is on their workspace", () => {
  const m = M.build(web(), [win("0x1", "4"), win("0xd", "4", { floating: true }), win("0xf", "6", { floating: true })], "", {}, "s1");
  assert.equal(m.entries["a:0xd"], undefined);
  assert.ok(m.entries["a:0xf"]);
});

test("a pin takes the next window of its class, never one that was already listed", () => {
  const pin = { container: "essentials", name: "kitty", appId: "kitty", desktopId: "kitty", address: "" };
  const two = [win("0x1", "4"), win("0x2", "5")];
  const pins = M.adoptPins({ "p:kitty": pin }, two, {});
  assert.equal(pins["p:kitty"].address, "0x1");
  const m = M.build(web(), two, "", { pins }, "s1");
  assert.deepEqual(m.order.essentials, ["p:kitty"]);
  assert.ok(m.entries["a:0x2"]);

  const closed = M.adoptPins(pins, [win("0x2", "5")], { "0x1": {}, "0x2": {} });
  assert.equal(closed["p:kitty"].address, "");
  assert.equal(M.build(web(), [win("0x2", "5")], "", { pins: closed }, "s1").entries["p:kitty"].unloaded, true);
  assert.equal(M.adoptPins(closed, [win("0x2", "5"), win("0x3", "6")], { "0x2": {} })["p:kitty"].address, "0x3");
});

test("applications survive losing Zen, their space or their folder", () => {
  const layout = { apps: { "0x1": { space: "gone" } }, pins: { "p:x": { container: "folder:gone", name: "x", appId: "x" } } };
  let m = M.build(null, [win("0x1", "4")], "", layout, "s1");
  assert.deepEqual(shape(M.layoutRows(m).tabs), ["a:0x1"]);
  assert.deepEqual(shape(M.layoutRows(m).pinned), ["p:x"]);
  m = M.build(web(), [win("0x1", "4")], "", layout, "s2");
  assert.equal(m.space, "s2");
  assert.deepEqual(shape(M.layoutRows(m).tabs), ["a:0x1"]);
});

test("collapsed folders hide their rows but keep the count", () => {
  const w = web({ folders: { f1: { name: "Work", collapsed: true, space: "s1" } } });
  w.containers["pinned:s1"] = ["f:f1"]; w.containers["folder:f1"] = ["w:t3"]; w.containers["tabs:s1"] = ["w:t1", "w:t2"];
  const rows = M.layoutRows(M.build(w, [], "", {}, "s1"));
  assert.deepEqual(rows.pinned.map((r) => [r.type, r.count]), [["folder", 1]]);
  assert.deepEqual(rows.keys, ["w:t1", "w:t2"]);
});

test("moving keys updates the order and names a site neighbour for Zen", () => {
  const order = { "tabs:s1": ["w:1", "a:x", "w:2"], essentials: [] };
  const r = M.moveKeys(order, ["w:2"], "tabs:s1", "a:x", false);
  assert.deepEqual(r.order["tabs:s1"], ["w:1", "w:2", "a:x"]);
  assert.deepEqual(r.hint, { after: "w:1" });
  assert.deepEqual(M.moveKeys(order, ["w:2"], "tabs:s1", "w:1", false).hint, { before: "w:1" });
  assert.deepEqual(M.moveKeys(order, ["a:x"], "essentials", "", true).order, { "tabs:s1": ["w:1", "w:2"], essentials: ["a:x"] });
});

test("shift selection works in both directions", () => {
  assert.deepEqual(M.range(["a", "b", "c", "d"], "c", "a"), ["a", "b", "c"]);
  assert.deepEqual(M.range(["a", "b"], "gone", "b"), ["b"]);
});

test("URL detection leaves files and numbers to the other providers", () => {
  for (const yes of ["example.com", "https://a.b/c?d", "localhost:3000", "10.0.0.1/x", "about:config", "docs.rs/serde", "main.rs:8080"]) assert.ok(M.looksLikeUrl(yes), yes);
  for (const no of ["hyprland.lua", "3.14", "hello world", "kitty", "flake.nix", "", "https:"]) assert.ok(!M.looksLikeUrl(no), no);
});

test("host names are readable", () => {
  assert.equal(M.hostOf("https://user@www.example.com:8080/x?y"), "example.com:8080");
  assert.equal(M.hostOf("about:config"), "config");
});

test("the launcher leads with what Enter would do, then open tabs, then Zen's order", () => {
  const w = web({ tabs: { t1: tab("Hyprland", { url: "https://hypr.land/" }), t2: tab("two"), t3: tab("three") } });
  const m = M.build(w, [], "", {}, "s1");
  const zen = [
    { kind: "search", text: "hypr", heuristic: true },
    { kind: "url", url: "https://hypr.land/", title: "Hyprland" },
    { kind: "url", url: "https://wiki.hypr.land/", title: "Wiki" },
    { kind: "search", text: "hyprland config" },
    { kind: "search", text: "hypr", past: true },
  ];
  const items = M.launcherItems("hypr", false, zen, m, "", "s1");
  assert.deepEqual(items.map((i) => i.id), ["search", "w:t1", "https://wiki.hypr.land/", "search:hyprland config"]);
});

test("an address Zen completes comes before the search, unless its tab is open", () => {
  const zen = [{ kind: "url", url: "https://github.com/", title: "GitHub", heuristic: true }];
  const ids = (tabs) => M.launcherItems("gith", false, zen, M.build(web({ tabs }), [], "", {}, "s1"), "", "s1").map((i) => i.id);
  assert.deepEqual(ids({}), ["https://github.com/", "search"]);
  assert.deepEqual(ids({ t1: tab("GitHub", { url: "https://github.com" }) }), ["search", "w:t1"]);
});

test("a typed address is offered first and a list never exceeds the launcher's ten", () => {
  const m = M.build(web({ tabs: {} }), [], "", {}, "s1");
  const zen = Array.from({ length: 14 }, (_, i) => ({ kind: "url", url: "https://e.org/" + i, title: "" }));
  const items = M.launcherItems("e.org", true, zen, m, "", "s1");
  assert.equal(items.length, 10);
  assert.deepEqual(items.slice(0, 3).map((i) => [i.id, i.name]), [["open", "e.org"], ["search", "e.org"], ["https://e.org/0", "e.org/0"]]);
});

test("only a word start counts as an application match", () => {
  assert.equal(M.startsWord(["Visual Studio Code"], "stud"), true);
  assert.equal(M.startsWord(["Visual Studio Code"], "udio"), false);
});

test("a jump slides past one boundary, and round the end in the direction of travel", () => {
  const keys = ["a", "b", "c", "d"];
  assert.deepEqual(M.neighbours(keys, "a", "c"), ["a", "c", "d"]);
  assert.deepEqual(M.neighbours(keys, "c", "a"), ["a", "c", "d"]);
  assert.deepEqual(M.neighbours(keys, "d", "a"), ["d", "a"]);
  assert.deepEqual(M.neighbours(keys, "a", "d"), ["d", "a"]);
  assert.deepEqual(M.neighbours(["a", "b"], "b", "a"), ["a", "b"]);
  assert.deepEqual(M.neighbours(keys, "a", "elsewhere"), ["a", "elsewhere"]);
});

test("the strip follows exactly inside and gives way only a little outside", () => {
  assert.equal(M.stretch(1.3, 4), 1.3);
  for (const [at, edge] of [[-1, 0], [-50, 0], [4, 3], [50, 3]]) {
    const off = Math.abs(M.stretch(at, 4) - edge);
    assert.ok(off > 0 && off < 0.12, String(at));
  }
  assert.ok(M.stretch(-2, 4) < M.stretch(-1, 4));
});

test("lifted fingers land on the nearest entry, a flick on the next, never beyond the ends", () => {
  assert.equal(M.landing(1.4, 0, 4), 1);
  assert.equal(M.landing(1.6, 0, 4), 2);
  assert.equal(M.landing(1.1, 3, 4), 2);
  assert.equal(M.landing(0.9, -3, 4), 0);
  assert.equal(M.landing(1.1, 40, 4), 2);
  assert.equal(M.landing(3.2, 5, 4), 3);
  assert.equal(M.landing(-0.3, -5, 4), 0);
});

test("the spring arrives without overshooting, at any frame rate and speed", () => {
  for (const seconds of [1 / 144, 1 / 60, 1 / 30]) {
    for (const speed of [0, 5, -5, -60]) {
      let s = { distance: 0.6, speed };
      for (let t = 0; t < 0.8; t += seconds) {
        s = M.spring(s.distance, s.speed, seconds);
        assert.ok(s.distance > -1e-9, `${seconds} ${speed}`);
      }
      assert.ok(s.distance < 0.004, `${seconds} ${speed}`);
    }
  }
});

const US = "\x1f", RS = "\x1e";
const kitty = { program: "kitty", args: [], whole: true, folder: "/p", terminal: true, session: "", created: "" };
const saved = (space, extra) => ({ space, title: "t", name: "kitty", appId: "kitty", launch: kitty, group: "", ...extra });

test("a new session keeps applications in place, not running, with their splits", () => {
  const before = {
    order: { "tabs:s1": ["w:t1", "a:0x1", "w:t2", "a:0x2", "a:0x3", "a:0x4"], essentials: ["p:zed"] },
    apps: { "0x1": saved("s1"), "0x2": saved("s1", { group: "4" }), "0x3": saved("s1", { group: "4" }), "0x4": { space: "s1" }, "0x5": saved("s2") },
    pins: { "p:zed": { container: "essentials", name: "Zed", address: "0x9" } }, attach: { t1: "0x1", t3: "0x9" },
  };
  const layout = M.putToSleep(before, "n");
  const m = M.build(web(), [win("0x1", "1")], "", layout, "s1");
  assert.deepEqual(shape(M.layoutRows(m).tabs), ["a:0x1", "w:t1+s:n-1", "w:t2", "w:t3", "s:n-2+s:n-3"], "an address used again is another window");
  assert.equal(m.entries["s:n-1"].unloaded, true);
  assert.equal(m.spaceOf["s:n-5"], "s2");
  assert.equal(layout.pins["p:zed"].address, "");
  assert.deepEqual(Object.keys(M.putToSleep(layout, "o").asleep), Object.keys(layout.asleep), "what was not started stays for the next session");
});

test("a window takes the place of the saved application it was started from", () => {
  const layout = { order: { "tabs:s1": ["a:0x7", "w:t1", "s:n-1", "w:t2"] }, apps: { "0x7": { space: "s2" } }, asleep: { "n-1": saved("s1") }, attach: { t2: "s:n-1" } };
  const next = M.wake(layout, "n-1", "0x7");
  assert.deepEqual(next.order["tabs:s1"], ["w:t1", "a:0x7", "w:t2"]);
  assert.deepEqual([next.apps["0x7"].space, next.asleep, next.attach], ["s1", {}, { t2: "0x7" }]);
});

test("of several saved windows the one with the same title is meant", () => {
  const asleep = { a: saved("s1", { title: "A" }), b: saved("s1", { title: "B" }), z: saved("s1", { appId: "zed", title: "B" }) };
  assert.equal(M.likeliest(asleep, ["a", "b", "z"], { appId: "kitty", title: "B" }), "b");
  assert.equal(M.likeliest(asleep, ["a", "b", "z"], { appId: "kitty", title: "?" }), "a");
  assert.equal(M.likeliest(asleep, ["z"], { appId: "kitty", title: "B" }), "");
});

test("only arguments that will still work are kept", () => {
  const record = (pid, argv, more = ["/p", "", "", ""]) => [pid, ...more, ...argv, ""].join(US) + RS;
  const got = M.parseLaunches(
    record("1", ["kitty", "nu"], ["/home/x y", "1", "main", "17"]) +
    record("2", ["/nix/store/abc-zed/libexec/zed-editor", "zed-cli:///tmp/.x/socket"]) +
    record("3", ["/nix/store/abc-electron/electron --flag /nix/store/app.asar"]) +
    record("4", ["/nix/store/abc-mpv/bin/.mpv-wrapped", "/home/a b.mkv"]) +
    record("5", ["/home/x/venv/bin/python", "app.py"]));
  assert.deepEqual(got["1"], { program: "kitty", args: ["nu"], whole: true, folder: "/home/x y", terminal: true, session: "main", created: "17" });
  assert.deepEqual([got["2"].program, got["2"].args, got["2"].whole], ["zed-editor", [], false]);
  assert.deepEqual([got["3"].program, got["3"].args, got["3"].whole], ["electron", [], false]);
  assert.deepEqual([got["4"].program, got["4"].args], ["mpv", ["/home/a b.mkv"]]);

  assert.deepEqual(M.launchPlan(got["1"], ["kitty"]), { command: ["kitty", "nu"], folder: "/home/x y" });
  assert.deepEqual(M.launchPlan(got["2"], ["zeditor"]), { command: ["zeditor"], folder: "" });
  assert.equal(M.launchPlan(got["3"], null), null);
  assert.deepEqual(M.launchPlan(got["4"], ["mpv", "--player"]), { command: ["mpv", "/home/a b.mkv"], folder: "/p" });
  assert.deepEqual(M.launchPlan(got["5"], null), { command: ["/home/x/venv/bin/python", "app.py"], folder: "/p" });
});

test("arranging applications while Zen is closed keeps the places of its sites", () => {
  assert.deepEqual(M.orderWithout({ "tabs:s1": ["w:1", "s:a", "w:2", "a:gone"], "folder:f": ["w:3"] }, { "tabs:s1": ["a:new", "s:a"] }),
    { "tabs:s1": ["a:new", "w:1", "s:a", "w:2"], "folder:f": ["w:3"] });
});

test("panels take over how the compositor moves windows", () => {
  const text = (enabled) => JSON.stringify([[{ name: "windowsMove", overridden: true, bezier: "wind", enabled, speed: 5 }], [{ name: "wind", X0: 0.05, Y0: 0.9, X1: 0.1, Y1: 1.05 }]]);
  assert.deepEqual(M.motionOf(text(true)), { duration: 500, curve: [0.05, 0.9, 0.1, 1.05, 1, 1] });
  assert.equal(M.motionOf(text(false)).duration, 0);
  assert.equal(M.motionOf("ok"), null);
});

test("folders go anywhere among the pinned ones but inside themselves", () => {
  const model = { order: { "folder:a": ["w:1", "f:b"], "folder:b": ["f:c", "w:2"], "folder:c": [] } };
  assert.deepEqual(M.insideFolder(model, "a"), ["w:1", "f:b", "f:c", "w:2"]);
  assert.deepEqual(["folder:a", "folder:c", "tabs:s1", "essentials"].map((c) => M.canHold(model, c, "f:a")), [false, false, false, false]);
  assert.deepEqual(["folder:a", "pinned:s1", "tabs:s1"].map((c) => M.canHold(model, c, "f:c")), [true, true, false]);
  assert.equal(M.canHold(model, "tabs:s1", "w:1"), true);
});

test("closing sites around one leaves applications and other logins alone", () => {
  const site = (url, container = 0) => ({ url, container });
  const model = {
    space: "s1", spaceOf: { "w:p": "s1" }, order: { "tabs:s1": ["w:1", "a:0x1", "w:2", "w:3", "w:4"], "pinned:s1": ["w:p"] },
    entries: { "w:p": site("x"), "w:1": site("x"), "w:2": site("x"), "w:3": site("y"), "w:4": site("x", 2) },
  };
  const around = (key, which) => M.sitesAround(model, key, which);
  assert.deepEqual(around("w:2", "others"), ["w:1", "w:3", "w:4"]);
  assert.deepEqual([around("w:2", "above"), around("w:2", "below")], [["w:1"], ["w:3", "w:4"]]);
  assert.deepEqual(around("w:2", "duplicates"), ["w:1"]);
  assert.deepEqual(around("w:p", "below"), []);
});

const closeApp = (m, layout, key, at) => ({ ...layout, closed: M.remember(layout.closed, [M.closing(m, layout, m.order, key, at)]) });

test("a closed application returns to its place, also after its neighbours were closed and reopened", () => {
  const layout = { order: { "tabs:s1": ["w:t1", "a:0x1", "a:0x2", "w:t2"] }, apps: { "0x1": saved("s1"), "0x2": saved("s1") }, asleep: {}, pins: {}, attach: {}, closed: [] };
  const m = M.build(web(), [win("0x1", "1"), win("0x2", "2")], "", layout, "s1");
  const one = { ...closeApp(m, layout, "a:0x1", 1), apps: { "0x2": saved("s1") } };
  const m1 = M.build(web(), [win("0x2", "2")], "", one, "s1");
  const both = { ...closeApp(m1, one, "a:0x2", 2), apps: {} };
  const m2 = M.build(web(), [], "", both, "s1");
  const last = M.lastClosedApp(both.closed);
  assert.deepEqual([last.key, last.run], ["a:0x2", true]);
  const back = M.restoreApp(both, m2.order, last, "n");
  assert.equal(back.key, "s:n-2");
  assert.deepEqual(back.layout.order["tabs:s1"].slice(0, 3), ["w:t1", "s:n-2", "w:t2"]);
  assert.equal(back.layout.asleep["n-2"].launch, kitty);
  const woken = M.wake(back.layout, "n-2", "0x9");
  assert.deepEqual(woken.closed[0].order, ["w:t1", "a:0x1", "a:0x9", "w:t2", "w:t3"].filter(k => woken.closed[0].order.includes(k)));
  const again = M.restoreApp(woken, woken.order, M.lastClosedApp(woken.closed), "o");
  assert.deepEqual(again.layout.order["tabs:s1"].slice(0, 4), ["w:t1", "s:o-1", "a:0x9", "w:t2"]);
  assert.equal(M.lastClosedApp(again.layout.closed), null);
});

test("a removed pin comes back as one, and what cannot be started is not remembered", () => {
  const pin = { container: "essentials", name: "Zed", address: "" };
  const layout = { order: { essentials: ["p:a", "p:zed"] }, apps: { "0x1": { space: "s1" } }, asleep: {}, pins: { "p:a": { ...pin }, "p:zed": pin }, attach: {}, closed: [] };
  const m = M.build(web(), [win("0x1", "1")], "", layout, "s1");
  assert.deepEqual(closeApp(m, layout, "a:0x1", 1).closed, []);
  const without = { ...closeApp(m, layout, "p:zed", 1), pins: { "p:a": pin } };
  const back = M.restoreApp(without, { essentials: ["p:a", "w:e1"] }, M.lastClosedApp(without.closed), "n");
  assert.deepEqual([back.layout.order.essentials, back.layout.pins["p:zed"].name], [["p:a", "p:zed", "w:e1"], "Zed"]);
});

test("a reopened site returns between the applications it was between", () => {
  const layout = { order: { "tabs:s1": ["w:t1", "a:0x1", "w:t2", "a:0x2", "w:t3"] }, apps: { "0x1": saved("s1"), "0x2": saved("s1") }, asleep: {}, pins: {}, attach: { t2: "0x2" }, closed: [] };
  const windows = [win("0x1", "1"), win("0x2", "2")];
  const before = web(), m = M.build(before, windows, "", layout, "s1");
  const gone = web();
  delete gone.tabs.t2;
  gone.containers["tabs:s1"] = gone.containers["tabs:s1"].filter(k => k !== "w:t2");
  assert.equal(M.followSites(m, layout, before, web(), 1), null);
  const closed = M.followSites(m, layout, before, gone, 1);
  const after = { ...layout, closed: closed.closed };
  const m1 = M.build(gone, windows, "", after, "s1");
  const again = web();
  again.tabs.n2 = { ...again.tabs.t2, was: "t2" };
  delete again.tabs.t2;
  again.containers["tabs:s1"] = again.containers["tabs:s1"].map(k => k === "w:t2" ? "w:n2" : k);
  const back = M.followSites(m1, after, gone, again, 2);
  assert.deepEqual(back.back, [{ key: "w:n2", group: ["a:0x2", "w:n2"] }]);
  assert.deepEqual(M.build(again, windows, "", { ...after, order: back.order }, "s1").order["tabs:s1"], ["w:t1", "a:0x1", "w:n2", "a:0x2", "w:t3"]);
  assert.deepEqual(back.closed, []);
});
