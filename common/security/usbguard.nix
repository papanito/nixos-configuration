{
  config,
  pkgs,
  lib,
  ...
}:
let
  inherit (lib) mkIf mkOption types;
  cfg = config.modules.security.usbguard;
in
{
  options.modules.security.usbguard = {
    enable = lib.mkEnableOption "usbguard";

    allowedUsers = mkOption {
      type = types.listOf types.str;
      default = [
        "root"
        "nixos"
      ];
      description = "List of users allowed to interact with the USBGuard daemon via IPC.";
    };

    rules = mkOption {
      type = types.lines;
      # allow id 1209:beee # Solokey
      # allow id 04e8:6860 # SGS Fold Nightwish
      default = ''
        allow id 04e8:6860
        allow id 1209:beee
        allow id 1a81:2014 # USB Keyboard (composite HID)
        allow id 1c4f:0054 # Gaming Mouse (composite HID)
        allow id 046d:08e5 # Logitech HD Pro Webcam C920 (video + audio)

        # DisplayLink dock (hotplug; presentDevicePolicy=allow only covers boot)
        allow id 2109:0822 # VIA Labs USB3.1 hub
        allow id 2109:1822 # VIA Labs USB3.1 hub
        allow id 2109:2822 # VIA Labs USB2.0 hub
        allow id 2109:3822 # VIA Labs USB3.1 hub
        allow id 2109:4822 # VIA Labs USB2.0 hub
        allow id 2109:6822 # VIA Labs USB2.0 hub
        allow id 2109:8822 # VIA Labs USB Billboard
        allow id 17e9:7000 # DisplayLink dock (composite)

        # Block suspicious combinations FIRST
        reject with-interface all-of { 08:*:* 03:00:* }
        reject with-interface all-of { 08:*:* 03:01:* }
        reject with-interface all-of { 08:*:* e0:*:* }
        reject with-interface all-of { 08:*:* 02:*:* }

        # Allow legitimate single-purpose devices
        allow with-interface equals { 08:*:* }
        allow with-interface equals { 03:*:* }
      '';
      description = "The USBGuard policy rules.";
    };
  };

  config = mkIf cfg.enable {
    services.usbguard = {
      dbus.enable = true;
      enable = true;
      # Reference the list from the option
      IPCAllowedUsers = cfg.allowedUsers;

      presentDevicePolicy = "allow";
      rules = cfg.rules;
    };

    environment.systemPackages = [ pkgs.usbguard ];
  };
}
