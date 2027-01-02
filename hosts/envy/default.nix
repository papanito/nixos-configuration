{ lib, pkgs, ... }: {
  imports = [
    ./adguard.nix
    ./hardware.nix
    ./homeassistant.nix
    ./https.nix
    ./jellyfin.nix
    ./networking.nix
    ./rclone.nix
  ];

  # dbus-broker reload exits 4 during activation ("Failed to reload
  # dbus-broker.service"), aborting switch-to-configuration; restart the unit
  # when it changes instead. mkForce: dbus.nix sets reloadIfChanged to true.
  systemd.services.dbus-broker.reloadIfChanged = lib.mkForce false;
}
