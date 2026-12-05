{ lib, pkgs, ... }:

{
  services.jellyfin = {
    enable = true;
    openFirewall = true;
  };

  # common/kernel.nix sets user.max_user_namespaces=0, so systemd cannot create
  # the namespace PrivateUsers=yes asks for: the unit dies at step USER
  # (status 217) and the deploy aborts with exit 4. Keep the namespaces off and
  # the rest of the unit hardening intact.
  systemd.services.jellyfin.serviceConfig.PrivateUsers = lib.mkForce false;

  # host-specific packages
  environment.systemPackages = with pkgs; [
    jellyfin-web
    jellyfin-ffmpeg
    sqlite
  ];

  fileSystems."/media" = {
    device = "/dev/sda1";
    fsType = "ext4";
    options = [
      "defaults"
      "user"
    ];
  };
}
