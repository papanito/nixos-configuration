{ pkgs, lib, ... }:
{
  imports = [
    ./disko.nix
    ./hardware.nix
    ./users.nix
    ./hermes.nix
    ./gitlab-runner.nix
    ./https.nix
    ./factory-sandbox.nix
    ./factory-wake.nix
  ];

  # envy17 was installed via nixos-anywhere without sops age keys on the
  # installer, so /run/secrets/default_password was empty at first boot.
  # The hosts-level `users.users.<name>.initialPassword = lib.mkForce "nixos"`
  # (removed 2026-11-21) papered over that window — but ever since sops
  # decrypts here (runner tokens come from it), the dual stack was only
  # producing the users-module "multiple password options" eval warning.
  # The password model lives in profiles/servers/users/{nixos,root}.nix:
  # principal = hashedPasswordFile (sops), fallback "nixos" only when sops
  # is unwired. If this host is ever RE-PROVISIONED without sops keys,
  # reinstate that mkForce pair here during the bootstrap window.
  #
  # NOTE: do not `sops.secrets.default_password = lib.mkForce null` — sops-nix
  # types `sops.secrets.<name>` as a submodule, not nullable, and rejects
  # `null` during eval with "is not of type 'submodule'".
  # dbus-broker reload exits 4 during activation ("Failed to reload
  # dbus-broker.service"), aborting switch-to-configuration; restart the unit
  # when it changes instead. mkForce: dbus.nix sets reloadIfChanged to true.
  systemd.services.dbus-broker.reloadIfChanged = lib.mkForce false;
}
