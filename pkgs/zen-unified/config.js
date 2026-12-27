// The first line of an autoconfig file is skipped.
try {
  const dir = Services.dirsvc.get("GreD", Ci.nsIFile);
  dir.append("unified");
  Services.io
    .getProtocolHandler("resource")
    .QueryInterface(Ci.nsIResProtocolHandler)
    .setSubstitution("unified-desktop", Services.io.newFileURI(dir));
  ChromeUtils.importESModule("resource://unified-desktop/bridge.sys.mjs").Bridge.init();
} catch (e) {
  Cu.reportError(e);
}
