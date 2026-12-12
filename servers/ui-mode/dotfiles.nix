{
  xdg.configFile = {
    "activitywatch" = {
      source = ../../.config/activitywatch;
      recursive = true;
    };
    "carapace" = {
      source = ../../.config/carapace;
      recursive = true;
    };
    "dms/plugins/aiUsage" = {
      source = ../../.config/dms/plugins/aiUsage;
      recursive = true;
      force = true;
    };
    "dms/plugins/musicLyrics" = {
      source = ../../.config/dms/plugins/musicLyrics;
      recursive = true;
      force = true;
    };
    "fish" = {
      source = ../../.config/fish;
      recursive = true;
    };
    "hypr" = {
      source = ../../.config/hypr;
      recursive = true;
    };
    "kitty" = {
      source = ../../.config/kitty;
      recursive = true;
    };
    "mpv" = {
      source = ../../.config/mpv;
      recursive = true;
    };
    "nushell" = {
      source = ../../.config/nushell;
      recursive = true;
    };
    "oh-my-posh/config.toml".source = ../../.config/oh-my-posh/config.toml;
    "opencode" = {
      source = ../../.config/opencode;
      recursive = true;
    };
    "rofi" = {
      source = ../../.config/rofi;
      recursive = true;
    };
    "zed" = {
      source = ../../.config/zed;
      recursive = true;
    };
  };

  home.file = {
    ".oh-my-posh.nu".source = ../../.oh-my-posh.nu;
    ".omp/agent/extensions/loc.ts".source = ../../.config/omp/extensions/loc.ts;
    ".omp/agent/models.yml".source = ../../.config/omp/models.yml;
  };
}
