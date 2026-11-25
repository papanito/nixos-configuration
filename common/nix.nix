{ lib, nixosVersion, ... }:
{
  # This value determines the NixOS release from which the default
  # settings for stateful data, like file locations and database versions
  # on your system were taken. It‘s perfectly fine and recommended to leave
  # this value at the release version of the first install of this system.
  # Before changing this value read the documentation for this option
  # (e.g. man configuration.nix or on https://nixos.org/nixos/options.html).
  system.stateVersion = nixosVersion; # Did you read the comment?

  # Limit nixos entries for systemd-boot to not fill the boot partition
  boot.loader.systemd-boot.configurationLimit = lib.mkDefault 5;
  nix = {
    extraOptions = ''
      experimental-features = nix-command flakes
      # Force HTTP/1.1 for cache fetches. HTTP/2 framing-layer stream errors
      # (HTTP 206, curl error) hit large nar fetches from cache.nixos.org,
      # especially on the RPi build target. HTTP/1.1 is rock-solid here.
      http2 = false
    '';
    # Automatic Garbage Collection
    gc = {
      dates = "daily";
      automatic = true;
      # Never catch up on a missed run at boot: a catch-up GC deletes a large
      # backlog while the desktop is still starting (nix-gc took 2m35s and
      # competed with restic and session startup). Skipped runs wait for the
      # next calendar slot instead.
      persistent = false;
      randomizedDelaySec = "1h";
      options = "--delete-older-than 30d";
    };
    settings = {
      auto-optimise-store = true;
      min-free = 1073741824; # 1GB
      max-free = 2147483648; # 2GB
      # Tells Nix this machine can natively run these architectures (via binfmt)
      extra-platforms = [
        "aarch64-linux"
        "armv7l-linux"
      ];

      # Crucial: Allow the daemon to download substitutes for these platforms
      builders-use-substitutes = true;
      substituters = [
        "https://cache.nixos.org"
        "https://nix-community.cachix.org"
        "https://nixos-raspberrypi.cachix.org"
        "https://nixos-configuration.cachix.org"
      ];
      trusted-public-keys = [
        "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
        "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
        "nixos-raspberrypi.cachix.org-1:4iMO9LXa8BqhU+Rpg6LQKiGa2lsNh/j2oiYLNOQ5sPI="
        "nixos-configuration.cachix.org-1:dmaMl2SX7/VRV1qAQRntZaNEkRyMcuqjb7H+B/2jlF0="
      ];
    };
  };

  # GC is pure background maintenance: keep it out of the way of interactive
  # work. `nix-collect-garbage` on btrfs is metadata-heavy, so this is an I/O
  # priority change as much as a CPU one.
  systemd.services.nix-gc.serviceConfig = {
    Nice = 19;
    IOSchedulingClass = "idle";
    CPUWeight = 20;
    IOWeight = 20;
  };

  # Channel-based auto-upgrade: hosts do not have this flake checked out, so
  # flake-only flags (--update-input/--no-write-lock-file) would make the
  # upgrade service fail on every run.
  system.autoUpgrade = {
    enable = true;
    flags = [
      "-L" # print build logs
    ];
    dates = "02:00";
    randomizedDelaySec = "45min";
  };
}
