# Prototype: one Zen-style sidebar for applications and sites.
#
# Enabling it only installs the parts: a Zen build that can be driven by the shell, the Dux
# plugin and the `unified-desktop` command. The desktop changes once `unified-desktop on` runs.
{
  config,
  lib,
  pkgs,
  zen-browser,
  dux-shell,
  ...
}:
let
  cfg = config.programs.unified-desktop;
  zen = config.programs.zen-browser;
  system = pkgs.stdenv.hostPlatform.system;

  unified-desktop = pkgs.writeShellApplication {
    name = "unified-desktop";
    # hyprctl and dms must match the running session, so they come from PATH.
    text = ''
      flag="''${XDG_STATE_HOME:-$HOME/.local/state}/unified-desktop/enabled"

      apply() {
        dms ipc call plugins "$1" unifiedDesktop > /dev/null || echo "Dux is not running; the sidebar follows at its next start." >&2
        hyprctl reload > /dev/null || echo "Hyprland is not running; the bindings follow at its next start." >&2
      }

      case "''${1:-status}" in
        on)
          mkdir -p "$(dirname "$flag")"
          touch "$flag"
          apply enable
          echo "Unified desktop is on. A Zen window started before it was installed needs a restart."
          ;;
        off)
          rm -f "$flag"
          apply disable
          echo "Unified desktop is off."
          ;;
        toggle)
          if [ -e "$flag" ]; then exec "$0" off; else exec "$0" on; fi
          ;;
        status)
          if [ -e "$flag" ]; then echo on; else echo off; fi
          ;;
        *)
          echo "usage: unified-desktop [on|off|toggle|status]" >&2
          exit 2
          ;;
      esac
    '';
  };
in
{
  options.programs.unified-desktop.enable = lib.mkEnableOption "the unified desktop sidebar prototype";

  config = lib.mkIf cfg.enable {
    home.packages = [ unified-desktop ];

    # Same build the Zen module would pick, plus the bridge.
    programs.zen-browser.unwrappedPackage = import ../pkgs/zen-unified/package.nix {
      zen-unwrapped = zen-browser.packages.${system}.beta-unwrapped.override {
        inherit (zen) policies enablePrivateDesktopEntry;
      };
    };

    # Every window is a tab here, so a full screen one is just another tab. Notifications must not
    # come and go with it.
    systemd.user.services.dms.Service.Environment = [ "DMS_NOTIFICATION_LAYER=overlay" ];

    # Dux lists launcher plugins below applications and settings. Let a plugin say where it belongs,
    # so that a typed address or a site can lead. If this stops applying, only the order changes.
    programs.dank-material-shell.package = lib.mkForce (
      dux-shell.packages.${system}.default.overrideAttrs (old: {
        postInstall = (old.postInstall or "") + ''
          substituteInPlace "$out/share/quickshell/dms/Modals/DLauncherV2/Controller.qml" --replace-warn \
            'builtInPlugins[pluginId]?.defaultSectionPriority;' \
            'builtInPlugins[pluginId]?.defaultSectionPriority ?? PluginService.pluginInstances[pluginId]?.sectionPriority;' \
            --replace-warn '!_diskCacheConsumed && !searchQuery' \
            '!_diskCacheConsumed && !PluginService.globalVars["unifiedDesktop"]?.daemon?.copiedLink && !searchQuery' \
            --replace-warn '_pluginPhaseForceFirst = shouldResetSelection;' \
            '_pluginPhaseForceFirst = shouldResetSelection || !searchQuery;'
        '';
      })
    );

    xdg.configFile."dms/plugins/unifiedDesktop" = {
      source = lib.fileset.toSource {
        root = ../.config/dms/plugins/unifiedDesktop;
        fileset = lib.fileset.fileFilter (file: !file.hasExt "cjs") ../.config/dms/plugins/unifiedDesktop;
      };
      recursive = true;
      force = true;
    };
  };
}
