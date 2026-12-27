# Zen with the unified desktop bridge. Takes the unwrapped browser because Gecko reads
# autoconfig next to the real binary, never from wrapFirefox's output.
{ zen-unwrapped }:
zen-unwrapped.overrideAttrs (old: {
  postInstall = (old.postInstall or "") + ''
    for libdir in "$out"/lib/zen-bin-*; do
      chmod -R u+w "$libdir/defaults"
      install -Dm644 ${./autoconfig.js} "$libdir/defaults/pref/unified-autoconfig.js"
      install -Dm644 ${./config.js} "$libdir/unified-config.js"
      install -Dm644 ${./bridge.sys.mjs} "$libdir/unified/bridge.sys.mjs"
      install -Dm644 ${./page.sys.mjs} "$libdir/unified/page.sys.mjs"
    done
  '';
})
