# Edit this configuration file to define what should be installed on
# your system.  Help is available in the configuration.nix(5) man page
# and in the NixOS manual (accessible by running ‘nixos-help’).

{
  config,
  pkgs,
  options,
  lib,
  dux-greeter,
  ...
}:
{
  imports = [
    dux-greeter.nixosModules.default
  ];
  hardware.nvidia.dynamicBoost.enable = lib.mkForce false;
  services.sunshine = {
    enable = true;
    autoStart = true;
    capSysAdmin = true;
    openFirewall = true;
  };
  programs.steam.extraPackages = with pkgs; [
    hidapi
    pulseaudio
  ];

  virtualisation.incus.enable = true;
  services.earlyoom.enable = true;

  nixpkgs.config.permittedInsecurePackages = [
    "olm-3.2.16"
    "cinny-unwrapped-4.2.3"
    "cinny-4.2.3"
    "libsoup-2.74.3"
    "dotnet-sdk-wrapped-7.0.410"
    "dotnet-sdk-7.0.410"
    "dotnet-runtime-6.0.36"
    "dotnet-sdk-wrapped-6.0.428"
    "dotnet-sdk-6.0.428"
    "electron-33.4.11"
  ];

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  boot.supportedFilesystems = [ "ntfs" ];

  nix.daemonCPUSchedPolicy = "idle";
  nix.daemonIOSchedClass = "idle";

  services.resolved = {
    enable = true;
    settings.Resolve = {
      DNS = [ "127.0.0.1:5053" ];
      # No global ~. domain: a VPN's ~. must override the normal upstream.
      Domains = [ ];
      FallbackDNS = [ ];
    };
  };

  networking.networkmanager = {
    enable = true;
    dns = "systemd-resolved";
    plugins = with pkgs; [
      networkmanager-openconnect
      networkmanager-openvpn
    ];
    dispatcherScripts = [
      {
        # Keep NetworkManager's DHCP DNS, but use it only for GitLab.
        # A specific route beats Tailscale/VPN ~.; other queries keep their routing.
        source = pkgs.writeShellScript "gitlab-dhcp-dns" ''
          set -euo pipefail
          export LC_ALL=C
          case "$2" in
            up|dhcp4-change|dhcp6-change|reapply|dns-change) ;;
            *) exit 0 ;;
          esac
          ${pkgs.networkmanager}/bin/nmcli -t -f DEVICE,TYPE,STATE device status |
            while IFS=: read -r device type state; do
              case "$type:$state" in
                ethernet:connected*|wifi:connected*)
                  ${config.systemd.package}/bin/resolvectl domain "$device" "~gitlab.au.dk"
                  ${config.systemd.package}/bin/resolvectl default-route "$device" no
                  ;;
              esac
            done
        '';
      }
    ];
  };

  services.dnscrypt-proxy = {
    enable = true;
    # See https://github.com/DNSCrypt/dnscrypt-proxy/blob/master/dnscrypt-proxy/example-dnscrypt-proxy.toml
    settings = {
      sources.public-resolvers = {
        urls = [
          "https://raw.githubusercontent.com/DNSCrypt/dnscrypt-resolvers/master/v3/public-resolvers.md"
          "https://download.dnscrypt.info/resolvers-list/v3/public-resolvers.md"
        ];
        minisign_key = "RWQf6LRCGA9i53mlYecO4IzT51TGPpvWucNSCh1CBM0QTaLn73Y7GFO3"; # See https://github.com/DNSCrypt/dnscrypt-resolvers/blob/master/v3/public-resolvers.md
        cache_file = "/var/lib/dnscrypt-proxy/public-resolvers.md";
      };

      listen_addresses = [ "127.0.0.1:5053" ];
      ipv6_servers = false;
      block_ipv6 = !false;

      require_dnssec = true;
      require_nolog = false;
      require_nofilter = true;
    };
  };

  time.timeZone = lib.mkForce "Europe/Prague";
  i18n.defaultLocale = "en_US.UTF-8";
  i18n.supportedLocales = [
    "cs_CZ.UTF-8/UTF-8"
    "en_GB.UTF-8/UTF-8"
    "en_US.UTF-8/UTF-8"
  ];
  i18n.extraLocaleSettings = {
    LC_ADDRESS = "cs_CZ.UTF-8";
    LC_IDENTIFICATION = "cs_CZ.UTF-8";
    LC_MEASUREMENT = "cs_CZ.UTF-8";
    LC_MONETARY = "cs_CZ.UTF-8";
    LC_NAME = "cs_CZ.UTF-8";
    LC_NUMERIC = "cs_CZ.UTF-8";
    LC_PAPER = "cs_CZ.UTF-8";
    LC_TELEPHONE = "cs_CZ.UTF-8";
    LC_TIME = "en_GB.UTF-8";
  };
  services.xserver.xkb = {
    layout = "us";
    variant = "";
  };

  # Keep console Alt+arrows from switching VTs; Ctrl+Alt+Fn remains available.
  console.keyMap = pkgs.writeText "us-no-alt-vt.map" ''
    include "${pkgs.kbd}/share/keymaps/i386/qwerty/us.map.gz"
    alt keycode 105 = Left
    alt keycode 106 = Right
  '';

  services.printing.enable = true;
  hardware.sane.enable = true;
  hardware.acpilight.enable = true;
  services.pulseaudio.enable = false;
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
  };
  security.pam.loginLimits = [
    {
      domain = "*";
      type = "soft";
      item = "nofile";
      value = "64000";
    }
  ];
  services.geoclue2.enable = true;
  services.localtimed.enable = true;
  services.lorri.enable = true;
  services.blueman.enable = true;
  qt.enable = true;
  hardware.bluetooth.enable = true;
  hardware.bluetooth.powerOnBoot = true;
  programs.wireshark.enable = true;
  programs.partition-manager.enable = true;
  time.hardwareClockInLocalTime = true;

  fonts.fontDir.enable = true;
  fonts.enableDefaultPackages = true;
  # https://github.com/NixOS/nixpkgs/issues/409986
  environment.etc."xdg/menus/applications.menu".source = ./dolphin.menu;

  users.users.dan = {
    isNormalUser = true;
    description = "Dan";
    extraGroups = [
      "i2c"
      "networkmanager"
      "wheel"
      "docker"
      "fuse"
      "video"
      "wireshark"
      "gamemode"
      "scanner"
      "lp"
      "kvm"
      "adbusers"
      "dialout"
    ];
    shell = pkgs.fish;
    packages = with pkgs; [
      kdePackages.kate
    ];
  };
  nix.settings.trusted-users = [
    "root"
    "@wheel"
    "dan"
  ];

  environment.sessionVariables.NIXOS_OZONE_WL = "1";

  nix.settings = {
    substituters = [
      "https://cache.nixos.org"
      "https://nix-community.cachix.org"
      "https://hyprland.cachix.org"
      "https://nix-gaming.cachix.org"
      "https://colmena.cachix.org"
      "https://install.determinate.systems"
      "https://rusic.cachix.org"
      "https://cache.nixos-cuda.org"
    ];
    trusted-public-keys = [
      "hyprland.cachix.org-1:a7pgxzMz7+chwVL3/pzj6jIBMioiJM7ypFP8PwtkuGc="
      "nix-gaming.cachix.org-1:nbjlureqMbRAxR1gJ/f3hxemL9svXaZF/Ees8vCUUs4="
      "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
      "cache.flakehub.com-3:hJuILl5sVK4iKm86JzgdXW12Y2Hwd5G07qKtHTOcDCM="
      "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
      "rusic.cachix.org-1:WXMpGpamblLUiJtcoxBxGGGGwIcWxGPJBUxarLiqWmw="
      "cache.nixos-cuda.org:74DUi4Ye579gUqzH4ziL9IyiJBlDpMRn9MBN8oNan9M="
      "colmena.cachix.org-1:7BzpDnjjH8ki2CT3f6GdOk7QAzPOl+1t3LvTLXqYcSg="
    ];
  };

  programs.hyprland = {
    enable = true;
    # Publish the managed login session that activates Dux's graphical-session target.
    withUWSM = true;
  };
  xdg.portal = {
    enable = true;
    extraPortals = with pkgs; [
      xdg-desktop-portal-gtk
    ];
    config = {
      common.default = [
        "hyprland"
        "gtk"
      ];
      common."org.freedesktop.impl.portal.ScreenCast" = [ "hyprland" ];
      common."org.freedesktop.impl.portal.RemoteDesktop" = [ "hypr-kdeconnect" ];
      hyprland = {
        default = [
          "hyprland"
          "gtk"
        ];
        "org.freedesktop.impl.portal.FileChooser" = [ "gtk" ];
        "org.freedesktop.impl.portal.ScreenCast" = [ "hyprland" ];
        "org.freedesktop.impl.portal.RemoteDesktop" = [ "hypr-kdeconnect" ];
      };
    };
  };
  systemd.user.services.plasma-xdg-desktop-portal-kde = {
    unitConfig = {
      Description = "Xdg Desktop Portal For KDE";
      PartOf = "graphical-session.target";
      After = "plasma-core.target";
      ConditionEnvironment = "XDG_CURRENT_DESKTOP=KDE";
    };
    serviceConfig = {
      ExecStart = "${pkgs.kdePackages.xdg-desktop-portal-kde}/libexec/xdg-desktop-portal-kde";
      BusName = "org.freedesktop.impl.portal.desktop.kde";
      Slice = "session.slice";
      Restart = "no";
    };
  };
  programs.dms-greeter = {
    enable = true;
    compositor.name = "niri";
    configHome = "/home/dan";
  };
  # Dux Greeter otherwise falls back to whichever session desktop file finishes loading
  # first. Seed its per-boot memory so the UWSM-managed session is deterministic.
  systemd.tmpfiles.settings."20-dux-greeter-default-session" = {
    "/var/lib/dms-greeter/.local".d = {
      user = "greeter";
      group = "greeter";
      mode = "0750";
    };
    "/var/lib/dms-greeter/.local/state".d = {
      user = "greeter";
      group = "greeter";
      mode = "0750";
    };
    "/var/lib/dms-greeter/.local/state/memory.json"."f+" = {
      user = "greeter";
      group = "greeter";
      mode = "0640";
      argument = builtins.toJSON {
        lastSessionDesktopId = "hyprland-uwsm";
        lastSuccessfulUser = "dan";
      };
    };
  };
  security.pam.services.login.kwallet = {
    enable = true;
    forceRun = true;
    package = pkgs.kdePackages.kwallet-pam;
  };
  # UWSM imports PAM_KWALLET5_LOGIN during environment preparation, but
  # ksecretd also needs the compositor environment to initialize Qt. Wait for
  # UWSM to publish WAYLAND_DISPLAY before handing over the PAM credentials.
  systemd.user.services.plasma-kwallet-pam = {
    description = "Unlock KWallet from PAM credentials";
    after = [ "wayland-session-waitenv.service" ];
    wantedBy = [ "graphical-session.target" ];
    partOf = [ "graphical-session.target" ];
    serviceConfig = {
      ExecStart = "${pkgs.kdePackages.kwallet-pam}/libexec/pam_kwallet_init";
      Type = "simple";
      Slice = "background.slice";
      Restart = "no";
    };
  };

  services.logind.settings.Login = {
    HandlePowerKey = "suspend";
  };

  environment.etc."/xdg/menus/plasma-applications.menu".text =
    builtins.readFile "${pkgs.kdePackages.plasma-workspace}/etc/xdg/menus/plasma-applications.menu";

  programs.hyprlock.enable = true;
  programs.gamemode.enable = true;
  programs.fish.enable = true;
  # Fix dynamic binaries from outside of nix
  programs.nix-ld = {
    enable = true;
    libraries =
      options.programs.nix-ld.libraries.default
      ++ (with pkgs; [
        libdrm
        mesa
        libxkbcommon
        openssl
        icu
        libGL
        libva
        libelf
        libpulseaudio
      ]);
  };
  services.openssh.enable = true;
  services.tailscale = {
    enable = true;
    useRoutingFeatures = "both";
    openFirewall = true;
    extraUpFlags = lib.mkDefault [ "--advertise-exit-node" ];
  };
  hardware.opentabletdriver.enable = true;
  virtualisation.docker = {
    enable = true;
    enableOnBoot = false;
  };

  services.avahi.enable = true;

  boot = {
    # Shortcuts for fixing things
    # alt+sysrq (prtsc) + key
    # h: Print help to the system log.
    # f: Trigger the kernel oom killer.
    # s: Sync data to disk before triggering the reset options below.
    # e: SIGTERM all processes except PID 0.
    # i: SIGKILL all processes except PID 0.
    # b: Reboot the system.
    kernel.sysctl."kernel.sysrq" = 1;
    # Tuned for zram: prefer compressed RAM swap over dropping page cache,
    # and don't read ahead on swap-in (zram has no seek cost).
    kernel.sysctl."vm.swappiness" = 150;
    kernel.sysctl."vm.page-cluster" = 0;

    # Default (LTS) kernel lacks newer hardware support, e.g. the Logitech
    # Lightspeed c547 receiver in hid-logitech-dj (added in 6.19).
    kernelPackages = pkgs.linuxPackages_latest;

    kernelParams = [
      "delayacct"
      "initcall_blacklist=sysfb_init"
      "boot.shell_on_fail"
      "loglevel=3"
      "rd.systemd.show_status=false"
      "rd.udev.log_level=3"
      "udev.log_priority=3"
    ];

    # OBS Studio virtual camera
    extraModulePackages = with config.boot.kernelPackages; [
      (v4l2loopback.overrideAttrs (old: {
        # NixOS runs depmod after merging modules; per-package indexes collide.
        makeFlags = old.makeFlags ++ [ "DEPMOD=true" ];
      }))
      #lenovo-legion-module
    ];
    extraModprobeConfig = ''
      options v4l2loopback devices=1 video_nr=1 card_label="OBS Cam" exclusive_caps=1
      options nvidia_drm modeset=1 fbdev=1
    '';
  };
  boot.loader.timeout = 5;

  # zram (prio 5) is used before disk swap (prio -1).
  zramSwap = {
    enable = true;
    algorithm = "zstd";
    memoryPercent = 50;
  };

  services.udev.extraRules = ''
    SUBSYSTEM=="usb", ATTR{idVendor}=="054c", GROUP="users", MODE="0660"
  '';

  # App image support
  boot.binfmt.registrations.appimage = {
    wrapInterpreterInShell = false;
    interpreter = "${pkgs.appimage-run}/bin/appimage-run";
    recognitionType = "magic";
    offset = 0;
    mask = ''\xff\xff\xff\xff\x00\x00\x00\x00\xff\xff\xff'';
    magicOrExtension = ''\x7fELF....AI\x02'';
  };

  services.gvfs.enable = true;
  services.udisks2.enable = true;
  services.ratbagd = {
    enable = true;
    # 0.18 lacks the G502 X PLUS device file and its G502X_PLUS/INDEX_OFFSET quirks.
    package = pkgs.libratbag.overrideAttrs (old: {
      version = "0.18-unstable-2026-11-22";
      src = pkgs.fetchFromGitHub {
        owner = "libratbag";
        repo = "libratbag";
        rev = "1aec93b2f81036014063fb8a9ac194a1c71bdec8";
        hash = "sha256-DzDe8ErX5ylWB2WEorrG1Q9jELQYQX+3K8Z10AfJGiU=";
      };
      # nixpkgs backports upstream commit 1f4efda9, already included in this rev.
      patches = builtins.filter (
        p: !(pkgs.lib.hasInfix "1f4efda9553a5efbbd5be49def22f993ef1410ca" (toString p))
      ) (old.patches or [ ]);
    });
  };

  environment.systemPackages = with pkgs; [
    udisks
    solaar
    # 0.8 lacks the G502 X PLUS image.
    (piper.overrideAttrs (old: {
      version = "0.8-unstable-2026-11-22";
      src = fetchFromGitHub {
        owner = "libratbag";
        repo = "piper";
        rev = "341be18240b2af3b99189902e6850ffe358b811c";
        hash = "sha256-R5qMdv+Mwxe/OHI0YMN3HtvrZDKM1WAlYzIkUQ28HP8=";
      };
    }))
    logitech-udev-rules
    exfat
    exfatprogs
    git
    #    nvtopPackages.full
    btop
    lshw
    hyprpolkitagent

    #    lenovo-legion

    # required for quickshell config; needs to be here for them to be included in import/plugin path
    kdePackages.qt5compat
    kdePackages.qtdeclarative
    kdePackages.qtlocation
    kdePackages.qtlocation.dev
    kdePackages.qtpositioning
    kdePackages.qtpositioning.dev
    kdePackages.kirigami
    kdePackages.kirigami-addons
    kdePackages.kirigami-addons.dev
    #    libsForQt5.appstream-qt
    #    libsForQt5.kcoreaddons
    #libsForQt5.kirigami2
    kdePackages.syntax-highlighting

    (python313.withPackages (
      ps: with ps; [
        build
        pillow
        cffi
        libsass
        material-color-utilities
        materialyoucolor
        numpy
        packaging
        pillow
        psutil
        pycparser
        pyproject-hooks
        pywayland
        setproctitle
        setuptools
        setuptools-scm
        wheel

        pwntools
        construct
        cryptography
        fusepy
        mcp
        pip
        pycryptodome
        pycryptodomex
        pyfatfs
        setuptools
        wheel
      ]
    ))
  ];

  nixpkgs.config = {
    allowUnfree = true;
    cudaSupport = true;
    android_sdk.accept_license = true;
  };

  documentation.man.enable = false;

  hardware.graphics = {
    enable = true;
    # Steam support
    enable32Bit = true;
  };
  hardware.enableRedistributableFirmware = true;

  hardware.enableAllFirmware = true;
  services.upower.enable = true;
  services.power-profiles-daemon.enable = false;
  services.tlp = {
    enable = true;
    settings = {
      USB_DENYLIST = "04d9:a0b8";
      CPU_ENERGY_PERF_POLICY_ON_AC = "balance_power";
      CPU_ENERGY_PERF_POLICY_ON_BAT = "balance_power";
    };
  };
  powerManagement.enable = true;
  powerManagement.cpuFreqGovernor = "schedutil";
  hardware.cpu.intel.updateMicrocode = true;

  security.polkit.enable = true;

  services.create_ap = {
    enable = false;
    settings = {
      INTERNET_IFACE = "eno1";
      WIFI_IFACE = "wlp4s0";
      SSID = "nixos.create_ap.enable";
      PASSPHRASE = "";
    };
  };

  # Open ports in the firewall.
  networking.firewall.allowedTCPPorts = [
    57621 # Spotify app discovery
    42000
    42001
    1716 # kdeconnect
  ];
  networking.firewall.allowedUDPPorts = [
    5353 # Google cast discovery
    42000 # warpinator
    42001 # warpinator
    67
    68 # dhcp
    1716 # kdeconnect
  ];
  # Or disable the firewall altogether.
  networking.firewall.enable = false;
  hardware.wooting.enable = true;

  services.syncthing = {
    enable = true;
    openDefaultPorts = true;
  };
  services.lldpd.enable = true;
  systemd.services.syncthing.environment.STNODEFAULTFOLDER = "true";

  # This value determines the NixOS release from which the default
  # settings for stateful data, like file locations and database versions
  # on your system were taken. It‘s perfectly fine and recommended to leave
  # this value at the release version of the first install of this system.
  # Before changing this value read the documentation for this option
  # (e.g. man configuration.nix or on https://nixos.org/nixos/options.html).
  system.stateVersion = "25.11"; # Did you read the comment?

  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];

  # /etc/hosts :)
  networking.extraHosts = "";
}
