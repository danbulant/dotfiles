{ config, lib, pkgs, modulesPath, ... }:

let
  # Set this to true only after nvme0n1p2 has been LUKS-encrypted (see
  # lukssetup.txt). If it is true while the partition is still plain
  # btrfs, the initrd waits for a LUKS device that does not exist.
  rootOnLuks = false;
in
{
  imports =
    [ (modulesPath + "/installer/scan/not-detected.nix")
    ];

  config = lib.mkMerge [ {

  boot.initrd.availableKernelModules = [ "nvme" "xhci_pci" "ahci" "usbhid" "usb_storage" "sd_mod" ];
  boot.initrd.kernelModules = [ ];
  boot.kernelModules = [ "kvm-amd" ];
  boot.extraModulePackages = [ ];

  fileSystems."/" =
    { device = "/dev/disk/by-uuid/fed55c45-d36d-444d-82d0-e38a6c46f970";
      fsType = "btrfs";
      options = [ "subvol=@" ];
    };
  fileSystems."/media/large" =
    { device = "/dev/disk/by-uuid/30f7482a-34d9-408b-8ccc-318788ff6b8d";
      fsType = "btrfs";
    };

  fileSystems."/boot" =
    { device = "/dev/disk/by-uuid/3CC7-A154";
      fsType = "vfat";
      options = [ "fmask=0077" "dmask=0077" ];
    };

  swapDevices = lib.mkIf (!rootOnLuks)
    [ { device = "/dev/disk/by-uuid/7b5ed8d5-2831-462e-9b1f-8cd230f3ca25"; }
    ];

  # Enables DHCP on each ethernet and wireless interface. In case of scripted networking
  # (the default) this is the recommended approach. When using systemd-networkd it's
  # still possible to use this option, but it's recommended to use it in conjunction
  # with explicit per-interface declarations with `networking.interfaces.<interface>.useDHCP`.
  networking.useDHCP = lib.mkDefault true;

  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
  hardware.cpu.amd.updateMicrocode = lib.mkDefault config.hardware.enableRedistributableFirmware;
  }

  (lib.mkIf rootOnLuks {
    # The partition UUID survives encryption, and the btrfs UUID above is
    # unchanged inside the mapper, so fileSystems."/" needs no change.
    boot.initrd.luks.devices.cryptroot = {
      device = "/dev/disk/by-partuuid/334da65a-652b-4bf7-bbaf-28ec4f023900";
      allowDiscards = true;
      bypassWorkqueues = true;
    };

    # The swap partition gets a fresh random key on every boot, so it is
    # addressed by partition UUID; its filesystem UUID changes on each boot.
    # This rules out hibernation.
    swapDevices = [ {
      device = "/dev/disk/by-partuuid/eee655db-2cc1-4215-a357-e64bdcaab2e6";
      randomEncryption.enable = true;
    } ];

    # Remote unlock over the LAN: ssh -p 2224 root@192.168.1.230
    # Tailscale is not running in the initrd, so this only works on the LAN.
    boot.initrd.availableKernelModules = [ "r8169" ];
    boot.initrd.systemd.network.networks."10-lan" = {
      matchConfig.Driver = "r8169"; # enp7s0
      networkConfig.DHCP = "yes";
      # Identify by MAC (networkd defaults to DUID) so the router hands out
      # the same lease as in the booted system (192.168.1.230).
      dhcpV4Config.ClientIdentifier = "mac";
    };
    # Ask for the passphrase as soon as someone logs in.
    boot.initrd.systemd.users.root.shell = "/bin/systemd-tty-ask-password-agent";
    boot.initrd.network = {
      enable = true;
      ssh = {
        enable = true;
        # 22 is the normal sshd; 2222 and 2223 are used elsewhere. A separate
        # port keeps the initrd host key out of the main known_hosts entry.
        port = 2224;
        # Stored unencrypted in the initrd on /boot; it must never be the
        # real host key. Generate it before building (see lukssetup.txt).
        hostKeys = [ "/etc/secrets/initrd/ssh_host_ed25519_key" ];
        authorizedKeys = [
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIG1yxl76keHPppUdWR00qe3SLOWp6rKz5bX0/9eQ/yls"
        ];
      };
    };
  })
  ];
}
