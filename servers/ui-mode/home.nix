{
  helium,
  omp,
  delta,
  colmena,
  dux-shell,
  zen-browser,
  pkgs,
  config,
  dux-search,
  dux-files,
  dux-calendar,
  nix-monitor,
  codexbar,
  ...
}:
let
  system = pkgs.stdenv.hostPlatform.system;
  ohMyTmux = pkgs.fetchFromGitHub {
    owner = "gpakosz";
    repo = ".tmux";
    rev = "58a3dcc0d718ec0fa1c0d5a2fddd640a1ad7a5b7";
    hash = "sha256-YDzbZVFhrAMBhOI8HVDxR3rEPkrEwG57IUbnZicmfn4=";
  };
  # Match nix shell's cached dependency set, not the host-wide CUDA variants.
  obsStudio = (import pkgs.path {
    inherit system;
    config.allowUnfree = true;
  }).obs-studio;

  activitywatchPackages =
    pkgs.qt6Packages.callPackage "${pkgs.path}/pkgs/applications/office/activitywatch"
      { };
  activitywatchFixed = pkgs.activitywatch.override {
    aw-server-rust = pkgs.aw-server-rust.overrideAttrs (oldAttrs: {
      env = (oldAttrs.env or { }) // {
        AW_WEBUI_DIR = activitywatchPackages.aw-webui.overrideAttrs {
          doCheck = false;
        };
      };
    });
  };

  vesktopWrapped = pkgs.vesktop.overrideAttrs (oldAttrs: {
    nativeBuildInputs = (oldAttrs.nativeBuildInputs or [ ]) ++ [ pkgs.makeWrapper ];
    postFixup = (oldAttrs.postFixup or "") + ''
      wrapProgram $out/bin/vesktop \
        --prefix LD_LIBRARY_PATH : "${pkgs.lib.makeLibraryPath [ pkgs.pipewire ]}" \
        --add-flags "--ozone-platform=wayland --enable-features=WebRTCPipeWireCapturer,WaylandWindowDecorations"
    '';
  });


  osuAppImageNvidia = pkgs.writeShellScriptBin "osu!" ''
    set -eu

    appimage="''${OSU_APPIMAGE:-$HOME/Downloads/osu.AppImage}"
    if [ ! -f "$appimage" ]; then
      echo "osu! AppImage not found: $appimage" >&2
      exit 1
    fi

    export LD_LIBRARY_PATH="${pkgs.icu}/lib''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
    export __EGL_VENDOR_LIBRARY_FILENAMES="/run/opengl-driver/share/glvnd/egl_vendor.d/10_nvidia.json"
    export __GLX_VENDOR_LIBRARY_NAME="nvidia"

    exec ${pkgs.appimage-run}/bin/appimage-run "$appimage" "$@"
  '';

