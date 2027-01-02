# common/https — shared internal HTTPS reverse proxy

## Purpose

Reusable NixOS module (`homelab.https`) imported by `common/default.nix` on
every host. It always trusts the internal CA root certificate, and when enabled
runs Caddy with the shared internal CA and serves the host's `.home` vhosts.

## Ownership

- Module: `common/https/default.nix`; public root cert: `common/https/internal-ca.crt`.
- Root private key: `internal_ca_key` in `profiles/servers/secrets.yaml`,
  declared as `sops.secrets.internal_ca_key` only when `homelab.https.enable` is
  true (`root:caddy`, mode `0440`, path `/run/secrets/internal_ca_key`).
- Hosts declare their sites in `hosts/<host>/https.nix` and set
  `homelab.https.enable = true`.

## Local Contracts

- `homelab.https.sites.<name>` options: `upstream` (origin URL), `aliases`,
  `headerUp` (request-header rewrites inside the proxy) and `extraConfig`
  (extra Caddyfile directives in the site block). Every vhost gets
  `tls { issuer internal { ca homelab } }`, Caddy's HTTP→HTTPS redirect and an
  access log under `/var/log/caddy/`.
- The module opens firewall TCP 80 and 443. `skip_install_trust` is set because
  trust is managed through `security.pki` on NixOS and by installing
  `internal-ca.crt` on phones/tablets; `.home` has no public TLD, so no public
  CA can sign it. Android native apps do not trust user-installed CAs — they use
  the tailnet path until a publicly trusted name exists.
- The shared CA is Caddy's `pki.ca.homelab`: root cert committed + private key
  from sops; each host generates its own intermediate under `/var/lib/caddy`.
  Rotating the CA means replacing `internal-ca.crt`, updating `internal_ca_key`
  in sops, redeploying every host with `homelab.https.enable`, and reinstalling
  the root on client devices.

## Verification

- `nix eval --raw '.#nixosConfigurations.<host>.config.services.caddy.globalConfig'`
- `nix eval --raw '.#nixosConfigurations.<host>.config.system.build.toplevel.drvPath'`
- Built Caddyfile adapts with `caddy adapt --config <path>/Caddyfile`.
- After deploy: `systemctl status caddy`, `ss -ltn | grep -E ':(80|443)'`.

## Child DOX Index

No child AGENTS.md files — flat module directory.
