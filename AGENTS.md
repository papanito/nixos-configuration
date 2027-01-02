# DOX framework

- DOX is highly performant AGENTS.md hierarchy installed here
- Agent must follow DOX instructions across any edits

## Core Contract

- AGENTS.md files are binding work contracts for their subtrees
- Work products, source materials, instructions, records, assets, and durable docs must stay understandable from the nearest applicable AGENTS.md plus every parent AGENTS.md above it

## Read Before Editing

1. Read the root AGENTS.md
2. Identify every file or folder you expect to touch
3. Walk from the repository root to each target path
4. Read every AGENTS.md found along each route
5. If a parent AGENTS.md lists a child AGENTS.md whose scope contains the path, read that child and continue from there
6. Use the nearest AGENTS.md as the local contract and parent docs for repo-wide rules
7. If docs conflict, the closer doc controls local work details, but no child doc may weaken DOX

Do not rely on memory. Re-read the applicable DOX chain in the current session before editing.

## Update After Editing

Every meaningful change requires a DOX pass before the task is done.

Update the closest owning AGENTS.md when a change affects:

- purpose, scope, ownership, or responsibilities
- durable structure, contracts, workflows, or operating rules
- required inputs, outputs, permissions, constraints, side effects, or artifacts
- user preferences about behavior, communication, process, organization, or quality
- AGENTS.md creation, deletion, move, rename, or index contents

Update parent docs when parent-level structure, ownership, workflow, or child index changes. Update child docs when parent changes alter local rules. Remove stale or contradictory text immediately. Small edits that do not change behavior or contracts may leave docs unchanged, but the DOX pass still must happen.

## Hierarchy

- Root AGENTS.md is the DOX rail: project-wide instructions, global preferences, durable workflow rules, and the top-level Child DOX Index
- Child AGENTS.md files own domain-specific instructions and their own Child DOX Index
- Each parent explains what its direct children cover and what stays owned by the parent
- The closer a doc is to the work, the more specific and practical it must be

## Child Doc Shape

- Create a child AGENTS.md when a folder becomes a durable boundary with its own purpose, rules, responsibilities, workflow, materials, or quality standards
- Work Guidance must reflect the current standards of the project or user instructions; if there are no specific standards or instructions yet, leave it empty
- Verification must reflect an existing check; if no verification framework exists yet, leave it empty and update it when one exists

Default section order:
- Purpose
- Ownership
- Local Contracts
- Work Guidance
- Verification
- Child DOX Index

## Style

- Keep docs concise, current, and operational
- Document stable contracts, not diary entries
- Put broad rules in parent docs and concrete details in child docs
- Prefer direct bullets with explicit names
- Do not duplicate rules across many files unless each scope needs a local version
- Delete stale notes instead of explaining history
- Trim obvious statements, repeated rules, misplaced detail, and warnings for risks that no longer exist

## Closeout

1. Re-check changed paths against the DOX chain
2. Update nearest owning docs and any affected parents or children
3. Refresh every affected Child DOX Index
4. Remove stale or contradictory text
5. Run existing verification when relevant
6. Report any docs intentionally left unchanged and why

## User Preferences

When the user requests a durable behavior change, record it here or in the relevant child AGENTS.md

### Working copy

- All edits happen in the dev clone `~/Projects/papanito/nixos-configuration`. Never write to `/etc/nixos`: it is the root-owned deployed checkout (`root:root`, not writable by the user), and its README/config can lag the dev clone. Commit in the dev clone and deploy from there via CI or `panix deploy`; treat `/etc/nixos` as read-only reference.

### Deployment rules