in
{
  imports = [
    ./dotfiles.nix
    ../../modules/unified-desktop.nix
    omp.homeManagerModules.default
    zen-browser.homeModules.beta
    dux-shell.homeModules.default
    dux-search.homeModules.default
    dux-files.homeModules.default
    dux-calendar.homeModules.default
    nix-monitor.homeManagerModules.default
  ];
  home = {
    stateVersion = "25.11";

    packages = with pkgs; [
      blender
      sshfs
      (callPackage ../../pkgs/deadlock-mod-manager/package.nix { })
      tor-browser
      t3code
      claude-code
      #nexusmods-app-unfree
      # The app replaces PATH from the login shell before registering deep links.
      desktop-file-utils
      xdg-utils
      gradle
      (callPackage ../../pkgs/ugs-platform/package.nix { })
      arduino-cli
      clang-tools
      prusa-slicer
      usbtree
      # jetbrains.idea
      pulseview
      art
      darktable
      delta.packages.${system}.delta
      kicad
      freerouting
      protontricks
      waypipe
      cinny
      eden
      gh
      inkscape
      osuAppImageNvidia
      unrar
      wineWow64Packages.stable
      winetricks
      codexbar.packages.${pkgs.system}.default
      codex
      (kdePackages.qt6ct.overrideAttrs (oldAttrs: {
        patches = (oldAttrs.patches or [ ]) ++ [ ../../pkgs/qt6ct-0.11.patch ];
        name = "qt6ct-kde";
      }))
      moonlight-qt
      bubblewrap
      exiftool
      kdePackages.qtstyleplugin-kvantum
      libsForQt5.qt5ct
      libsForQt5.qtstyleplugin-kvantum
      ddcutil
      linux-wallpaperengine
      nixd
      buck2
      voxtype-vulkan
      biome
      bun
      itch
      filezilla
      nicotine-plus
      proton-vpn
      dgop
      i2c-tools
      kdePackages.kimageformats
      power-profiles-daemon
      helium
      opencode
      perf
      flamegraph
      samply
      font-awesome
      arduino-ide
      libxkbfile

      cosmic-icons

      flix
      postgresql
      upower
      usbutils
      killall
      powertop
      logisim-evolution
      typst
      typstyle
      typstwriter
      colmena.packages.${system}.colmena
      zap
      kubernetes-helm

      wlogout
      fuzzel
      translate-shell
      hyprpicker
      hyprwayland-scanner
      hyprcursor
      material-symbols
      cava
      cliphist
      matugen
      kdePackages.fcitx5-with-addons
      easyeffects
      mpvpaper
      uv
      hyprshot
      libsecret
      hyprls
      ddcutil
      brightnessctl
      libqalculate

      k9s

      prismlauncher
      lf
      rawtherapee
      syncthingtray
      xournalpp
      godot_4
      pico-sdk
      elf2uf2-rs
      obsidian
      home-manager
      pciutils
      nix-top
      grc
      onefetch
      inter
      nerd-fonts.fira-code
      iosevka
      kitty
      tmux
      perl
      rofi
      vesktopWrapped
      spotify
      spicetify-cli
      meslo-lgs-nf
      waybar
      chromium
      sccache
      swaybg
      activitywatchFixed
      networkmanagerapplet
      duf
      dust
      jre_minimal
      datovka
      nwg-displays
      wireguard-tools
      tldr
      grim
      slurp
      wl-clipboard
      #nextcloud-client
      kdePackages.filelight
      kdePackages.kate
      kdePackages.ksystemstats
      kdePackages.kinfocenter
      kdePackages.kirigami-addons
      kdePackages.ark
      kdePackages.qtdeclarative
      kdePackages.dolphin
      kdePackages.gwenview
      kdePackages.okular
      cachix
      playerctl
      libcanberra-gtk3 # sound events
      nil # nix language server
      nix-output-monitor
      expect
      nh

      udev-block-notify

      appimage-run
      mpv

      heroic
      gamescope
      heaptrack
      gping
      gparted
      valgrind
      caddy
      jq
      htmlq
      fzf
      nodejs
      ansible
      aria2
      qbittorrent
      bettercap
      duperemove
      ffmpeg
      obsStudio
      ripgrep
      iotop
      nethogs
      iperf
      mold
      quickemu
      qemu
      socat
      websocat
      whois
      dig
      httpie
      inxi
      numbat
      wireshark
      nixfmt
      qpwgraph

      zed-editor

      android-tools
      hyperfine
      scc
      aircrack-ng
      strace
      ffuf
      sqlmap
      nmap
      rustscan
      thc-hydra
      file
      binwalk
      p7zip
      foremost
      gdb
      feroxbuster
      python312Packages.pypykatz
      screen
      openvpn
      nvtopPackages.full
      openrgb-with-all-plugins

      mdbook
      nix-tree
      nix-du
      graphviz


      awatcher
      tigervnc

      oh-my-posh

      libva-utils
      atuin
      jc
      lsof
      carapace

      crate2nix

      liberation_ttf
      noto-fonts-color-emoji
      nerd-fonts.jetbrains-mono
      google-fonts
    ];

    pointerCursor = {
      gtk.enable = true;
      package = pkgs.bibata-cursors;
      name = "Bibata-Modern-Classic";
      size = 16;
    };
  };
  gtk = {
    enable = true;
    colorScheme = "dark";
  };
  programs.man.enable = false;
  home.file.".tmux.conf".source = "${ohMyTmux}/.tmux.conf";
  home.file.".tmux.conf.local".text = builtins.readFile "${ohMyTmux}/.tmux.conf.local" + ''
    set -g default-shell "${pkgs.nushell}/bin/nu"
    set -g default-command ""
    tmux_conf_new_window_retain_current_path=true
    set -g default-terminal "tmux-256color" #!important
    set -as terminal-features ",xterm-kitty:RGB,xterm-kitty:extkeys"
    # OMP wraps Kitty graphics in tmux's DCS passthrough envelope.
    set -g allow-passthrough on #!important
    set -g extended-keys on
    set -g extended-keys-format csi-u
#    set -as terminal-features 'xterm-kitty:extkeys'

    set -g set-titles on #!important
    tmux_conf_theme_terminal_title='#{pane_title}'
    # Use application-supplied titles (shell directory or OMP thread) for tabs.
    set -g automatic-rename-format "#{pane_title}" #!important

    # Match Kitty's current Dank palette and rounded powerline tabs.
    tmux_conf_theme_status_fg='#bec8c9'
    tmux_conf_theme_status_bg='#0e1415'
    tmux_conf_theme_left_separator_main='\uE0B4'
    tmux_conf_theme_right_separator_main='\uE0B6'
    tmux_conf_theme_window_status_fg='#bec8c9'
    tmux_conf_theme_window_status_bg='#0e1415'
    tmux_conf_theme_window_status_current_fg='#003739'
    tmux_conf_theme_window_status_current_bg='#80d4d8'
    tmux_conf_theme_message_fg='#003739'
    tmux_conf_theme_message_bg='#80d4d8'
    tmux_conf_theme_message_command_fg='#80d4d8'
    tmux_conf_theme_message_command_bg='#0e1415'
    tmux_conf_theme_mode_fg='#003739'
    tmux_conf_theme_mode_bg='#80d4d8'
    tmux_conf_theme_window_status_format='#I #{?window_bell_flag,!,}#{?window_activity_flag,*,}#W'
    tmux_conf_theme_window_status_current_format="$tmux_conf_theme_window_status_format"
    tmux_conf_theme_window_status_activity_fg='default'
    tmux_conf_theme_window_status_activity_bg='default'
    tmux_conf_theme_window_status_activity_attr='none'
    tmux_conf_theme_window_status_bell_fg='default'
    tmux_conf_theme_window_status_bell_bg='default'
    tmux_conf_theme_window_status_bell_attr='none'
    tmux_conf_theme_window_status_last_fg='default'
    tmux_conf_theme_window_status_last_bg='default'
    tmux_conf_theme_window_status_last_attr='none'
    # Keep the first tab flush left; retain the rounded separators elsewhere.
    set -g window-status-current-format "#[fg=#0e1415,bg=#80d4d8,none]#{?window_start_flag, ,}#[fg=#003739,bg=#80d4d8,bold] #I #{?window_bell_flag,!,}#{?window_activity_flag,*,}#W #[fg=#80d4d8,bg=#0e1415]" #!important
    set -g monitor-activity on
    set -g bell-action other

    tmux_conf_theme_status_left=""
    tmux_conf_theme_status_right=" #{username}#{root} | #{hostname} "
    tmux_conf_theme_status_right_fg='#dde4e3,#003739'
    tmux_conf_theme_status_right_bg='#3b4344,#b1cccd'
    tmux_conf_theme_status_right_attr='none,bold'

    set -g mouse on
    # Forward wheel input to mouse-aware TUIs (including over SSH); otherwise scroll history.
    bind -n WheelUpPane if -F -t = '#{||:#{pane_in_mode},#{mouse_any_flag}}' 'send-keys -M' 'copy-mode -e' #!important
    # Scrolling over the status bar must not switch windows.
    unbind -n WheelUpStatus #!important
    unbind -n WheelDownStatus #!important

    # Kitty forwards these sequences instead of handling its own tabs.
    set -s user-keys[0] "\e[900~"
    set -s user-keys[1] "\e[901~"
    set -s user-keys[2] "\e[902~"
    bind -n User0 new-window -c "#{pane_current_path}"
    bind -n User1 previous-window
    bind -n User2 next-window
  '';
  services.lorri.enable = true;
  # Dux 2.0 retains the upstream dank-material-shell option and dms CLI/config paths.
  # Use the flakes' stock package sets to reuse caches instead of host-wide CUDA variants.
  programs.dank-material-shell = {
    enable = true;
    package = dux-shell.packages.${system}.default;
    systemd.enable = true;
  };
  programs.dsearch.enable = true;
  programs.dux-files = {
    enable = true;
    package = dux-files.packages.${system}.default;
    systemd.enable = true;
  };
  programs.dank-calendar = {
    enable = true;
    package = dux-calendar.packages.${system}.default;
    systemd.enable = true;
  };
  fonts.fontconfig = {
    enable = true;
    defaultFonts = {
      emoji = [ "Noto Color Emoji" ];
      monospace = [
        "Iosevka"
        "Iosevka NF"
        "FiraCode Nerd Font Mono"
      ];
      sansSerif = [ "Inter" ];
      serif = [ "Noto Serif" ];
    };
  };
#  # Merge only the LoC bar layout; keep OMP's other runtime settings writable.
#  home.activation.ompLocStatusLine = {
#    before = [ ];
#    after = [ "writeBoundary" "ompConfig" ];
#    data = ''
#      run ${config.programs.omp.package}/bin/omp config set statusLine.preset custom
#      run ${config.programs.omp.package}/bin/omp config set statusLine.leftSegments '["vim","model","mode","path","git","status","pr"]'
#      run ${config.programs.omp.package}/bin/omp config set statusLine.rightSegments '["session_name","token_total","cost","context_pct"]'
#      run ${config.programs.omp.package}/bin/omp config set statusLine.showHookStatus false
#    '';
#  };

  programs = {
    omp.enable = true;
#    omp.package = omp.packages.${system}.default.override (args: {
#      craneLib = args.craneLib // {
#        # Vendored jaq crates inherit lints; Crane strips them from the dummy workspace.
#        cleanCargoToml = params:
#          pkgs.lib.recursiveUpdate (args.craneLib.cleanCargoToml params) {
#            workspace.lints =
#              (builtins.fromTOML (builtins.readFile "${omp}/Cargo.toml")).workspace.lints;
#          };
#      };
#    });
    nix-monitor.enable = true;
    nix-monitor.rebuildCommand = [
      "bash"
      "-c"
      "cd /home/dan/projects/dotfiles; nh os switch ."
    ];
    # Prototype. Set to true and rebuild, then switch it with `unified-desktop on` and `off`.
    unified-desktop.enable = true;
    zen-browser = {
      enable = true;
      extraPrefs = ''
        user_pref("media.webrtc.camera.allow-pipewire", true);
      '';
      extraPrefsFiles = [
        (builtins.path {
          path = ./uc.js;
          name = "config.js";
        })
      ];
    };
    fish = {
      enable = true;
      shellInit = ''
        source ~/.config/fish/config-old.fish
      '';
      plugins = with pkgs.fishPlugins; [
        {
          name = "grc";
          src = grc.src;
        }
        {
          name = "tide";
          src = tide.src;
        }
      ];
    };
    nushell = {
      enable = true;

      configFile.text = "source base-config.nu";
    };
    # vscode = {
    #   enable = true;
    # };
    difftastic.enable = true;
    difftastic.git.enable = true;
    git = {
      enable = true;
      settings = {
        user.name = "Daniel Bulant";
        user.email = "danbulant@gmail.com";
        pull.rebase = false;
        pull.ff = "only";
        gpg.format = "ssh";
        commit.gpgsign = true;
        gpg.ssh.allowedSignersFile = "/home/dan/allowed_signers";
      };
      signing = {
        signByDefault = true;
        key = "/home/dan/.ssh/id_ed25519";
      };
    };
    gitui.enable = true;
    btop.enable = true;
    bat.enable = true;
    lsd.enable = true;
    fastfetch.enable = true;
    direnv.enable = true;
    direnv.nix-direnv.enable = true;
  };
  services.kdeconnect.enable = true;
  services.kdeconnect.indicator = true;
  services.blueman-applet.enable = true;
  services.mpris-proxy.enable = true;
  xdg = {
    mimeApps = {
      enable = true;
      # Register code/config formats too: Zed only advertises text/plain.
      associations.added = config.xdg.mimeApps.defaultApplications;

      defaultApplications =
        let
          defaultsFor = desktop: types: pkgs.lib.genAttrs types (_: [ desktop ]);
        in
        defaultsFor "zen-beta.desktop" [
          "x-scheme-handler/http"
          "x-scheme-handler/https"
          "x-scheme-handler/chrome"
          "text/html"
          "application/xhtml+xml"
          "application/x-extension-htm"
          "application/x-extension-html"
          "application/x-extension-shtml"
          "application/x-extension-xhtml"
          "application/x-extension-xht"
        ]
        // defaultsFor "dev.zed.Zed.desktop" [
          "text/plain"
          "application/x-zerosize"
          "text/markdown"
          "text/x-nix"
          "text/x-python"
          "text/x-shellscript"
          "application/x-shellscript"
          "text/x-c"
          "text/x-csrc"
          "text/x-chdr"
          "text/x-c++src"
          "text/x-c++hdr"
          "text/x-java"
          "text/x-rust"
          "text/rust"
          "text/x-go"
          "text/javascript"
          "application/javascript"
          "application/x-javascript"
          "application/typescript"
          "application/json"
          "application/ld+json"
          "application/toml"
          "text/x-toml"
          "application/yaml"
          "application/x-yaml"
          "text/yaml"
          "text/x-yaml"
          "application/xml"
          "text/xml"
          "text/css"
          "text/x-scss"
          "text/x-sass"
          "text/x-makefile"
          "text/x-cmake"
          "text/x-log"
          "text/x-tex"
          "text/x-typst"
          "text/vnd.typst"
          "text/csv"
          "text/tab-separated-values"
          "application/sql"
          "application/x-php"
          "application/x-ruby"
          "application/x-perl"
          "x-scheme-handler/zed"
        ]
        // defaultsFor "org.kde.gwenview.desktop" [
          "image/avif"
          "image/gif"
          "image/heif"
          "image/jpeg"
          "image/jxl"
          "image/png"
          "image/bmp"
          "image/x-eps"
          "image/x-icns"
          "image/x-ico"
          "image/vnd.microsoft.icon"
          "image/x-portable-bitmap"
          "image/x-portable-graymap"
          "image/x-portable-pixmap"
          "image/x-xbitmap"
          "image/x-xpixmap"
          "image/tiff"
          "image/x-psd"
          "image/x-webp"
          "image/webp"
          "image/x-tga"
          "image/x-xcf"
          "image/openraster"
          "image/svg+xml"
          "image/svg+xml-compressed"
          "application/x-krita"
        ]
        // defaultsFor "okularApplication_pdf.desktop" [
          "application/pdf"
          "application/x-gzpdf"
          "application/x-bzpdf"
        ]
        // defaultsFor "okularApplication_epub.desktop" [ "application/epub+zip" ]
        // defaultsFor "okularApplication_ghostview.desktop" [
          "application/postscript"
          "application/x-gzpostscript"
          "application/x-bzpostscript"
        ]
        // defaultsFor "okularApplication_dvi.desktop" [
          "application/x-dvi"
          "application/x-gzdvi"
          "application/x-bzdvi"
        ]
        // defaultsFor "okularApplication_djvu.desktop" [
          "image/vnd.djvu"
          "image/vnd.djvu+multipage"
        ]
        // defaultsFor "okularApplication_xps.desktop" [
          "application/oxps"
          "application/vnd.ms-xpsdocument"
        ]
        // defaultsFor "okularApplication_comicbook.desktop" [
          "application/x-cbr"
          "application/x-cbz"
          "application/x-cbt"
          "application/x-cb7"
          "application/vnd.comicbook+zip"
          "application/vnd.comicbook-rar"
        ]
        // defaultsFor "okularApplication_mobi.desktop" [ "application/x-mobipocket-ebook" ]
        // defaultsFor "okularApplication_fb.desktop" [ "application/x-fictionbook+xml" ]
        // defaultsFor "mpv.desktop" [
          "video/mp4"
          "video/mpeg"
          "video/mp2t"
          "video/x-matroska"
          "video/webm"
          "video/quicktime"
          "video/x-msvideo"
          "video/vnd.avi"
          "video/x-ms-wmv"
          "video/x-flv"
          "video/x-m4v"
          "video/ogg"
          "video/3gpp"
          "video/3gpp2"
          "audio/mpeg"
          "audio/mp4"
          "audio/aac"
          "audio/flac"
          "audio/ogg"
          "audio/opus"
          "audio/x-opus+ogg"
          "audio/x-vorbis+ogg"
          "audio/x-wav"
          "audio/vnd.wave"
          "audio/x-aiff"
          "audio/x-matroska"
          "audio/webm"
          "audio/x-ms-wma"
          "audio/x-ape"
          "audio/x-wavpack"
          "audio/x-mpegurl"
          "audio/mpegurl"
          "audio/x-scpls"
          "application/ogg"
          "application/x-mpegurl"
          "application/vnd.apple.mpegurl"
          "application/x-cue"
        ]
        // defaultsFor "org.kde.ark.desktop" [
          "application/zip"
          "application/vnd.rar"
          "application/x-rar"
          "application/x-rar-compressed"
          "application/x-7z-compressed"
          "application/x-tar"
          "application/x-compressed-tar"
          "application/x-bzip-compressed-tar"
          "application/x-bzip2-compressed-tar"
          "application/x-xz-compressed-tar"
          "application/x-lzma-compressed-tar"
          "application/x-zstd-compressed-tar"
          "application/gzip"
          "application/x-bzip"
          "application/x-bzip2"
          "application/x-xz"
          "application/x-lzma"
          "application/zstd"
          "application/x-lz4"
          "application/x-lzip"
          "application/x-cpio"
          "application/x-archive"
          "application/x-java-archive"
          "application/vnd.ms-cab-compressed"
        ]
        // defaultsFor "org.qbittorrent.qBittorrent.desktop" [
          "application/x-bittorrent"
          "x-scheme-handler/magnet"
        ]
        // defaultsFor "org.wireshark.Wireshark.desktop" [
          "application/vnd.tcpdump.pcap"
          "application/x-pcapng"
        ]
        // defaultsFor "com.github.xournalpp.xournalpp.desktop" [
          "application/x-xoj"
          "application/x-xojpp"
          "application/x-xopp"
          "application/x-xopt"
        ]
        // {
          "inode/directory" = [ "org.kde.dolphin.desktop" ];
          "x-scheme-handler/discord" = [ "vesktop.desktop" ];
        };
    };
  };

}
