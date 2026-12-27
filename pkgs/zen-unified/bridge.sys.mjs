// Lets the unified desktop sidebar (a Dux Shell plugin) drive Zen.
//
// Newline-delimited JSON over a Unix socket only this user can open. Nothing listens unless
// `unified-desktop on` has created the flag file, and Zen's own sidebar is hidden only while
// the shell is connected, so losing the shell always gives the normal browser back.
//
// Tabs stay ordinary tabs in one ordinary window. That keeps extensions, sessions and sync
// working, and lets Gecko throttle and discard them as usual.

import { setTimeout, clearTimeout, setInterval } from "resource://gre/modules/Timer.sys.mjs";

const lazy = {};
ChromeUtils.defineESModuleGetters(lazy, {
  ContextualIdentityService: "moz-src:///toolkit/components/contextualidentity/ContextualIdentityService.sys.mjs",
  ExtensionParent: "resource://gre/modules/ExtensionParent.sys.mjs",
  PrivateBrowsingUtils: "resource://gre/modules/PrivateBrowsingUtils.sys.mjs",
  SearchService: "moz-src:///toolkit/components/search/SearchService.sys.mjs",
  SessionStore: "moz-src:///browser/components/sessionstore/SessionStore.sys.mjs",
  TabUnloader: "moz-src:///browser/components/tabbrowser/TabUnloader.sys.mjs",
  ProvidersManager: "moz-src:///browser/components/urlbar/UrlbarProvidersManager.sys.mjs",
  UrlbarQueryContext: "chrome://browser/content/urlbar/UrlbarQueryContext.mjs",
  UrlbarShared: "chrome://browser/content/urlbar/UrlbarShared.mjs",
  UrlbarUtils: "moz-src:///browser/components/urlbar/UrlbarUtils.sys.mjs",
  ZenLittleWindow: "resource:///modules/zen/littlewindow/ZenLittleWindow.sys.mjs",
});

const PUSH_DELAY = 40;
const ICON_SIZE = 64;
const UNLOAD_CHECK_MS = 60_000;
const SHOWN_TIMEOUT_MS = 800;
const SHELL_TIMEOUT_MS = 4000; // after the start, for the shell to connect

// What Zen's URL bar asks, minus the parts the shell shows itself (open tabs, commands, tips).
const SUGGESTION_PROVIDERS = [
  "UrlbarProviderAutofill", "UrlbarProviderHistoryUrlHeuristic", "UrlbarProviderHeuristicFallback",
  "UrlbarProviderInputHistory", "UrlbarProviderPlaces", "UrlbarProviderSearchSuggestions",
];

// Zen's own sidebar is out of sight, so its keys and menus lead to the one of the shell.
const SIDEBAR_COMMANDS = [
  "cmd_zenToggleSidebar", "cmd_zenCompactModeToggle", "cmd_toggleCompactModeIgnoreHover", "cmd_zenCompactModeShowSidebar",
];

// Commands after which the icon picker and menus of Zen are no longer wanted. A click on the shell does
// not close them the way a click in Zen does.
const LEAVING_COMMANDS = ["activate", "space", "newTab", "reopen", "editUrl", "open", "icon", "nativeMenu"];
const POPUPS = ["PanelUI-zen-emojis-picker", "tabContextMenu", "zenFolderActions", "zenWorkspaceMoreActions"];

// Remembers what a page has shown in full screen.
const PAGE_ACTOR = {
  parent: { esModuleURI: "resource://unified-desktop/page.sys.mjs" },
  child: { esModuleURI: "resource://unified-desktop/page.sys.mjs", events: { "MozDOMFullscreen:Entered": {} } },
  messageManagerGroups: ["browsers"],
  allFrames: true,
  safeForUntrustedWebProcess: true, // nothing a page process sends is used, only that it did
};

const TAB_EVENTS = [
  "TabOpen", "TabClose", "TabSelect", "TabMove", "TabAttrModified", "TabPinned", "TabUnpinned",
  "TabAddedToEssentials", "TabRemovedFromEssentials", "TabGrouped", "TabUngrouped",
  "TabGroupCreate", "TabGroupRemoved", "TabGroupMoved", "TabGroupUpdate", "TabGroupCollapse",
  "TabGroupExpand", "TabBrowserDiscarded", "TabBrowserInserted", "TabHide", "TabShow",
  "ZenTabIconChanged", "ZenTabLabelChanged", "ZenFolderRenamed", "ZenSplitViewTabsSplit",
  "ZenTabRemovedFromSplit", "ZenWorkspacesUIUpdate", "ZenWorkspaceDataChanged", "GlanceClose",
];

// Keeps the toolbars laid out and technically visible, because extension popups and the URL bar
// anchor to them, and Gecko will not open a popup on a hidden button. The URL bar sits in the
// toolbox with Zen's single toolbar and in the navbar wrapper with the separate one.
const BARS = ":is(#navigator-toolbox, #zen-appcontent-navbar-wrapper)";
const CHROME_CSS = `
  :root[unified-desktop] ${BARS} {
    position: fixed !important; inset: 0 auto auto 0 !important; margin: 0 !important; transform: none !important;
    translate: var(--unified-x, 0) var(--unified-y, 0) !important;
    opacity: 0 !important; pointer-events: none !important; z-index: -1 !important;
  }
  :root[unified-desktop] #navigator-toolbox { width: 240px !important; height: 100% !important; }
  :root[unified-desktop] #zen-appcontent-navbar-wrapper { width: 100% !important; }
  :root[unified-desktop] ${BARS}:has(#urlbar:is([breakout-extend], [zen-floating-urlbar])) {
    opacity: 1 !important; z-index: 1000 !important; visibility: hidden !important;
    & :not(#urlbar, #urlbar *) { visibility: hidden !important; }
    & #urlbar { visibility: visible !important; pointer-events: auto !important; }
  }
  :root[unified-desktop] :is(#zen-sidebar-splitter, #zen-toast-container .zen-background-tab-toast) {
    display: none !important;
  }
  /* Zen's site menu and the popups of unpinned extensions hang from it; on some pages Zen hides it. */
  :root[unified-desktop] #zen-site-data-icon-button { display: flex !important; }
  :root[unified-desktop] #zen-tabbox-wrapper { margin: 0 !important; }
  :root[unified-desktop] #zen-tabbox-wrapper browser { border-radius: 0 !important; }
`;

function env(name) {
  return Services.env.exists(name) ? Services.env.get(name) : "";
}

function file(...parts) {
  const f = Cc["@mozilla.org/file/local;1"].createInstance(Ci.nsIFile);
  f.initWithPath(parts[0]);
  for (const part of parts.slice(1)) {
    f.append(part);
  }
  return f;
}

function stateFlag() {
  const base = env("XDG_STATE_HOME") || PathUtils.join(env("HOME"), ".local", "state");
  return file(PathUtils.join(base, "unified-desktop", "enabled"));
}

/** One shell connection: line framing on top of a socket transport. */
class Client {
  #input = "";
  #decoder = new TextDecoder();

  constructor(transport, onMessage, onClose) {
    this.onMessage = onMessage;
    this.onClose = onClose;
    this.transport = transport;
    this.out = transport.openOutputStream(0, 0, 0xffffffff);
    this.in = transport.openInputStream(0, 0, 0).QueryInterface(Ci.nsIAsyncInputStream);
    this.binaryOut = Cc["@mozilla.org/binaryoutputstream;1"].createInstance(Ci.nsIBinaryOutputStream);
    this.binaryOut.setOutputStream(this.out);
    this.#wait();
  }

