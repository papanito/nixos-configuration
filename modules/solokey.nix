{
  lib,
  config,
  pkgs,
  ...
}:

let
  cfg = config.modules.solokey;
in
{
  options.modules.solokey = {
    enable = lib.mkEnableOption "enable pam using solokey";
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = with pkgs; [
      solo2-cli
      pam_u2f
      libfido2
    ];

    security.pam = {
      # `control` and `settings` stay global; enabling u2f globally would put a
      # touch wait in front of every password prompt (sshd, cups, runuser, su,
      # gdm-launch-environment), including dialogs that cannot render the cue.
      u2f = {
        control = "sufficient";
        settings = {
          cue = true;
          authfile = "/etc/security/fido2_keys";
        };
      };

      services = {
        login.u2f.enable = true; # GDM unlock/login (gdm-password substacks login)
        "polkit-1".u2f.enable = true; # run0 elevation prompts
      };
    };

    # https://github.com/solokeys/solo2-cli/blob/main/70-solo2.rules
    services.udev.packages = [
      pkgs.libfido2
      pkgs.yubikey-personalization
      (pkgs.writeTextFile {
        name = "wally_udev";
        text = ''
          # NXP LPC55 ROM bootloader (unmodified)
          SUBSYSTEM=="hidraw", ATTRS{idVendor}=="1fc9", ATTRS{idProduct}=="0021", TAG+="uaccess"
          # NXP LPC55 ROM bootloader (with Solo 2 VID:PID)
          SUBSYSTEM=="hidraw", ATTRS{idVendor}=="1209", ATTRS{idProduct}=="b000", TAG+="uaccess"
          # Solo 2
          SUBSYSTEM=="tty", ATTRS{idVendor}=="1209", ATTRS{idProduct}=="beee", TAG+="uaccess"
          # Solo 2
          SUBSYSTEM=="usb", ATTRS{idVendor}=="1209", ATTRS{idProduct}=="beee", TAG+="uaccess"
        '';
        destination = "/etc/udev/rules.d/70-solo2.rules";
      })
    ];

    services.udev.extraRules = ''
      ACTION=="remove",\
      ENV{ID_BUS}=="usb",\
      ENV{ID_MODEL_ID}=="0407",\
      ENV{ID_VENDOR_ID}=="1050",\
      ENV{ID_VENDOR}=="Yubico",\
      RUN+="${pkgs.systemd}/bin/loginctl lock-sessions"
    '';
  };
}

# The pam module comes with a configration tool that can be used to create the keys-strings in the configration for your SoloKeys. Simply plugin your solokey into the USB port and then in a terminal run the following command:
#
# pamu2fcfg > ~/.config/Yubico/u2f_keys
# pamu2fcfg -n >> ~/.config/Yubico/u2f_keys
#
# Testing:
# nix-shell -p pamtester
# pamtester login <username> authenticate
# pamtester sudo <username> authenticate
