# My NIXOS Configuration

Setup all my devices using nixos (WIP)

## General Setup

I use [nix-sops](https://github.com/Mic92/sops-nix)

```shell
nix-shell -p sops --run "sops secrets/secrets.yaml"
nix-shell -p spos --run 'sops updatekeys secrets/secrets.yaml'
```

## Deployment with Panix

Remote hosts are deployed with [panix](https://github.com/mihakrumpestar/panix) (`panix.yml` in the repo root). Panix deploys the plain flake installables `nixosConfigurations.<host>` — there is no hive or deployment wiring in `flake.nix` anymore: the `hosts` map there holds only module/static-IP metadata.

- **Remote hosts** are panix-managed: `envy` (10.0.0.10), `envy17` (10.0.0.12), `lenovo` (10.0.0.61), `rpi4-a` (10.0.0.11). Every machine deploys as `nixos@<ip>` (passwordless sudo from `profiles/servers/users/default.nix`). Panix is pinned to commit `e1988d5` in `.gitlab-ci.yml` and the devShell shim.
- **Builds** run locally on the control host and are copied to the target (`build_mode: local`, panix default). That keeps the rpi4-a aarch64 cross-build on the deploy host's disk (binfmt/qemu on clawfinger and envy17), exactly like before.
- **clawfinger** is the local workstation and is *not* in the fleet (no SSH access needed to itself). Rebuild it locally with `run0 nixos-rebuild switch --flake .#clawfinger` (the `nixreb` devShell script).
- **Secrets** stay out of scope for panix: sops-nix decrypts on the targets during activation.

```sh
# everything: tags x86 (envy, lenovo, envy17) + rpi4 (rpi4-a)
nix develop --command panix deploy -t x86,rpi4

# x86 hosts individually; keep the GitLab runner host envy17 last
nix develop --command panix deploy -t envy
nix develop --command panix deploy -t lenovo
nix develop --command panix deploy -t envy17

# Raspberry Pi (cross-built locally via binfmt)
nix develop --command panix deploy -t rpi4
```

`--output-mode console --require-all-success` are good flags for scripted runs (the CI sets both). Useful non-deploy commands:

```sh
nix develop --command panix build -t x86            # build only, no SSH to targets
nix run github:mihakrumpestar/panix/e1988d5 -- deploy -t envy17 --activation-mode test  # trial activation
nix run github:mihakrumpestar/panix/e1988d5 -- rollback -t envy17                        # back to the previous generation
nix run github:mihakrumpestar/panix/e1988d5 -- deploy --dry-run-with-inspect             # preview with real machine state
```

## Provisioning a new host (manual reference)

1. Create bootable image with fixed ip and user password/ssh_key enabled

   ```shell
   nix build ".#packages.x86_64-linux.custom-iso"
   ```

1. Boot system in live mode, which defaults to 10.0.0.250
1. Use [nixos-anywhere](https://github.com/nix-community/nixos-anywhere/blob/main/docs/quickstart.md)

   ```shell
   nix run github:nix-community/nixos-anywhere -- \
    --flake ".#FLAKE" \
   nixos@10.0.0.250
   ```

1. Deploy the system with [panix](https://github.com/mihakrumpestar/panix)

   ```shell
   nix develop --command panix deploy -t envy17,lenovo
   ```

1. Add host key to `.sops.yaml` - we use age and the key can be found in the error message

   ```shell
   [ERROR]   stderr) sops-install-secrets: Imported /etc/ssh/ssh_host_ed25519_key as age key with fingerprint ageXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX
   ```

1. Update secrets

  ```shell
  sops updatekeys profiles/servers/secrets.yaml
  sops updatekeys secrets/secrets.yaml
  ...
  ```

Alternatively you can also run:

```shell
sudo -E nixos-rebuild switch --flake '.#envy' \
  --upgrade --target-host \
  nixos@<ip> --sudo
```

If there is a problem with ssh, you can specify the key to use:

```shell
NIX_SSHOPTS="-i /home/papanito/.ssh/id_ssh_admin@envy.ed25519"
```

## CI pipeline (the normal deploy path)

Deploying by hand is the exception: merges to `main` go through GitLab CI, which validates, builds and then deploys every host with panix. The manual commands above stay the escape hatch for provisioning, runner changes and recovery.

The repository uses GitLab CI (`.gitlab-ci.yml`) with a project-scoped **shell executor** runner on `envy17` (tag `nixos-deploy`). The shell executor shares envy17's Nix store, so builds are incremental and the rpi4-a closure is cross-built locally via binfmt (`extra-platforms = aarch64-linux armv7l-linux`). CI runs panix through `nix run` with the tag pinned in the `PANIX` variable; the tag must be bumped together with the pin in `shells/default.nix`.

Pipeline behavior:

| Event | Jobs |
| :--- | :--- |
| Merge request | evaluate every host (`nix eval ...drvPath`), build all closures |
| Push/merge to `main` | evaluate, build, then `deploy:x86` (`envy`, `lenovo`, `envy17`) and `deploy:rpi4` (`rpi4-a`) |
| Manual web pipeline on `main` | play `deploy:x86`, `deploy:rpi4`, or both independently |
| Schedule (`0 3 * * */3`: Mon/Wed/Sat 03:00 Europe/Zurich) | `nix flake update`, push `chore/update-flake-lock`, create/update an MR, announce it in Google Chat |
| Schedule `nixos-cleanup` (weekly; must be created once in GitLab) | prune envy17's system generations to the last 4 and run a store-wide GC on the runner host |

Merging the automated lockfile MR runs the normal `main` pipeline, so a broken update fails at build time and is never deployed. A scheduled run never deploys by itself; the merge is the deploy trigger.

Required protected CI/CD variables:

- `CI_PUSH_TOKEN` — project access token (`nixos-ci-push-api`) with `api` + `write_repository`, used to push the update branch and create/update its MR.
- `NIXOS_SSH_KEY_FILE` — file variable containing the private key for `ci-deploy@nixos-configuration`. The matching public key is in `profiles/servers/users/nixos.nix`.
- `GOOGLE_CHAT_WEBHOOK` — protected variable with the Google Chat space webhook URL used to announce the lockfile MR. GitLab rejects masking values that contain a query string, so this variable stays unmasked; the job only passes it to `curl` and never echoes it. When unset, the notification step logs a message and is skipped.

One-time bootstrap after changing runner config or the CI key:

```sh
# From clawfinger, using your personal key (already authorized)
nix develop --command panix deploy -t x86,rpi4

# restartIfChanged/stopIfChanged are disabled for the runner, so apply the
# new unit once manually:
ssh nixos@10.0.0.12 'sudo systemctl restart gitlab-runner'
```

After the restart, GitLab → Settings → CI/CD → Runners should show `nixos-deploy-envy17` online. Keep fork pipelines disabled (`ci_allow_fork_pipelines_to_run_in_parent_project = false`): shell jobs execute directly on envy17.

## Cloud & Networking

What leaves the LAN is declarative too: hosts join the tailnet on boot, the homelab is published without opening inbound ports, and provider-side state is managed as code.

|What|How|
|----|-----------|
|[Tailscale](https://tailscale.com/)|[`common/tailscale.nix`](./common/tailscale.nix) joins every host (clawfinger, envy, envy17, lenovo, rpi4-a) to the tailnet. `useRoutingFeatures = "client"` relaxes the firewall's reverse-path check without making any host a subnet router or exit node. The auth key comes from `secrets/secrets.yaml` via sops, so `tailscaled-autoconnect` joins on boot with no manual `tailscale up` — it must stay reusable, non-ephemeral and pre-approved.|
|Internal HTTPS|[`common/https`](./common/https/AGENTS.md) runs Caddy on the service hosts and serves the `.home` names (`paperless.home`, `jellyfin.home`, `homeassistant.home`, `adguard.home`, `hermes.home`) over HTTPS with a shared internal CA; HTTP redirects to HTTPS. The root cert is `common/https/internal-ca.crt` (install it on phones/tablets), the CA key is sops-managed in `profiles/servers/secrets.yaml`. Tailnet access stays on the ts.net/IP paths.|
|[Cloudflare Tunnel](https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/)|[`hosts/clawfinger/networking/cloudflare.nix`](./hosts/clawfinger/networking/cloudflare.nix) installs `cloudflared` and `cloudflare-warp` so homelab services are reachable without inbound ports. Origin certificates live in `~/.cloudflared/`; the WARP service is wired but disabled.|
|[Cloudflare Workers](https://www.cloudflare.com/products/workers/)|Edge functions and static assets built and deployed with `wrangler` from the project repos (`wrangler.jsonc` + `wrangler.production.jsonc`, e.g. eventcompass). Not part of this flake.|
|[Backblaze B2](https://www.backblaze.com/cloud-storage) + [restic](https://restic.net/)|[`profiles/servers/restic.nix`](./profiles/servers/restic.nix) enables `services.restic.backups.b2`: encrypted, deduplicated snapshots of `/var/lib` pushed daily to `b2:<bucket>/<host>`. The repo password and B2 keys are sops secrets rendered into `restic.env`; `autorestic` is installed alongside, and a Google Chat notifier reports success and failure.|
|[GitLab](https://gitlab.com/)|Primary CI/CD and secrets backend — see [CI pipeline](#ci-pipeline-the-normal-deploy-path). Deploy credentials are protected CI/CD variables (`CI_PUSH_TOKEN`, `NIXOS_SSH_KEY_FILE`), and the runner is a project-scoped shell executor on envy17.|
|[Terraform](https://developer.hashicorp.com/terraform)|Provider-side state as code: [`hosts/terraform/terraform/variables.tfvars`](./hosts/terraform/terraform/variables.tfvars) holds the Cloudflare account and zone IDs, so zones and DNS changes are reviewed instead of clicked. Local tooling (`terraform`, `cloudflared`, `wrangler`, `restic`) comes from the dotfiles repo.|

## Raspberry PI

Follows <https://github.com/nvmd/nixos-raspberrypi?tab=readme-ov-file>

1. Build image

  ```shell
  nix build '.#nixosConfigurations.rpi4-demo.config.system.build.sdImage'
  ```

1. Unzstd image

  ```shell
  unzstd result/sd-image/nixos-sd-image-rpi4-uboot.img.zst -o nixos-sd-image-rpi4-uboot.img
  ```

1. Burn it to sdcard

  ```shell
  sudo dd if=nixos-sd-image-rpi4-uboot.img of=/dev/sda bs=4M status=progress
  ```