  #wait() {
    this.in.asyncWait(this, 0, 0, Services.tm.mainThread);
  }

  onInputStreamReady(stream) {
    let available;
    try {
      available = stream.available();
    } catch {
      this.close();
      return;
    }
    const reader = Cc["@mozilla.org/binaryinputstream;1"].createInstance(Ci.nsIBinaryInputStream);
    reader.setInputStream(stream);
    this.#input += this.#decoder.decode(new Uint8Array(reader.readByteArray(available)), { stream: true });
    const lines = this.#input.split("\n");
    this.#input = lines.pop();
    for (const line of lines) {
      if (!line.trim()) {
        continue;
      }
      try {
        this.onMessage(JSON.parse(line));
      } catch (e) {
        console.error("unified-desktop:", e);
        this.send({ type: "error", message: String(e) });
      }
    }
    this.#wait();
  }

  send(message) {
    try {
      this.binaryOut.writeByteArray(new TextEncoder().encode(JSON.stringify(message) + "\n"));
    } catch {
      this.close();
    }
  }

  close() {
    if (!this.transport) {
      return;
    }
    this.transport.close(Cr.NS_OK);
    this.transport = null;
    this.onClose(this);
  }
}

class nsBridge {
  #server = null;
  #client = null;
  #host = null;
  #pushTimer = null;
  #lastState = "";
  #icons = new Map(); // icon URL -> promise of {id, path}, or that object once converted
  #iconDir = "";
  #pageDir = "";
  #pages = new Map(); // tab id -> {path, width} of its last picture
  #sentIcons = new Set();
  #nextIcon = 1;
  #hiddenSince = 0;
  #parkedTab = null;
  #idleMinutes = 20;
  #query = null;
  #menuClosed = 0; // when Zen's site menu last closed
  #menuListener = event => {
    if (event.target === event.currentTarget) {
      this.#menuClosed = Date.now();
    }
  };
  #extensionTimer = null;
  #lastExtensions = "";
  #listener = () => this.push();
  #extensionListener = () => this.#pushExtensions();
  #fullscreen = null; // promise of the change a switch between tabs causes
  #selectListener = event => this.#followFullscreen(event.currentTarget, event.target, event.detail.previousTab);
  #commandListener = event => {
    if (SIDEBAR_COMMANDS.includes(event.target.id)) {
      this.#client?.send({ type: "toggleSidebar" });
      event.preventDefault();
      event.stopImmediatePropagation();
    } else if (event.target.id === "cmd_zenExpand") {
      this.#client?.send({ type: "expand" }); // Zen itself knows only of its own glances
    }
  };
  #links = new Map(); // on their way to be shown, by the number the shell knows them by
  #lastLink = 0;
  #startedAt = 0;

  init() {
    Services.obs.addObserver(this, "browser-delayed-startup-finished");
    Services.obs.addObserver(this, "domwindowclosed");
    Services.obs.addObserver(this, "quit-application");
    setInterval(() => this.#unloadIdle(), UNLOAD_CHECK_MS);
  }

  observe(subject, topic) {
    if (topic === "quit-application") {
      this.stop();
    } else if (topic === "domwindowclosed") {
      if (subject === this.#host) {
        this.#host = null;
        this.push();
      }
    } else {
      // Picks up `unified-desktop on` and `off` without restarting the browser.
      subject.addEventListener("activate", () => this.sync());
      this.sync();
      this.push();
    }
  }

  sync() {
    if (stateFlag().exists()) {
      this.start();
    } else {
      this.stop();
    }
  }

  start() {
    const runtime = env("XDG_RUNTIME_DIR");
    if (this.#server || !runtime) {
      return;
    }
    this.#suggestByDefault(true);
    this.#startedAt = Date.now();
    lazy.ZenLittleWindow.open = options => this.#openLittle(options ?? {});
    ChromeUtils.registerWindowActor("UnifiedDesktop", PAGE_ACTOR);
    const dir = file(runtime, "unified-desktop");
    if (!dir.exists()) {
      dir.create(Ci.nsIFile.DIRECTORY_TYPE, 0o700);
    }
    this.#iconDir = this.#emptyDir("icons");
    this.#pageDir = this.#emptyDir("pages");
    this.#icons.clear();
    this.#pages.clear();
    const socket = file(runtime, "unified-desktop", "zen.sock");
    if (socket.exists()) {
      // Left over from a crash. A second live profile takes over, and the shell follows it.
      socket.remove(false);
    }
    this.#server = Cc["@mozilla.org/network/server-socket;1"].createInstance(Ci.nsIServerSocket);
    this.#server.initWithFilename(socket, 0o600, -1);
    this.#server.asyncListen({
      onSocketAccepted: (_server, transport) => {
        this.#client?.close();
        this.#lastState = this.#lastExtensions = "";
        this.#sentIcons.clear();
        this.#client = new Client(transport, m => this.#handle(m), c => this.#disconnected(c));
        this.push();
        this.#pushExtensions();
      },
      onStopListening: () => {},
    });
  }

  // Little Zen is a separate window for a quick look, by default at every link from another
  // application. The shell has its glance for that, and its launcher for one that is only a URL bar.
  // Callers want a window, or null if there will be none.
  #openLittle(options) {
    const { openerWindow, url, triggeringPrincipal, userContextId } = options;
    const original = () => Object.getPrototypeOf(lazy.ZenLittleWindow).open.call(lazy.ZenLittleWindow, options);
    const host = this.host;
    if (!host || (openerWindow && lazy.PrivateBrowsingUtils.isWindowPrivate(openerWindow))) {
      return original();
    }
    if (!this.#client) {
      if (Date.now() - this.#startedAt > SHELL_TIMEOUT_MS) {
        return original();
      }
      setTimeout(() => this.#openLittle(options), 200); // a link that started Zen is ahead of the shell
      return host;
    }
    if (url) {
      this.#links.set(++this.#lastLink, { uri: Services.io.newURI(url), triggeringPrincipal, userContextId });
      this.#client.send({ type: "link", link: this.#lastLink });
    } else {
      this.#client.send({ type: "launcher" });
    }
    return host;
  }

  #emptyDir(name) {
    const dir = file(env("XDG_RUNTIME_DIR"), "unified-desktop", name);
    if (dir.exists()) {
      dir.remove(true);
    }
    dir.create(Ci.nsIFile.DIRECTORY_TYPE, 0o700);
    return dir.path;
  }

  // Zen ships with search engine suggestions off. The launcher is meant to have them, so change the
  // default while this runs; a choice made in Zen's settings still wins, and nothing is saved.
  #suggestByDefault(on) {
    Services.prefs.getDefaultBranch("").setBoolPref("browser.search.suggest.enabled", on);
  }

  stop() {
    if (this.#server) {
      this.#suggestByDefault(false);
      delete lazy.ZenLittleWindow.open; // uncovers the original
      ChromeUtils.unregisterWindowActor("UnifiedDesktop");
      this.#emptyDir("pages");
    }
    this.#client?.close();
    this.#server?.close();
    this.#server = null;
  }

  #disconnected(client) {
    if (this.#client !== client) {
      return;
    }
    this.#client = null;
    this.#hiddenSince = 0;
    this.#unwatch(this.#host);
    this.#setChrome(this.#host, false);
    this.#host = null;
  }

  // The window that shows tabs for the sidebar: the first synced, non-private one.
  get host() {
    if (this.#host && !this.#host.closed) {
      return this.#host;
    }
    this.#host = null;
    for (const win of Services.wm.getEnumerator("navigator:browser")) {
      if (win.gBrowserInit?.delayedStartupFinished && !win.closed && win.gZenWorkspaces?.workspaceEnabled &&
          !win.gZenWorkspaces.privateWindowOrDisabled && !win.gZenLittleWindow) {
        this.#host = win;
        this.#setChrome(win, true);
        this.#watch(win);
        break;
      }
    }
    return this.#host;
  }

  #watch(win) {
    for (const event of TAB_EVENTS) {
      win.addEventListener(event, this.#listener, true);
    }
    win.unifiedProgress = { onLocationChange: this.#listener, onStateChange: this.#listener };
    win.gBrowser.addProgressListener(win.unifiedProgress);
    // Extension buttons change their badge and icon in place.
    win.unifiedButtons = new win.MutationObserver(this.#extensionListener);
    win.unifiedButtons.observe(win.document.getElementById("nav-bar"), {
      subtree: true, childList: true, attributeFilter: ["badge", "style", "disabled"],
    });
    win.addEventListener("TabSelect", this.#extensionListener);
    win.addEventListener("TabSelect", this.#selectListener, true);
    win.addEventListener("command", this.#commandListener, true);
    // So does the field for a new name.
    win.gZenTabRenamer.start = ({ target }) => {
      const tab = target.id === "context_zen-edit-tab-title" ? win.TabContextMenu.contextTab : target.closest(".tabbrowser-tab");
      const group = target.closest(".tab-group-label")?.group;
      const key = tab ? "w:" + tab.id : group ? "f:" + group.id : "space:" + win.gZenWorkspaces.activeWorkspace;
      this.push();
      this.#client?.send({ type: "rename", key });
    };
    // Zen applies its saved setting some time after the start.
    const root = win.document.documentElement;
    win.unifiedCompact = new win.MutationObserver(() => {
      if (root.getAttribute("zen-compact-mode") !== "true") {
        win.unifiedWasCompact = false;
        root.setAttribute("zen-compact-mode", "true");
      }
    });
    win.unifiedCompact.observe(root, { attributeFilter: ["zen-compact-mode"] });
  }

  #unwatch(win) {
    if (!win || win.closed || !win.unifiedProgress) {
      return;
    }
    for (const event of TAB_EVENTS) {
      win.removeEventListener(event, this.#listener, true);
    }
    win.gBrowser.removeProgressListener(win.unifiedProgress);
    delete win.unifiedProgress;
    win.unifiedButtons.disconnect();
    win.unifiedCompact.disconnect();
    delete win.gZenTabRenamer.start; // uncovers the original
    win.removeEventListener("TabSelect", this.#extensionListener);
    win.removeEventListener("TabSelect", this.#selectListener, true);
    win.removeEventListener("command", this.#commandListener, true);
  }

  #setChrome(win, on) {
    if (!win || win.closed) {
      return;
    }
    const uri = Services.io.newURI("data:text/css," + encodeURIComponent(CHROME_CSS));
    const sheet = win.windowUtils.USER_SHEET;
    win.windowUtils.removeSheet(uri, sheet);
    const root = win.document.documentElement;
    // Attributes, not prefs: a crash must not leave the profile in compact mode.
    if (on) {
      win.windowUtils.loadSheet(uri, sheet);
      win.unifiedWasCompact = root.getAttribute("zen-compact-mode") === "true";
    }
    root.toggleAttribute("unified-desktop", on);
    root.setAttribute("zen-compact-mode", String(on || !!win.unifiedWasCompact));
    win.dispatchEvent(new win.CustomEvent("ZenCompactMode:LayoutUpdate"));
  }

  // --- State -------------------------------------------------------------------------------

  push() {
    if (!this.#client || this.#pushTimer) {
      return;
    }
    this.#pushTimer = setTimeout(() => {
      this.#pushTimer = null;
      if (!this.#client) {
        return;
      }
      const state = JSON.stringify(this.#snapshot());
      if (state !== this.#lastState) {
        this.#lastState = state;
        this.#client.send({ type: "state", state: JSON.parse(state) });
      }
    }, PUSH_DELAY);
  }

  #snapshot() {
    const win = this.host;
    if (!win) {
      return { ready: false };
    }
    const { gBrowser, gZenWorkspaces } = win;
    const tabs = {};
    const folders = {};
    const containers = { essentials: [] };

    const addTab = (tab, extra) => {
      if (!tab.id || tab.closing || tab.hasAttribute("zen-empty-tab") || tab.hasAttribute("zen-glance-tab")) {
        return null;
      }
      const split = tab.group?.hasAttribute("split-view-group") ? tab.group.id : null;
      const glance = tab.querySelector(".tabbrowser-tab[zen-glance-tab]");
      const uri = this.#uriOf(tab);
      tabs[tab.id] = {
        title: tab.zenStaticLabel || tab.label,
        url: uri,
        icon: this.#iconId(win, tab),
        unloaded: tab.hasAttribute("pending"),
        busy: tab.hasAttribute("busy"),
        audible: tab.hasAttribute("soundplaying"),
        muted: tab.hasAttribute("muted"),
        attention: tab.hasAttribute("attention"),
        essential: tab.hasAttribute("zen-essential"),
        pinned: tab.pinned,
        container: Number(tab.getAttribute("usercontextid")) || 0,
        strayed: tab.hasAttribute("zen-pinned-changed"), // a pinned tab that is not on its own page
        fullscreen: !!tab.unifiedFullscreen && !tab.hasAttribute("pending"), // will be when it is selected
        split,
        was: tab.unifiedWas, // its id before it was closed and reopened
        glance: glance ? { title: glance.label, url: this.#uriOf(glance), icon: this.#iconId(win, glance) } : null,
        ...extra,
      };
      return "w:" + tab.id;
    };

    const walk = (nodes, space, out) => {
      for (const node of nodes) {
        if (gBrowser.isTab(node)) {
          const key = addTab(node, { space });
          key && out.push(key);
        } else if (node.isZenFolder) {
          folders[node.id] = { name: node.label, collapsed: !!node.collapsed, space, icon: this.#iconName(node.iconURL) };
          out.push("f:" + node.id);
          walk(node.allItems, space, (containers["folder:" + node.id] = []));
        } else if (gBrowser.isTabGroup(node)) {
          walk(node.tabs, space, out);
        }
      }
    };

    walk(gZenWorkspaces.getCurrentEssentialsContainer()?.children ?? [], null, containers.essentials);
    const spaces = gZenWorkspaces.getWorkspaces().map(space => {
      // A locked space hides its tabs until Zen's own unlock prompt has been answered.
      const locked = !!gZenWorkspaces.isSpaceLocked(space.uuid);
      const element = locked ? null : gZenWorkspaces.workspaceElement(space.uuid);
      walk(element?.pinnedTabsContainer?.children ?? [], space.uuid, (containers["pinned:" + space.uuid] = []));
      walk(element?.tabsContainer?.children ?? [], space.uuid, (containers["tabs:" + space.uuid] = []));
      const last = locked ? null : gZenWorkspaces.lastSelectedWorkspaceTabs[space.uuid];
      return {
        id: space.uuid, name: space.name, icon: this.#iconName(space.icon), locked,
        container: space.containerTabId || 0,
        last: last?.isConnected && !last.hasAttribute("zen-empty-tab") ? last.id : null, // what going there shows
      };
    });

    const selected = this.#parkedTab ?? win.gZenGlanceManager.getTabOrGlanceParent(gBrowser.selectedTab);
    return {
      ready: true,
      engine: this.#engineName(),
      identities: this.#identities(),
      spaces,
      activeSpace: gZenWorkspaces.activeWorkspace,
      selected: selected?.hasAttribute("zen-empty-tab") ? null : (selected?.id ?? null),
      parked: !!this.#parkedTab,
      canGoBack: gBrowser.canGoBack,
      canGoForward: gBrowser.canGoForward,
      containers,
      tabs,
      folders,
    };
  }

  #uriOf(tab) {
    if (tab.linkedPanel) {
      return tab.linkedBrowser.currentURI?.spec ?? "";
    }
    // Never touch linkedBrowser of a lazy tab beyond this: it could insert the browser.
    return lazy.SessionStore.getLazyTabValue(tab, "url") || "";
  }

  #iconName(icon = "") {
    // Zen ships its icons as chrome:// SVGs the shell cannot load, but the names map to symbols.
    if (icon.includes("/")) {
      return "zen:" + icon.split("/").pop().replace(/\.svg.*$/, "");
    }
    return icon;
  }

  #identities() {
    if (!Services.prefs.getBoolPref("privacy.userContext.enabled", false)) {
      return [];
    }
    const service = lazy.ContextualIdentityService;
    return service.getPublicIdentities().map(({ userContextId }) => ({ id: userContextId, name: service.getUserContextLabel(userContextId) }));
  }

  #engineName() {
    // Resolves once per connection; the search service initialises asynchronously.
    if (this.engine === undefined) {
      this.engine = "";
      lazy.SearchService.getDefault().then(engine => {
        this.engine = engine?.name ?? "";
        this.push();
      }, console.error);
    }
    return this.engine;
  }

  // Favicons travel once each, as paths to small PNGs in the private runtime directory; Qt
  // cannot decode every format sites use.
  #iconId(win, tab) {
    const url = tab.getAttribute("image") || win.gBrowser.getIcon(tab);
    if (!url) {
      return "";
    }
    const known = this.#icons.get(url);
    if (!known) {
      this.#icon(win, url).then(() => this.push());
    }
    return known?.id ? this.#sendIcon(known) : "";
  }

  // Resolves to {id, path}; both stay empty when the image cannot be read.
  async #icon(win, url) {
    if (!this.#icons.has(url)) {
      this.#icons.set(url, this.#convertIcon(win, url).then(
        path => ({ id: "i" + this.#nextIcon++, path }),
        () => ({ id: "", path: "" }),
      ));
    }
    const icon = await this.#icons.get(url);
    this.#icons.set(url, icon);
    return icon;
  }

  #sendIcon({ id, path }) {
    if (id && !this.#sentIcons.has(id)) {
      this.#sentIcons.add(id);
      this.#client?.send({ type: "icon", id, path });
    }
    return id;
  }

  async #convertIcon(win, url) {
    const image = new win.Image();
    image.src = url;
    await image.decode();
    const canvas = win.document.createElementNS("http://www.w3.org/1999/xhtml", "canvas");
    canvas.width = canvas.height = ICON_SIZE;
    canvas.getContext("2d").drawImage(image, 0, 0, ICON_SIZE, ICON_SIZE);
    const blob = await new Promise(resolve => canvas.toBlob(resolve, "image/png"));
    // Qt caches images by path, so names must not repeat across browser runs.
    const path = PathUtils.join(this.#iconDir, `${Date.now()}-${Math.random().toString(36).slice(2, 8)}.png`);
    await IOUtils.write(path, new Uint8Array(await blob.arrayBuffer()));
    return path;
  }

  // --- Commands ----------------------------------------------------------------------------

  #handle(message) {
    const win = this.host;
    if (!win) {
      return;
    }
    const handler = this["cmd_" + message.cmd];
    if (typeof handler !== "function") {
      throw new Error("Unknown command " + message.cmd);
    }
    // Input on the sidebar never reaches Gecko, which would take the user for idle after a few minutes and
    // save the session only once an hour.
    Cc["@mozilla.org/widget/useridleservice;1"].getService(Ci.nsIUserIdleServiceInternal).resetIdleTimeOut(0);
    if (LEAVING_COMMANDS.includes(message.cmd)) {
      POPUPS.forEach(id => win.document.getElementById(id)?.hidePopup?.());
    }
    Promise.resolve(handler.call(this, win, message)).catch(e => {
      console.error("unified-desktop:", message.cmd, e);
      this.#client?.send({ type: "error", message: `${message.cmd}: ${e}` });
    }).finally(() => setTimeout(() => this.push(), 300)); // not all of Zen's changes come with an event
    this.push();
  }

  #tab(win, id) {
    const tab = id ? win.document.getElementById(id) : null;
    return tab && win.gBrowser.isTab(tab) ? tab : null;
  }

  #tabs(win, ids, folders) {
    return (ids ?? []).map(id => this.#tab(win, id) ?? (folders ? this.#folder(win, id) : null)).filter(Boolean);
  }

  #folder(win, id) {
    const folder = win.document.getElementById(id);
    return folder?.isZenFolder ? folder : null;
  }

  // The shell finds the compositor window by looking for this title.
  async cmd_identify(win, { token }) {
    const title = win.document.title;
    win.document.title = token;
    await new Promise(resolve => setTimeout(resolve, 400));
    if (win.document.title === token) {
      win.document.title = title;
      win.gBrowser.updateTitlebar();
    }
  }

  cmd_config(_win, { idleMinutes }) {
    this.#idleMinutes = Number(idleMinutes) || 0;
  }

  // Compositor visibility. Gecko pauses rendering on its own; this drives idle unloading.
  cmd_visible(win, { on }) {
    if (on) {
      this.#hiddenSince = 0;
      this.#unpark(win);
    } else if (!this.#hiddenSince) {
      this.#hiddenSince = Date.now();
    }
  }

  // report: say when the tab is on screen.
  async cmd_activate(win, { id, report }) {
    const tab = this.#tab(win, id);
    if (!tab) {
      return;
    }
    this.#parkedTab = null;
    const space = tab.getAttribute("zen-workspace-id");
    if (space && !tab.hasAttribute("zen-essential") && space !== win.gZenWorkspaces.activeWorkspace) {
      win.gZenWorkspaces.lastSelectedWorkspaceTabs[space] = tab;
      await win.gZenWorkspaces.changeWorkspaceWithID(space);
    }
    win.gBrowser.selectedTab = tab;
    win.focus();
    if (report) {
      await this.#fullscreen;
      await this.#reportShown(win, report);
    }
  }

  // Full screen belongs to the window, and Gecko ends that of a page when another tab is selected. To
  // the shell every tab is on its own, so each one gets back what it had.
  #followFullscreen(win, tab, previous) {
    const ofPage = !!win.document.fullscreenElement;
    if (previous && !previous.closing) {
      previous.unifiedFullscreen ||= ofPage ? "page" : win.fullScreen ? "window" : null;
    }
    if (!ofPage && win.fullScreen && tab.unifiedFullscreen !== "window") {
      win.fullScreen = false;
    }
    this.#fullscreen = this.#changeFullscreen(win, tab, ofPage).catch(e => console.error("unified-desktop:", e));
  }

  async #changeFullscreen(win, tab, ofPage) {
    const until = async (test, ms) => {
      for (const end = Date.now() + ms; !test() && Date.now() < end; ) {
        await new Promise(resolve => setTimeout(resolve, 10));
      }
      return test();
    };
    const wanted = tab.unifiedFullscreen;
    if (ofPage || !wanted) {
      await until(() => !win.fullScreen && !win.document.fullscreenElement, 400);
    }
    if (!wanted) {
      return;
    }
    if (win.gBrowser.selectedTab === tab && !tab.closing) {
      if (wanted === "window") {
        win.fullScreen = true;
      } else if (await until(() => Services.focus.activeWindow === win, 400)) {
        const page = tab.linkedBrowser.unifiedFullscreenPage?.deref();
        if (await page?.enter()) {
          await until(() => win.document.fullscreenElement, 400);
          win.PointerlockFsWarning?.close("fullscreen-warning"); // the user has seen it the first time
        }
      }
      await until(() => win.fullScreen, 400);
      tab.unifiedFullscreen = null;
      this.push();
    }
  }

  // A hidden window gets no animation frames, so this also waits for the compositor to show it.
  async #reportShown(win, token) {
    const painted = (async () => {
      if (win.gBrowser._switcher) {
        await new Promise(resolve => win.addEventListener("TabSwitchDone", resolve, { once: true }));
      }
      for (let i = 0; i < 2; i++) {
        await new Promise(resolve => win.requestAnimationFrame(resolve));
      }
    })();
    await Promise.race([painted, new Promise(resolve => setTimeout(resolve, SHOWN_TIMEOUT_MS))]);
    this.#client?.send({ type: "shown", token });
  }

  // --- Pictures of pages -------------------------------------------------------------------

  // All sites share one window, so the shell slides pictures of the others past it. Only loaded
  // tabs are drawn: a picture must never load a page. While a split makes the window narrower than
  // the width a tab will have, an earlier picture of the right width is the better one.
  async cmd_pages(win, { ids, widths }) {
    const { width } = win.gBrowser.tabpanels.getBoundingClientRect();
    for (const [id, { path }] of this.#pages) {
      if (!this.#tab(win, id)) {
        this.#pages.delete(id);
        IOUtils.remove(path, { ignoreAbsent: true });
      }
    }
    const done = new Set();
    await Promise.all(this.#tabs(win, ids).map(async tab => {
      const panes = this.#panes(win, tab).filter(pane => pane.tab.linkedPanel && !pane.tab.hasAttribute("pending"));
      if (!panes.length || done.has(panes[0].tab)) {
        return;
      }
      done.add(panes[0].tab);
      const fits = have => Math.abs(have - widths[ids.indexOf(tab.id)]) < 8;
      if (!fits(width) && fits(this.#pages.get(tab.id)?.width)) {
        return;
      }
      const path = await this.#drawPage(win, panes);
      const members = panes.map(pane => pane.tab.id);
      const old = new Set(members.map(id => this.#pages.get(id)?.path).filter(Boolean));
      members.forEach(id => this.#pages.set(id, { path, width }));
      this.#client?.send({ type: "page", ids: members, path });
      // The shell may be reading the previous one right now.
      setTimeout(() => old.forEach(p => IOUtils.remove(p, { ignoreAbsent: true })), 2000);
    }));
  }

  // Where Zen puts a tab, or every tab of its split, as fractions of the window.
  #panes(win, tab) {
    const split = win.gZenViewSplitter._data.find(data => data.tabs.includes(tab));
    const panes = (split?.tabs ?? []).map(t => {
      const at = win.gZenViewSplitter.getSplitNodeFromTab(t)?.positionToRoot;
      return at && { tab: t, x: at.left / 100, y: at.top / 100, width: 1 - (at.left + at.right) / 100, height: 1 - (at.top + at.bottom) / 100 };
    });
    return panes.length && panes.every(Boolean) ? panes : [{ tab, x: 0, y: 0, width: 1, height: 1 }];
  }

  async #drawPage(win, panes) {
    const { width, height } = win.gBrowser.tabpanels.getBoundingClientRect();
    const scale = win.devicePixelRatio;
    const canvas = win.document.createElementNS("http://www.w3.org/1999/xhtml", "canvas");
    canvas.width = Math.round(width * scale);
    canvas.height = Math.round(height * scale);
    const context = canvas.getContext("2d", { alpha: false });
    await Promise.all(panes.map(async pane => {
      const browser = pane.tab.linkedBrowser;
      const color = win.getComputedStyle(browser).backgroundColor;
      const page = await browser.browsingContext.currentWindowGlobal.drawSnapshot(null, scale, color);
      // Toolbars above a page, such as the one on localhost, push it down.
      const above = Math.max(0, height - browser.getBoundingClientRect().height) * scale * (pane.height === 1);
      const [x, y, w, h] = [pane.x * canvas.width, pane.y * canvas.height, pane.width * canvas.width, pane.height * canvas.height].map(Math.round);
      context.save();
      context.beginPath();
      context.rect(x, y, w, h);
      context.clip();
      context.fillStyle = color;
      context.fillRect(x, y, w, h);
      context.drawImage(page, x, y + Math.round(above));
      context.restore();
      page.close();
    }));
    const blob = await new Promise(resolve => canvas.toBlob(resolve, "image/jpeg", 0.92));
    const path = PathUtils.join(this.#pageDir, `${Date.now()}-${Math.random().toString(36).slice(2, 8)}.jpg`);
    await IOUtils.write(path, new Uint8Array(await blob.arrayBuffer()));
    return path;
  }

  // Zen's own rule for pinned tabs and essentials: closing unloads and resets, never removes.
  async cmd_close(win, { ids, remove }) {
    const tabs = this.#tabs(win, ids);
    const kept = remove ? [] : tabs.filter(t => t.pinned);
    const gone = tabs.filter(t => !kept.includes(t));
    if (kept.length) {
      const event = new win.Event("close");
      await win.gZenPinnedTabManager.onCloseTabShortcut(event, kept, { noClose: true });
    }
    if (gone.length === 1) {
      win.gBrowser.removeTab(gone[0], { animate: false });
    } else if (gone.length) {
      win.gBrowser.removeTabs(gone, { animate: false });
    }
  }

  async cmd_closeGlance(win) {
    await win.gZenGlanceManager.closeGlance({ onTabClose: true });
  }

  async cmd_unload(win, { ids }) {
    await win.gBrowser.explicitUnloadTabs(this.#tabs(win, ids));
  }

  // typed: what the user entered to get this address, so that it ranks higher next time.
  // link: the number of one the shell was told about, instead of text.
  // report: the shell shows the new tab in a glance and has to know which it is.
  async cmd_open(win, { text, background, space, glance, typed, link, report }) {
    if (space && space !== win.gZenWorkspaces.activeWorkspace) {
      await win.gZenWorkspaces.changeWorkspaceWithID(space);
    }
    if (link) {
      const { uri, triggeringPrincipal, userContextId } = this.#links.get(link);
      this.#links.delete(link);
      this.#load(win, uri, null, { background, glance, triggeringPrincipal, userContextId, report });
      return;
    }
    const flags = Ci.nsIURIFixup.FIXUP_FLAG_ALLOW_KEYWORD_LOOKUP | Ci.nsIURIFixup.FIXUP_FLAG_FIX_SCHEME_TYPOS;
    const info = Services.uriFixup.getFixupURIInfo(String(text), flags);
    this.#load(win, info.preferredURI, info.postData, { background, glance, report });
    if (typed && info.preferredURI) {
      lazy.UrlbarUtils.addToInputHistoryWhenReady(info.preferredURI.spec, typed).catch(console.error);
    }
  }

  async cmd_search(win, { text, background, glance, report }) {
    const engine = await lazy.SearchService.getDefault();
    const submission = engine.getSubmission(String(text));
    this.#load(win, submission.uri, submission.postData, { background, glance, report });
    lazy.UrlbarUtils.addToFormHistory(false, String(text), engine.name).catch(console.error);
  }

  // Runs Zen's own URL bar query, so history order, learned picks, the search engine and the
  // user's suggestion settings are all the same. Results arrive in steps.
  async cmd_suggest(win, { text }) {
    const providers = lazy.ProvidersManager.getInstanceForSap("urlbar");
    if (this.#query) {
      providers.cancelQuery(this.#query);
    }
    const query = new lazy.UrlbarQueryContext({
      sapName: "urlbar", searchString: String(text), allowAutofill: true, isPrivate: false, maxResults: 12,
      userContextId: 0, providers: SUGGESTION_PROVIDERS,
    });
    this.#query = query;
    const answer = () => this.#query === query && this.#sendSuggestions(win, query);
    await providers.startQuery(query, { receiveResults: answer, input: win.gURLBar, browserWindow: win });
    await answer();
    if (this.#query === query) {
      this.#query = null;
    }
  }

  async #sendSuggestions(win, query) {
    const { RESULT_TYPE, RESULT_SOURCE } = lazy.UrlbarShared;
    const items = [];
    for (const { type, source, payload, heuristic } of query.results) {
      if (type === RESULT_TYPE.SEARCH) {
        items.push({ kind: "search", text: payload.suggestion || payload.query, heuristic: !!heuristic, past: source === RESULT_SOURCE.HISTORY });
      } else if ((type === RESULT_TYPE.URL || type === RESULT_TYPE.TAB_SWITCH) && /^https?:/.test(payload.url)) {
        items.push({
          kind: "url", url: payload.url, title: payload.title || "", heuristic: !!heuristic, bookmark: source === RESULT_SOURCE.BOOKMARKS,
        });
      }
    }
    const icons = items.filter(i => i.url).map(async item => {
      item.icon = this.#sendIcon(await this.#icon(win, "page-icon:" + new URL("/", item.url).href));
    });
    await Promise.race([Promise.all(icons), new Promise(resolve => setTimeout(resolve, 60))]);
    this.#client?.send({ type: "suggestions", text: query.searchString, items });
  }

  #load(win, uri, postData, { background, glance, triggeringPrincipal, userContextId, report }) {
    if (!uri || ["javascript", "data"].includes(uri.scheme)) {
      return;
    }
    triggeringPrincipal ??= Services.scriptSecurityManager.createNullPrincipal({});
    this.#parkedTab = null;
    // Zen shows one glance at a time and would drop another.
    const { selectedTab } = win.gBrowser;
    if (glance && !["zen-empty-tab", "zen-glance-tab", "glance-id"].some(name => selectedTab.hasAttribute(name))) {
      const { width, height } = win.gBrowser.tabbox.getBoundingClientRect();
      win.gZenGlanceManager.openGlance({
        url: uri.spec, clientX: width / 2, clientY: height / 2, width: 0, height: 0, triggeringPrincipal,
      });
      return;
    }
    const tab = win.gBrowser.addTab(uri.spec, {
      triggeringPrincipal, postData, userContextId, inBackground: !!background, fromExternal: false,
    });
    if (!background) {
      win.gBrowser.selectedTab = tab;
    }
    if (report) {
      this.#reportGlance(tab);
    }
  }

  // Zen names a new tab only a moment later.
  #reportGlance(tab) {
    if (tab.id) {
      this.#client?.send({ type: "glancing", id: tab.id });
    } else if (!tab.closing) {
      setTimeout(() => this.#reportGlance(tab), 10);
    }
  }

  cmd_nav(win, { action }) {
    const commands = { back: "Browser:Back", forward: "Browser:Forward", reload: "Browser:Reload", stop: "Browser:Stop" };
    win.document.getElementById(commands[action])?.doCommand();
  }

  cmd_newTab(win) {
    this.#unpark(win);
    win.focus();
    win.document.getElementById("cmd_newNavigatorTab").doCommand();
  }

  cmd_editUrl(win) {
    this.#unpark(win);
    win.focus();
    this.#putBack(win);
    win.document.getElementById("Browser:OpenLocation").doCommand();
  }

  // since: when the shell last saw an application close. If that was later, it is the one to reopen.
  // Tabs come back with a new id, so each remembers the one it had, for the shell to put it in its place.
  async cmd_reopen(win, { since }) {
    const closed = lazy.SessionStore.getClosedTabDataForWindow(win);
    if (!closed.length || closed[0].closedAt < since) {
      this.#client?.send({ type: "reopenApp" });
      return;
    }
    this.#unpark(win);
    // Positions count only the tabs of the current space.
    const space = closed[0].state.zenEssential ? null : closed[0].state.zenWorkspace;
    if (space && space !== win.gZenWorkspaces.activeWorkspace && win.gZenWorkspaces.getWorkspaces().some(s => s.uuid === space)) {
      await win.gZenWorkspaces.changeWorkspaceWithID(space);
    }
    const opened = [];
    const listener = event => opened.push(event.target);
    win.addEventListener("TabOpen", listener, true);
    try {
      win.document.getElementById("History:UndoCloseTab").doCommand();
    } finally {
      win.removeEventListener("TabOpen", listener, true);
    }
    opened.forEach((tab, i) => (tab.unifiedWas = closed[i]?.state.zenSyncId));
  }

  // muted: what they should all be; without it every tab changes to the other.
  cmd_mute(win, { ids, muted }) {
    for (const tab of this.#tabs(win, ids)) {
      if (tab.hasAttribute("muted") !== muted) {
        tab.toggleMuteAudio();
      }
    }
  }

  // --- Menus of tabs, folders and spaces ---------------------------------------------------

  cmd_reload(win, { ids }) {
    for (const tab of this.#tabs(win, ids)) {
      win.gBrowser.reloadTab(tab);
    }
  }

  cmd_duplicate(win, { ids }) {
    for (const tab of this.#tabs(win, ids)) {
      win.duplicateTabIn(tab, "tab");
    }
  }

  // An empty name gives the title of the page back. The same steps as in Zen's own field.
  cmd_rename(win, { id, name }) {
    const tab = this.#tab(win, id);
    if (!tab) {
      return;
    }
    if (name) {
      tab.zenStaticLabel = name;
      win.gBrowser._setTabLabel(tab, name, { _zenChangeLabelFlag: true });
    } else {
      delete tab.zenStaticLabel;
      win.gBrowser.setTabTitle(tab);
    }
  }

  // Pinned tabs remember a page: goes back to it, or makes the current one that page.
  cmd_pinnedPage(win, { id, replace }) {
    const tab = this.#tab(win, id);
    if (!tab) {
      return;
    }
    if (replace) {
      win.gZenPinnedTabManager.replacePinnedUrlWithCurrent(tab);
    } else {
      win.gZenPinnedTabManager.resetPinnedTab(tab);
    }
  }

  // Firefox's own function for this skips tabs that have not been loaded since the start.
  cmd_reopenIn(win, { ids, container }) {
    const { gBrowser } = win;
    for (const tab of this.#tabs(win, ids)) {
      const url = this.#uriOf(tab);
      if (!/^https?:/.test(url) || (Number(tab.getAttribute("usercontextid")) || 0) === container) {
        continue;
      }
      const twin = gBrowser.addTab(url, {
        userContextId: container, pinned: tab.pinned, tabIndex: tab.index + 1, inBackground: true,
        triggeringPrincipal: Services.scriptSecurityManager.createNullPrincipal({ userContextId: container }),
      });
      if (gBrowser.selectedTab === tab) {
        gBrowser.selectedTab = twin;
      }
    }
  }

  async cmd_bookmark(win, { ids }) {
    win.focus();
    await win.PlacesCommandHook.bookmarkTabs(this.#tabs(win, ids));
  }

  // The menu Zen has for a tab, a folder or the current space, with what extensions add to it. Opens
  // at the left edge of the window, y pixels down.
  async cmd_nativeMenu(win, { kind, id, y }) {
    if (kind === "space") {
      await this.#showSpace(win, id);
    }
    const [target, menuId] = {
      tab: () => [this.#tab(win, id), "tabContextMenu"],
      folder: () => [this.#folder(win, id)?.labelElement, "zenFolderActions"],
      space: () => [win.gZenWorkspaces.activeWorkspaceIndicator, "zenWorkspaceMoreActions"],
    }[kind]();
    if (!target) {
      return;
    }
    // Menus find out what they are for from the event that opens them.
    let event;
    const take = e => {
      event = e;
      e.stopImmediatePropagation();
      e.preventDefault();
    };
    win.addEventListener("contextmenu", take, { capture: true, once: true });
    target.dispatchEvent(new win.MouseEvent("contextmenu", { bubbles: true, cancelable: true, button: 2 }));
    win.focus();
    this.#putBack(win);
    const menu = win.document.getElementById(menuId);
    win.gBrowser.translateTabContextMenu(); // its texts are only loaded once it is needed
    await win.document.l10n.translateFragment(menu);
    menu.openPopup(null, "", 8, Math.max(8, Math.min(win.innerHeight - 40, y || 8)), true, false, event);
  }

  // Zen's icon picker hangs from an icon in its sidebar, which lies behind the page.
  async cmd_icon(win, { kind, id }) {
    if (kind === "space") {
      await this.#showSpace(win, id);
    }
    win.focus();
    this.#putBack(win);
    if (kind === "folder") {
      win.gZenFolders.changeFolderUserIcon(this.#folder(win, id));
    } else if (kind === "space") {
      win.gZenWorkspaces.changeWorkspaceIcon();
    } else {
      win.TabContextMenu.contextTab = this.#tab(win, id);
      win.document.getElementById("context_zen-edit-tab-icon").doCommand();
    }
  }

  // What Zen offers for spaces and tabs only works on the space that is showing.
  async #showSpace(win, id) {
    if (id && id !== win.gZenWorkspaces.activeWorkspace) {
      await win.gZenWorkspaces.changeWorkspaceWithID(id);
    }
  }

  // Panels of Zen that open beside or over the page.
  async cmd_panel(win, { kind, id }) {
    win.focus();
    this.#putBack(win);
    const library = win.customElements.get("zen-library");
    if (kind === "colours") {
      await this.#showSpace(win, id);
      win.document.getElementById("cmd_zenOpenZenThemePicker").doCommand();
    } else if (kind === "pinnedUrl") {
      await win.gZenPinnedTabManager.editPinnedUrl(this.#tab(win, id));
    } else if (library?.isAvailable && !(library.isLibraryOpen && library.getInstance().activeTab === kind)) {
      library.toggle(kind); // "spaces" or "space-routing"
    }
  }

  // Links to the site of a tab go to its space from now on. Shows the rule, which can be changed there.
  cmd_routeHere(win, { id, space }) {
    const routing = win.gZenSpaceRoutingManager;
    const uri = this.#tab(win, id)?.linkedBrowser.currentURI;
    if (!uri?.schemeIs("http") && !uri?.schemeIs("https")) {
      return;
    }
    const known = routing.getAllRoutes().find(route => route.matchType === "contains" && route.reference === uri.host);
    routing.updateRoute({ ...(known ?? routing.createNewRoute()), reference: uri.host, openIn: space });
    routing.saveRoutes();
    this.cmd_panel(win, { kind: "space-routing" });
  }

  async cmd_editSpace(win, { action, id, name, container, by }) {
    const spaces = win.gZenWorkspaces;
    const space = spaces.getWorkspaceFromId(id);
    if (!space || spaces.isSpaceLocked(id)) {
      return;
    }
    if (action === "rename" && name) {
      space.name = name;
      await spaces.saveWorkspace(space);
    } else if (action === "delete" && spaces.getWorkspaces().length > 1) {
      await spaces.removeWorkspace(id);
    } else if (action === "container") {
      space.containerTabId = container;
      await spaces.saveWorkspace(space);
    } else if (action === "move") {
      await spaces.reorderWorkspace(id, spaces.getWorkspaces().findIndex(other => other.uuid === id) + by);
    } else if (action === "unload" || action === "unloadOthers") {
      await win.gBrowser.explicitUnloadTabs(spaces.allStoredTabs.filter(tab => (tab.getAttribute("zen-workspace-id") === id) === (action === "unload") &&
        !["zen-empty-tab", "zen-essential", "pending"].some(name => tab.hasAttribute(name))));
    }
  }

  async cmd_space(win, { id, report }) {
    await win.gZenWorkspaces.changeWorkspaceWithID(id);
    report && (await this.#reportShown(win, report));
  }

  async cmd_newSpace(win, { name, icon }) {
    await win.gZenWorkspaces.createAndSaveWorkspace(name || "Space", icon || undefined, false);
  }

  cmd_clear(win, { space }) {
    const tabs = [...(win.gZenWorkspaces.workspaceElement(space)?.tabsContainer?.children ?? [])]
      .flatMap(node => (win.gBrowser.isTabGroup(node) ? node.tabs : [node]))
      .filter(node => win.gBrowser.isTab(node) && !node.selected && !node.hasAttribute("zen-empty-tab"));
    win.gBrowser.removeTabs(tabs, { animate: false });
  }

  // Puts tabs into a container ("essentials", "pinned:<space>", "tabs:<space>", "folder:<id>"),
  // after or before another key when given.
  cmd_move(win, { ids, container, before, after }) {
    const [kind, target] = container.split(/:(.*)/s);
    let anchor = this.#element(win, after) ?? this.#element(win, before);
    let place = this.#element(win, after) ? "after" : "before";
    for (const tab of this.#tabs(win, ids, true)) {
      if (tab.isZenFolder) {
        this.#putFolderInto(win, tab, kind, target);
      } else {
        this.#putInContainer(win, tab, kind, target);
      }
      const node = !tab.isZenFolder && tab.group?.hasAttribute("split-view-group") ? tab.group : tab;
      if (anchor && anchor !== node && anchor.parentElement === node.parentElement) {
        const ref = anchor;
        const where = place;
        win.gBrowser.zenHandleTabMove(tab, () => ref[where](node));
        anchor = node;
        place = "after";
      }
    }
    win.gBrowser.tabContainer._invalidateCachedTabs();
  }

  #element(win, key) {
    if (!key) {
      return null;
    }
    const element = win.document.getElementById(key.slice(2));
    return element?.group?.hasAttribute("split-view-group") ? element.group : element;
  }

  #putInContainer(win, tab, kind, target) {
    const { gBrowser, gZenWorkspaces, gZenPinnedTabManager } = win;
    if (kind === "essentials") {
      gZenPinnedTabManager.addToEssentials(tab);
      return;
    }
    if (tab.hasAttribute("zen-essential")) {
      gZenPinnedTabManager.removeEssentials(tab, kind === "tabs");
    }
    if (kind === "folder") {
      const folder = this.#folder(win, target);
      if (folder && tab.group !== folder) {
        gBrowser.pinTab(tab);
        folder.addTabs([tab]);
      }
      return;
    }
    if (tab.group?.isZenFolder) {
      gBrowser.ungroupTab(tab);
    }
    if (kind === "pinned" && !tab.pinned) {
      gBrowser.pinTab(tab);
    } else if (kind === "tabs" && tab.pinned) {
      gBrowser.unpinTab(tab);
    }
    if (tab.getAttribute("zen-workspace-id") !== target) {
      gZenWorkspaces.moveTabsToWorkspace([tab], target);
    }
  }

  #putFolderInto(win, folder, kind, target) {
    const { gBrowser, gZenFolders, gZenWorkspaces } = win;
    if (kind === "folder") {
      const parent = this.#folder(win, target);
      if (parent && parent !== folder.group && !folder.contains(parent) && gZenFolders.canDropElement(folder, parent.labelElement)) {
        gBrowser.zenHandleTabMove(folder, () => parent.groupContainer.append(folder));
      }
    } else if (kind === "pinned") {
      if (folder.getAttribute("zen-workspace-id") !== target) {
        gZenFolders.changeFolderToSpace(folder, target);
      } else if (folder.group) {
        const list = gZenWorkspaces.workspaceElement(target).pinnedTabsContainer;
        gBrowser.zenHandleTabMove(folder, () => list.querySelector(":scope > .pinned-tabs-container-separator").before(folder));
      }
    }
  }

  // Tells the shell which one it is, to put applications into it and to ask for its name.
  #createFolder(win, { ids, name, space, parent, token }) {
    const outer = parent ? this.#folder(win, parent) : null;
    for (let folder = outer; folder; folder = folder.group) {
      folder.collapsed = false;
    }
    const folder = win.gZenFolders.createFolder(this.#tabs(win, ids), {
      label: name || "New Folder",
      workspaceId: space || win.gZenWorkspaces.activeWorkspace,
      insertAfter: outer?.groupContainer.lastElementChild,
    });
    this.push();
    this.#client?.send({ type: "folder", id: folder.id, token });
  }

  async cmd_folder(win, message) {
    const { action, id, name } = message;
    if (action === "create") {
      this.#createFolder(win, message);
      return;
    }
    const folder = this.#folder(win, id);
    if (!folder) {
      return;
    }
    switch (action) {
      case "toggle":
        folder.collapsed = !folder.collapsed;
        break;
      case "rename":
        folder.label = name || "Folder";
        folder.dispatchEvent(new win.CustomEvent("ZenFolderRenamed", { bubbles: true }));
        break;
      case "unload":
        await win.gBrowser.explicitUnloadTabs(folder.tabs.filter(tab => !tab.hasAttribute("zen-empty-tab") && !tab.hasAttribute("pending")));
        break;
      case "unpack":
        await folder.unpackTabs();
        break;
      case "delete":
        await folder.delete();
        break;
    }
  }

  cmd_split(win, { ids, grid }) {
    win.gZenViewSplitter.splitTabs(this.#tabs(win, ids), grid || "vsep", 0);
  }

  cmd_unsplit(win, { ids }) {
    for (const tab of this.#tabs(win, ids)) {
      win.gZenViewSplitter.removeTabFromGroup(tab, undefined, { forUnsplit: true });
    }
  }

  // --- Extensions --------------------------------------------------------------------------

  #pushExtensions() {
    if (!this.#client || this.#extensionTimer) {
      return;
    }
    this.#extensionTimer = setTimeout(async () => {
      this.#extensionTimer = null;
      const win = this.#client && this.host;
      const items = win ? await this.#listExtensions(win) : [];
      const text = JSON.stringify(items);
      if (win && text !== this.#lastExtensions) {
        this.#lastExtensions = text;
        this.#client?.send({ type: "extensions", items });
      }
    }, 250);
  }

  // The buttons the user put on Zen's toolbar, in that order. Zen's site menu has the others.
  async #listExtensions(win) {
    const { IconDetails } = lazy.ExtensionParent;
    const tab = win.gBrowser.selectedTab;
    const toolbar = win.CustomizableUI.getWidgetIdsInArea("nav-bar");
    const items = [];
    for (const policy of WebExtensionPolicy.getActiveExtensions()) {
      const extension = policy.extension;
      const button = extension && win.gUnifiedExtensions.browserActionFor(policy);
      const place = button ? toolbar.indexOf(button.id) : -1;
      if (place < 0 || extension.isAppProvided) {
        continue;
      }
      const data = button.action.getContextData(tab);
      const icon = IconDetails.getPreferredIcon(data.icon, extension, ICON_SIZE).icon;
      items.push({
        id: extension.id,
        name: extension.name,
        title: data.title || extension.name,
        badge: data.badgeText || "",
        enabled: data.enabled !== false,
        place,
        icon: (await this.#icon(win, icon)).path,
      });
    }
    return items.sort((a, b) => a.place - b.place);
  }

  // Moves the invisible toolbars so that popups of this button open below the shell's button.
  // x: where that one is, in this window's coordinates. Popups extend to the left, so from a
  // sidebar beside the window they need room inside it.
  #hangFrom(win, anchor, x, room) {
    if (!Number.isFinite(x)) {
      return;
    }
    this.#putBack(win);
    const { style } = win.document.documentElement;
    const box = anchor.getBoundingClientRect();
    const inside = x < 0 ? room : Math.min(win.innerWidth - 16, x);
    style.setProperty("--unified-x", `${inside - box.x - box.width / 2}px`);
    style.setProperty("--unified-y", `${2 - box.bottom}px`);
    if (win.unifiedHanging) {
      return;
    }
    win.unifiedHanging = true;
    // The connection popup grows to the right from its button, and on Wayland Gecko cannot tell
    // that it leaves the screen there. It is up to 480 pixels wide with its shadow.
    const showing = ({ target }) => {
      if (target.id !== "identity-popup") {
        return;
      }
      // Its own button, right next to this one, has no place yet.
      const left = win.gZenSiteDataPanel.anchor.getBoundingClientRect().right;
      const moved = parseFloat(style.getPropertyValue("--unified-x")) || 0;
      style.setProperty("--unified-x", `${moved - Math.max(0, left + 480 - win.innerWidth)}px`);
    };
    win.addEventListener("popupshowing", showing, true);
    // The URL bar shares these toolbars, so put them back, but only after the last popup: Zen's
    // menu leads to others, such as the popup of an extension or the certificate.
    const closed = () => {
      setTimeout(() => {
        const popups = win.closed ? [] : win.document.querySelectorAll("panel, menupopup");
        if (win.closed || [...popups].some(popup => popup.state !== "closed")) {
          return;
        }
        win.removeEventListener("popuphidden", closed);
        win.removeEventListener("popupshowing", showing, true);
        win.unifiedHanging = false;
        this.#putBack(win);
      }, 400);
    };
    win.addEventListener("popuphidden", closed);
  }

  #putBack(win) {
    const { style } = win.document.documentElement;
    style.removeProperty("--unified-x");
    style.removeProperty("--unified-y");
  }

  // Zen's own menu of a page: extensions, page actions, permissions and the connection.
  cmd_siteMenu(win, { x }) {
    const menu = win.gZenSiteDataPanel;
    const panel = menu.unifiedPanel;
    // The click on the shell's button that should close the menu has closed it already.
    if (Date.now() - this.#menuClosed < 300) {
      return;
    }
    if (panel.state === "closed") {
      win.focus();
      this.#hangFrom(win, menu.anchor, x, 240);
      panel.addEventListener("popuphidden", this.#menuListener);
    }
    menu.togglePanel(null);
  }

  cmd_extension(win, { id, x }) {
    const policy = WebExtensionPolicy.getByID(id);
    const button = policy && win.gUnifiedExtensions.browserActionFor(policy);
    if (!button) {
      return;
    }
    this.#unpark(win);
    win.focus();
    const onToolbar = win.CustomizableUI.getPlacementOfWidget(button.id)?.area === "nav-bar";
    this.#hangFrom(win, onToolbar ? win.document.getElementById(button.id) : win.gZenSiteDataPanel.anchor, x, 420);
    button.triggerAction(win);
  }

  // --- Unloading ---------------------------------------------------------------------------

  // Zen only unloads by itself when memory runs out, and not at all on Linux by default. Its
  // unloader still picks the tabs: it spares ones that play, share, are in a call or in
  // picture-in-picture, and takes the longest unused first.
  async #unloadIdle() {
    const win = this.#client && this.#host;
    if (!win || win.closed || !this.#idleMinutes) {
      return;
    }
    const idle = this.#idleMinutes * 60_000;
    while (await lazy.TabUnloader.unloadLeastRecentlyUsedTab(idle)) {}
    if (this.#hiddenSince && Date.now() - this.#hiddenSince > idle && !win.closed) {
      this.#park(win);
    }
    this.push();
  }

  // Gecko cannot discard the selected tab, so step onto Zen's empty tab first.
  #park(win) {
    const tab = win.gBrowser.selectedTab;
    if (this.#parkedTab || tab.hasAttribute("zen-empty-tab") || tab.hasAttribute("soundplaying") ||
        tab.hasAttribute("sharing") || win.fullScreen || tab.splitView || tab.hasAttribute("glance-id")) {
      return;
    }
    win.gBrowser.selectedTab = win.gZenWorkspaces._emptyTab;
    if (win.gBrowser.discardBrowser(tab)) {
      this.#parkedTab = tab;
    } else {
      win.gBrowser.selectedTab = tab;
    }
  }

  #unpark(win) {
    const tab = this.#parkedTab;
    this.#parkedTab = null;
    if (tab && !tab.closing && tab.isConnected && win.gBrowser.selectedTab.hasAttribute("zen-empty-tab")) {
      win.gBrowser.selectedTab = tab;
    }
  }

  // Test hook: run the idle pass as if `minutes` had already gone by.
  async cmd_unloadNow(_win, { minutes }) {
    const keep = this.#idleMinutes;
    this.#idleMinutes = minutes;
    await this.#unloadIdle();
    this.#idleMinutes = keep;
  }
}

export const Bridge = new nsBridge();