- Remote hosts (envy, envy17, lenovo, rpi4-a) are deployed with **panix** (github:mihakrumpestar/panix), config in `panix.yml`. Panix deploys the plain installables `nixosConfigurations.<host>` — no hive/agent wiring lives in `flake.nix` (the `hosts` map there is metadata for modules/static-IP only). Machines SSH as `nixos@<ip>`; activation elevates with sudo (passwordless, `profiles/servers/users/default.nix`). Never `nixos-rebuild` remotely on this repo. Standard runs: `nix develop --command panix deploy -t <host|tag>`; tags `x86` = envy,lenovo,envy17, `rpi4` = rpi4-a; hosts deploy **in parallel** (no concurrency cap since 2026-11-21, user preference — the colmena-era `-p 1` serial cap is gone; re-add `max_concurrency: 1` under `flags.runtime` in panix.yml to go serial).
- Panix is pinned by commit (`e1988d5` = v0.12.0 + 5 commits, since no tag carries the periodic progress logging from upstream issue #37; switch to a tag once one exists) in three places that must be bumped together: `.gitlab-ci.yml` (`PANIX` variable), `shells/default.nix` (devShell shim), README deploy commands. CI fetches it with `nix run`; the nixpkgs fleet `nix.conf` already carries every substituter, so panix's inner `nix build`/`nix copy` see the caches without `--accept-flake-config` (the deploying user is NOT a trusted user on clawfinger).
- Panix console/JSON modes log a `workflow_progress` line every 10s (per machine: phase, status, elapsed, tail of the running command's output) — `flags.logging.progress_interval` in `panix.yml` or `--logging.progress-interval`, `0s` disables. Per-command output still only appears at `command_end`, so CI keeps `--log` + log artifacts.
- rpi4-a (aarch64) is cross-built on the deploy host with panix's `build_mode: local` (default): the build runs locally under binfmt/qemu and only the closure is copied. Both clawfinger (`hosts/clawfinger/hardware.nix`) and the CI runner host (`hosts/envy17/gitlab-runner.nix`) enable `boot.binfmt.emulatedSystems` for `aarch64-linux` and `armv7l-linux`. Deploy with `nix develop --command panix deploy -t rpi4`.
- rpi4-a build economics: the RPi cachix serves **only the current default kernel version** of the `nixos-raspberrypi` flake (older pins get neither narinfo nor NARs — upstream issue `nvmd/nixos-raspberrypi#302`), and its `nixpkgs-rpi` rev must equal that flake's lock. Keep the two RPi pins in sync with the current head (bump both together; the flake comment shows the scheme). A drifted pin pushes the whole kernel build into qemu on x86 deploy hosts, which does not finish inside any sane CI window (observed kills at 2 h, 4 h, 12 h). The CI ceilings (`timeout: 12h` command, 13h job) and `--out-links --out-links-dir=/var/lib/gitlab-runner/panix-outlinks` remain as safety slack; the fleet cachix (see below) carries the own-built copies.
- **Fleet cachix** (`wyssmann-homelab`, public, signing `wyssmann-homelab.cachix.org-1:EPvdyLW5lbcqAxYQye58k/7KY1zX8dBIq9PgkaGwhJk=`): build jobs push their closures after success (`cachix push`, in-job via `nix run nixpkgs#cachix`; token in the masked, unprotected var `CACHIX_AUTH_TOKEN` — unprotected by intent, so MR pipelines inherit it). Every fleet host's daemon has the cache in its substituters, keeping the built kernel+units available to all hosts and independent of the broken upstream NARs. Cache content: only paths absent from cache.nixos.org (cachix skips upstream), well under the free 5 GB.
- clawfinger is the LOCAL workstation and is NOT in the panix fleet: it is the control host for manual deploys and has no sshd route through panix's own machine list. Deploy it locally from the repo root with `run0 nixos-rebuild switch --flake .#clawfinger`.
- panix.yml schema rules: `nix.build_flags` lives at `fleet.nix` (a copy under `flags` aborts **every** build job within seconds on a schema error), and `panix eval` must pass locally before pushing any panix.yml change.
- CI shell-step rules, learned the hard way: GitLab folds multi-line YAML list items into a single line — use literal blocks (`- |`) when newlines matter; panix log filenames carry an epoch (copy artifacts with `panix-*.log` globs); panix logs live in `/var/lib/gitlab-runner/panix-logs` outside the workspace (a log inside the checkout dirties the git tree and parallel nix builds race on `.git/index.lock`, dying in ~100 ms); jobs killed mid-flight leave a stale lock that `git clean` never removes (the before_script purge covers it); the cachix push stays non-blocking until the cachix 1.11.1 silent-hang is understood.
- One host per commit: a change touching multiple `hosts/<name>/` entries gets one commit per host (`fix[envy]: …`, `fix[envy17]: …`) — never combined `[host1+host2]` subjects.
- After an MR merge, sync immediately: origin `main` moves past the local branch (which GitLab deletes on merge), and commits stacked on the stale branch are invisible to every `main` pipeline. Cut fresh from current origin/main or rebase before adding more.
- CI deployment lives in `.gitlab-ci.yml` and runs on the project-scoped shell runner on envy17 (tag `nixos-deploy`). A schedule (cron `0 3 * * */3`, Mon/Wed/Sat 03:00 Europe/Zurich) updates `flake.lock`, opens/updates an MR, and announces it in Google Chat; the schedule never deploys. The validate job also pre-flights a cachix **write** with a unique tiny path and, when the protected CI key is present, **SSH auth to every deploy host** — a stale or read-only token, or a host with stale `authorized_keys`, fails validation before panix builds anything (skipped on MR pipelines, which lack protected variables). A second schedule, `nixos-cleanup` (created once in GitLab, weekly — the job filters on that name), prunes envy17's system generations to the last 4 and runs a store-wide GC on the runner host: the job sshs to itself as `nixos` and elevates with passwordless sudo, because pruning needs root and the shell jobs run as gitlab-runner. Both schedules filter on `$CI_PIPELINE_NAME` (update excludes `nixos-cleanup`, cleanup matches only it), so they never cross-trigger. Merges to `main` run `panix build` jobs (one per arch group; with `--log` artifacts so full per-command output stays downloadable — console mode only reports a 10s progress line with the output tail) then three deploy jobs: `deploy:x86` (`envy` → `lenovo`), `deploy:envy17` (its own stage, run from lenovo's `deploy-envy17` shell runner — activating envy17 stops its own runner, so the job must not live there) and `deploy:rpi4` (`rpi4-a`), each a single-host `panix deploy -t <host> --output-mode console --require-all-success`. Manual web pipelines on `main` offer every deploy job independently, so the Pi can be skipped. Required protected CI variables: `CI_PUSH_TOKEN` (project access token, `api` + `write_repository`), `NIXOS_SSH_KEY_FILE` (file variable with the `ci-deploy@nixos-configuration` private key; its public key is in `profiles/servers/users/nixos.nix`), and `GOOGLE_CHAT_WEBHOOK` (protected webhook used for the MR notification, optional; GitLab cannot mask query-string URLs, so it stays unmasked and is never echoed). Keep fork pipelines disabled in GitLab: shell-executor jobs run directly on envy17.
- **Never activate envy17 from a job running on envy17**: the switch stops `gitlab-runner.service` underneath that job, panix gets SIGTERM mid-activation and leaves the host half-switched — profile on the new generation, `/run/current-system` on the old, `NetworkManager`, `gitlab-runner` and `hermes-*` stopped (2026-12-10 and 2026-12-12, issue #3). CI enforces this with `deploy:envy17`, which runs on lenovo's `deploy-envy17` runner; `deploy:x86` stops at `lenovo`. The `gitlab-runner-recover` timer restores the runner within two minutes, so later jobs recover, but a job running on envy17 during its own activation still dies: deploy envy17 from clawfinger with `panix deploy -t envy17`, or from the lenovo runner.
- **dbus-broker is never touched during activation** (`common/systemd.nix`: `reloadIfChanged = false`, `restartIfChanged = false` and `restartTriggers = []`, fleet-wide, system **and** user units — dbus.nix sets `restartTriggers = [ configDir ]`, which switch-to-configuration honors regardless of `restartIfChanged`, so any nixpkgs bump or policy edit restarted the bus mid-switch): nixpkgs bumps change its unit file, and a reload (exit 4) or a stop+start restart kills switch-to-configuration's own D-Bus transport mid-wait, failing every deploy with `disconnected from D-Bus?` / `Failed to reload dbus-broker.service`. The unit change instead takes effect at the next reboot **or** the daily `dbus-broker-live-update` timer (05:00, root, outside any switch): it restarts the broker only when the running binary differs from the generation
  or the bus policy changed — a sub-second bus blip, so never-rebooted servers stay current without deploy-time bus teardown. The policy hash covers both `/etc/dbus-1` (system.conf) and the generation's `share/dbus-1/system.d` (per-service policies are symlinks into the store, read through with `find -L`); hashing only `/etc/dbus-1` missed newly added services, which is how envy's `bluetooth.service` failed with `Request to own name refused by policy` right after Home Assistant pulled bluez in (fixed live with `sudo systemctl restart dbus-broker`). A fleet-wide **pre-activation hook** (`panix.yml` `fleet.activation_hooks.pre`) starts `dbus.socket` + `dbus-broker` before every activation (no-op when healthy), so a bus left dead by an earlier failed switch self-heals on the next deploy. The per-host `mkForce` stanzas in lenovo/envy/envy17 `default.nix` are redundant now but harmless. deploy-rs reported the old symptom as `disconnected from D-Bus` even while `/run/current-system` moved. Recovery if the bus dies mid-deploy (pre-fix hosts): `ssh nixos@10.0.0.61 'sudo -n systemctl start dbus-broker'`, verify units, rerun.

### DevShell

- `nix develop` hands over to an interactive **zsh** (full user config) via the `shells/default.nix` shellHook — user preference over nix's default bash. Scripted use is unaffected: `nix develop --command X` runs X directly in the dev env without the hook.
- `nixreb` syncs the clone to `/etc/nixos`, then builds the working tree's toplevel first (no activation). If that build stops on a missing `requireFile` source it prints the URL and offers to `nix-prefetch-url` it, then retries once per round (up to 3); any other build error aborts with the log before the system is touched. The preflight builds the working tree, not `/etc/nixos`, because the rsynced copy is root-owned and git refuses a cross-user repository.

### Networking

- Fleet hosts ignore ICMP echo (`net.ipv4.icmp_echo_ignore_all = 1` in `common/networking/default.nix`, kept deliberately 2026-11-18): ping against every NixOS host fails even when the host is healthy, which has caused false "host is down" impressions. Probe liveness over TCP (`nc -zw5 <ip> 22`), `tailscale status`, or ssh instead.

### Package pins

- Insecure-package exemptions live only in `flake.nix` (`nixpkgsFor.config.permittedInsecurePackages`) because that instance feeds every host (`pkgs = nixpkgsFor.${system}`). Never add `nixpkgs.config` per host.
- The name must match nixpkgs exactly, prefix included — Python packages carry the interpreter version (`python3.14-python-jose-3.5.0` on 26.11), so a Python bump or a nixpkgs rename breaks the whole toplevel eval until the pin is updated. `glances` (`profiles/pc`) is what pulls `python-jose`; dropping glances removes the need for that pin entirely. Exemptions whose package is no longer flagged (or no longer present) should be deleted, not carried along.
- `flake.nix` couples the channel and state version: `nixpkgs`/`home-manager` follow `nixos-26.11`/`release-26.11` and `nixosVersion = "26.11"` feeds `system.stateVersion` and `home.stateVersion` (`common/nix.nix`, `profiles/servers/users/default.nix`). Bump all three together on a release upgrade and check the release notes for `stateVersion`-gated default changes.
- Flakes whose Nix build is only tested against their own lock (hermes-agent) must keep the nixpkgs their own flake.lock commits, pinned by rev in `flake.nix`. Do not set `follows` to the fleet nixpkgs (breaks eval: fetch-pnpm-deps `pnpm.override` on the pm-pinned pnpm attrset) and do not let it resolve the moving `nixos-unstable` branch (breaks source builds: patchelf security patch does not apply to the 0.15.2 tarball).
- paperless-ngx (`hosts/lenovo/paperless-ngx.nix`) runs from `pkgs-unstable.paperless-ngx` (3.x) because native AI (`PAPERLESS_AI_*`) only exists since v3.0; the 26.11 module drives that package and reads `package.tiktokenCacheDir` when AI is enabled, so it sets `TIKTOKEN_CACHE_DIR` for every unit itself. It keeps `PAPERLESS_ENABLE_NLTK = false` because 3.x dropped NLTK. The module generates its own `PAPERLESS_SECRET_KEY` into `dataDir/nixos-paperless-secret-key.env` (loaded as EnvironmentFile); the sops key is supplied through `environmentFile` instead, and the template stays empty. Every paperless version bump is a one-way Django migration (3.0 requires exactly 2.20.15 as source) — back up `/var/lib/paperless/data` on lenovo before deploying. The AI API key lives in the per-host sops file `hosts/lenovo/secrets.yaml` (creation rule in `.sops.yaml`, encrypted to both admins + `server_lenovo`; edit with `sops hosts/lenovo/secrets.yaml`), rendered for the unit via the `paperless-keys.env` template in the same file. `PAPERLESS_AI_*` has no title-style knob (the UI only edits the DB `ApplicationConfiguration` row and marks env-set fields "set externally"), so the title convention is a `postPatch` prompt patch on `src/paperless_ai/prompts/classification.j2` (`hosts/lenovo/paperless-ai/0001-title-convention.patch`); re-check it against upstream's template on every paperless bump.
- RPi kernel and 26.11 modules: the pinned `nixos-raspberrypi`/`nixpkgs-rpi` pair ships a 26.05-era kernel that lacks the `target`/`buildDTBs` passthru attributes the 26.11 activation and device-tree modules read as defaults. `profiles/rpi/default.nix` therefore sets `system.boot.loader.kernelFile = "Image"` and `hardware.deviceTree.enable = false`. Do not remove them unless both RPi pins move to a nixpkgs that exports those attributes.
- `displaylink` (clawfinger: `hardware.nix`, `profiles/pc/gnome.nix` videoDrivers, `profiles/pc/kde.nix` service) comes from `requireFile`, so every version bump needs the EULA-gated Synaptics zip imported into the store once before clawfinger can rebuild. `nixreb` detects that failure, prints the URL and offers to run the `nix-prefetch-url` command for you; by hand it is: download `DisplayLink USB Graphics Software for Ubuntu<ver>-EXE.zip`, rename it to the name the build error prints (e.g. `displaylink-630.zip`), then `nix-prefetch-url file://$PWD/displaylink-630.zip` (or `nix-prefetch-url --name … <url>`). `requireFile` matches the content hash, so the path name does not matter. Nothing in the repo can carry this file.

### Boot console

- bootvine (`bootvine` flake input, enabled by `common/bootvine.nix`) runs on every non-RPi host. `flake.nix` imports its NixOS module and that file only when `isRpi` is false; rpi4-a is deliberately excluded, so do not move the enablement into `common/default.nix` or `profiles/servers` (both also evaluate for RPi).

### Kernel hardening

- `common/kernel.nix` must set neither `module.sig_enforce=1` nor `lockdown=confidentiality`. Since 26.11 the kernel builds with `CONFIG_MODULE_SIG_ALL=y` but `CONFIG_MODULE_SIG_KEY=""` and `CONFIG_SYSTEM_TRUSTED_KEYS=""`, so nixpkgs modules carry an empty signature (`modinfo` shows `sig_id: PKCS#7` with blank `signer`/`sig_key`) and **both** parameters make the kernel refuse every module that fails verification — lockdown does it at every level from `integrity` upwards, so `confidentiality` qualifies. Generations 850 and 851 on clawfinger loaded neither `nvme` nor `usbhid`, never reached the LUKS prompt and dropped into emergency mode. Kernels before 7.3.7 had `CONFIG_MODULE_SIG` unset, so both parameters looked harmless. Restoring the hardening means building and signing modules with a key of our own and enrolling it, not adding the parameters back.
- Verify a boot change with the real command line, not a trimmed one: dropping an unrelated hardening flag while testing is exactly how 851 was signed off while still unbootable. Boot one generation in QEMU against a throwaway LUKS disk (`cryptsetup luksFormat --uuid <root-uuid>`) with the full `boot.kernelParams` string and watch for the passphrase prompt.
- `boot.kernelParams` is evaluated without building: `nix eval --raw '.#nixosConfigurations.<host>.config.boot.kernelParams' --apply 'p: builtins.concatStringsSep " " p'`. Compare the generated kernel config when a channel bump changes module handling: `config.boot.kernelPackages.kernel.config` carries the `CONFIG_MODULE_SIG*`/`CONFIG_SYSTEM_TRUSTED_KEYS` values.

### Tailscale

- `common/tailscale.nix`, imported by `common/default.nix`, enables `tailscaled` on every host (clawfinger, envy, envy17, lenovo, rpi4-a). Do not re-enable it per host or in `profiles/*`.
- `useRoutingFeatures = "client"` is the fleet default in `common/tailscale.nix`: it relaxes the firewall reverse-path check for tunnel traffic but keeps IP forwarding off, so no host is a subnet router or exit node. The one exception is **envy**: `hosts/envy/networking.nix` forces `"server"`, adds `extraSetFlags = [ "--advertise-routes=10.0.0.0/24" ]` (applied by `tailscaled-set`) and sets `networking.firewall.checkReversePath = "loose"` explicitly because `"server"` drops nixpkgs' loose rp filter. That makes the AdGuard `.home` answers (`10.0.0.x`) reachable from tailnet clients once Tailscale split DNS (`home` → `100.84.162.30`) is configured in the admin console; the `10.0.0.0/24` route must be approved there too (Machines → envy → route settings). No host is an exit node.
- MagicDNS is off on clawfinger alone (`services.tailscale.extraSetFlags = [ "--accept-dns=false" ]` in `hosts/clawfinger/networking/dns.nix`): resolvconf belongs to its dnscrypt stack, so tailscaled's DNS update always fails. Fleet `*.tail6fda3.ts.net` names come from dnscrypt cloaking rules there — see `hosts/clawfinger/AGENTS.md`.
- `common/sops.nix` declares `sops.secrets.tailscale_auth_key` from `secrets/secrets.yaml` (encrypted to every host and both admins) and `common/tailscale.nix` sets it as `services.tailscale.authKeyFile`, so each host joins the tailnet on boot via `tailscaled-autoconnect` without manual `tailscale up`.
- The key must stay reusable, non-ephemeral and pre-approved: a one-shot or ephemeral key makes the other hosts fail to join, and an ephemeral key deletes the node when it goes offline. Rotate it with `sops secrets/secrets.yaml` (the secret is wired to restart `tailscaled-autoconnect.service`), then redeploy; expired keys show up as `NeedsLogin` in `tailscale status`.

### Internal HTTPS

- Internal `.home` services are served over HTTPS via `common/https` (imported by `common/default.nix` on every host). The module trusts `common/https/internal-ca.crt` in `security.pki.certificateFiles` on all hosts, and when `homelab.https.enable = true` runs Caddy with the shared internal CA (`pki.ca.homelab`, root key from `profiles/servers/secrets.yaml` `internal_ca_key`), opens TCP 80/443 and renders the `homelab.https.sites` vhosts. Hosts declare sites in `hosts/<host>/https.nix` (envy: jellyfin/homeassistant/adguard; lenovo: paperless; envy17: hermes). Module contract and CA rotation live in `common/https/AGENTS.md`.
- `.home` stays internal: no public CA can sign it, so clients trust the committed root cert (NixOS hosts via `security.pki`, phones/tablets by installing `internal-ca.crt`). Browsers and iOS (after full trust) work; Android native apps do not trust user-installed CAs and keep using the tailnet path.
- Tailnet access is unchanged: services keep their `*.tail6fda3.ts.net`/tailscale IP paths. `https://hermes.home` is proxied by envy17's Caddy to the tailscale0-only hermes backend with `Host`/`Origin` rewritten to the bound host (`100.77.170.127:9119`), and AdGuard's `hermes.home` rewrite answers envy17's LAN IP `10.0.0.12`; other `.home` rewrites stay on their host.
- Service URL settings must follow the `https://` origins: paperless `PAPERLESS_URL` (module-derived from `domain`) plus `PAPERLESS_CSRF_TRUSTED_ORIGINS`/`PAPERLESS_CORS_ALLOWED_HOSTS` including `https://paperless.home`; Home Assistant `homeassistant.external_url`/`internal_url` on `https://homeassistant.home` and `http.trusted_proxies = [ "127.0.0.1" "::1" ]`.

### Background maintenance

- `nix-gc` stays off the boot path and out of interactive work: `common/nix.nix`
  sets `nix.gc.persistent = false` (a catch-up GC at boot took 2m35s and competed
  with `restic` and session startup) and runs the unit with `Nice=19`,
  `IOSchedulingClass=idle`, and `CPUWeight`/`IOWeight=20`. Do not re-enable
  persistence or raise its priority.
- `nix-system-cleanup` (`common/nix-cleanup.nix`, every host): weekly (Sun 04:00) **root** service that prunes the **system profile** to the last 4 generations, every `home-manager` user profile under `/nix/var/nix/profiles/per-user/*` to the last 3, then runs a store-wide GC. The host-side `nix-gc` only ages paths out after 30 days and never prunes generations, and every generation link roots its whole closure — so nothing is freed until the old generations go (lenovo had collected 31 generations and a 23 GB store, envy17 35 GB). Do not set `Persistent = true`: boot catch-up maintenance is deliberately avoided (see nix-gc above). The CI `nixos-cleanup` schedule is a redundant safety net for envy17 now.
- `docker-cleanup` (`common/docker-cleanup.nix`, active wherever `virtualisation.docker.enable` — lenovo and envy17): **daily** (05:00) prunes stopped containers, images no container references once they are three days old, and build cache beyond a 20 GB working set. Volumes are never pruned — they can hold service data. Networks are never pruned either: `docker system prune` is deliberately not used, because it deletes unused networks and the factory runner's `factory` bridge has no containers between jobs — the daily sweep removed it on 2026-12-06 and every factory job failed with `network factory not found`. Daily is deliberate: envy17's CI runner pulls and builds every day, and weekly runs let its cache reach 106 GB of a 226 GB disk.
- `restic-backups-local` is disabled in `hosts/clawfinger/services/restic.nix`
  (no timer, unit not linked): `/home/backup/backup/clawfinger` is absent and a
  2024-10-28 stale lock fails the pre-start on every boot. Re-enable only after
  restoring the repository and running `restic-local unlock`.
- Watchman tuning is global: `profiles/pc/default.nix` writes `/etc/watchman.json`
  (`hint_num_dirs`, `suppress_recrawl_warnings`). Watchman ignores
  `~/.watchman.json`; per-root rules belong in `<root>/.watchmanconfig`, and a
  `~/.watchmanconfig` would turn `$HOME` into a `watch-project` root — do not add
  one.

### Backups

- Every new service must be covered by restic before it ships. `profiles/servers/restic.nix` backs up `/var/lib` per server host to `b2:papanito-backup-private:/<host>` daily, so state under `/var/lib` is covered by default — check the service's state directory actually lives there and is not caught by the excludes (`nixos`, `systemd`, `*log`, `Network*`). State elsewhere (or a large disposable cache that should stay out of the backup) needs an explicit `paths`/`exclude` entry in that file. Name the covered path in the host `AGENTS.md` so the next change can tell whether it is still true.

### Core dumps

- Never set `systemd.coredump.enable = false`: it makes nixpkgs fall back to `kernel.core_pattern = core`, so crashes dump uncapped `core.<pid>` files into whatever CWD the process had. `common/systemd.nix` keeps coredump enabled with capped external storage (`Storage=external`, `ProcessSizeMax=2G`, `MaxUse=5G`, `KeepFree=1G`), so dumps land in `/var/lib/systemd/coredump` and `coredumpctl` works.
- Core dumps are never a reason to widen `ulimit -c` in shell init; `~/.bashrc` intentionally keeps the soft limit at 0. Non-login processes (units, containers, `bash -c`) do not read it, which is why the cap lives in the systemd unit config instead.
- Known causes of the 2026-07→11 core flood: a devshell-injected `LD_LIBRARY_PATH` on glibc 2.42 vs a bash built for 2.44 (`__stack_chk_fail` in `dl_main`, direnv re-ran per prompt) — keep `glibc` out of devshell `buildInputs`; and the AppIndicator extension's `gjs busAnalyzer.js` running against a GLib closure that did not match the session's `GI_TYPELIB_PATH` — fixed 2026-11-14 by pinning home-manager's nixpkgs to this repo's rev, so the `gjs` on `PATH` is the shell's own. Never set `GI_TYPELIB_PATH` in `profiles/*`: it only reaches `/etc/set-environment` (GNOME builds its own value in the user session) and `/run/current-system/sw/lib/girepository-1.0` carries no `Gio-2.0.typelib`.

## Child DOX Index

- `hosts/clawfinger/` — local workstation host config; owns its deploy method, privilege-escalation model (run0, no sudo binary), and suspend/GNOME-freeze mitigations.
- `hosts/envy/` — household services host; owns AdGuard Home/DNS plumbing, Jellyfin on `/media`, rclone sync jobs, and Home Assistant (native service, no add-on store).
- `hosts/envy17/` — server host config; owns the GitLab runner setup (docker + shell executors), binfmt cross-builds for rpi4-a, and CI deploy-key/self-deploy constraints.
- `hosts/lenovo/` — server host config; owns paperless-ngx (3.x package + native AI via ollama cloud, sops-wrapped key) and the paperless consume-area fileserver.
- `common/https/` — shared internal HTTPS reverse-proxy module, root certificate, sops CA key contract and `.home` vhost options.
