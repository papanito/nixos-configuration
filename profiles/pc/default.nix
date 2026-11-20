{
  lib,
  config,
  pkgs,
  inputs,
  ...
}:
{
  imports = [
    ./development.nix
    ./fonts.nix
    ./dms.nix
    ./kde.nix
    ./gnome.nix
    ./multimedia.nix
    ./office.nix
    ./wine.nix
  ];

  environment.systemPackages = with pkgs; [
    lsix # ls for images
    ptyxis # Terminal
    tilix # terminal
    glances # system monitor
    imgcat # It's like cat, but for images
    pinentry-tty # GnuPG’s interface to passphrase inputt
    gtop # graphic top
    nushell # terminal
    carapace # Multi-shell multi-command argument completer
    watchman # Watches files and takes action when they change
    pueue # A daemon for managing long running shell commands
  ];

  # Watchman reads its global config from the compiled-in /etc/watchman.json;
  # per-root ignore rules belong in <root>/.watchmanconfig. The old
  # ~/.watchman.json was never read (and its max_count_entries/fscache_size
  # options no longer exist).
  environment.etc."watchman.json".text = builtins.toJSON {
    # Pre-size crawl tables for large trees instead of rehashing mid-crawl.
    hint_num_dirs = 262144;
    suppress_recrawl_warnings = true;
  };

  # loosen security hardening for pcs
  modules.security = {
    allowBluetooth = true;
    allowGeoclue = true;
    allowAvahi = true;
    allowModemManager = true;
    allowAccountsDaemon = true;
    allowUdisks = true;
    pam = {
      disabledWrappers = [
        "su"
        "sudoedit"
        "sg"
        "pkexec"
      ];
    };
    usbguard = {
      enable = true;
      allowedUsers = [ "root" "papanito" "nixos" ];
    };
  };
}
