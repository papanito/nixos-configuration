{ lib, config, pkgs, sops-nix, ...}:
{
  # allow nix-copy to live system
  users.users.root = {
    openssh.authorizedKeys.keys = lib.mkForce [ ];
    # Principal password: sops-decrypted file when sops is wired, initial
    # password otherwise — mutually exclusive (only one option non-null, or
    # the users module warns about ambiguous precedence on every eval). The
    # nix-clone of this rationale lives in profiles/servers/users/nixos.nix.
    hashedPasswordFile = lib.mkIf ((config.sops.secrets ? default_password) &&
      (config.sops.secrets.default_password ? path))
      config.sops.secrets.default_password.path;
    initialPassword =
      lib.mkIf (!((config.sops.secrets ? default_password) &&
        (config.sops.secrets.default_password ? path)))
        "nixos";
    # Prevent nixpkgs from setting a placeholder hash that would override
    # both `hashedPasswordFile` and `initialPassword`.
    initialHashedPassword = lib.mkForce null;
  };
}
