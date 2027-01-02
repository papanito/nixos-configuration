{ ... }:
{
  imports = [
    ./networking
    ./console.nix
    ./docker-cleanup.nix
    ./https
    ./packages.nix
    ./nix.nix
    ./nix-cleanup.nix
    ./kernel.nix
    ./sops.nix
    ./security
    ./system.nix
    ./systemd.nix
    ./tailscale.nix
    ./tmpfs.nix
  ];
  environment.etc."fuse.conf".text = ''
    user_allow_other
  '';

  # silence ACPI "errors" at boot shown before NixOS stage 1 output (default is 4)
  boot = {
    consoleLogLevel = 3;
  };

  services.fwupd.enable = true;
}
