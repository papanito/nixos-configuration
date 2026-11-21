{
  lib,
  config,
  pkgs,
  nixosVersion,
  home-manager,
  sops-nix,
  ...
}:
let
  # True when the sops module declares the principal secret in this eval.
  # Guards against evals where `sops.secrets.<name>` is force-nulled; a
  # declared (even stub) secret always gets a `.path`, so the ISO counts as
  # wired and its fallback password comes from the ISO module itself.
  sopsHasPassword =
    (config.sops.secrets ? default_password) && (config.sops.secrets.default_password ? path);
in
{
  users.users.nixos = {
    isNormalUser = true;
    extraGroups = [
      "wheel"
      "networkmanager"
      "video"
      "docker"
    ];
    # Principal (ongoing) password: read from the sops-decrypted file when
    # sops is wired up. The file at /run/secrets/default_password is
    # sops-managed, so the principal follows sops rotation automatically.
    #
    # The options are mutually exclusive (only one may be non-null, or the
    # users module warns about ambiguous precedence on every eval):
    # - sops wired (normal host evals): the sops-decrypted file is the principal.
    # - sops unwired (live ISO evaluation): `initialPassword` is the fallback,
    #   and the ISO module sets it explicitly anyway (see flake.nix custom-iso).
    # initialHashedPassword stays null so nixpkgs never sets a placeholder
    # hash that would compete with both.
    hashedPasswordFile = lib.mkIf sopsHasPassword config.sops.secrets.default_password.path;
    initialPassword = lib.mkIf (!sopsHasPassword) "nixos";
    # Prevent nixpkgs from setting a placeholder hash that would override
    # both `hashedPasswordFile` and `initialPassword`.
    initialHashedPassword = lib.mkForce null;
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOrOn3Kj/+ztMtQAaq4pVvXgTsIs1ZOqQDbsA+nJMuRM nixos@homelab from clawfinger"
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFTCwPNpVjW6R9vqpKgNSWgGS5hZMZcHwexAMl7E/OI2 nixos@homelab from clawfinger"
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJ91S1yRB15KxFHvko7/ZtyUumrD44RZI4HkLpED/iRE paperless-sync-key"
      # Used by the nixos-configuration GitLab pipeline (shell runner on
      # envy17) to deploy via Panix (panix.yml). Private key lives in the
      # protected CI variable NIXOS_SSH_KEY_FILE. Rotated 2026-11-19: the
      # 2026-11-18 ed25519 key was printed into an aborted validate job
      # trace (pipeline 3085516035, job 18155452345) — never authorized on
      # any host because no deploy succeeded after the rotation.
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPiiO/IFTvF7Aj26rqFOtalg+BJU3YfFzU3srShhTwGd ci-deploy@nixos-configuration"
      #''command="sudo rsync --server --daemon -vlogDtpr.",no-agent-forwarding,no-port-forwarding,no-pty ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJ91S1yRB15KxFHvko7/ZtyUumrD44RZI4HkLpED/iRE  paperless-sync-key''
    ];
  };
}
