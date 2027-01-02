# envy17

## Purpose

Server host at `10.0.0.12` that also hosts the project-scoped GitLab runners used by CI, including the shell runner for the `nixos-configuration` flake-update/Panix pipeline, and the hermes-agent service (headless agent driven by the `hermes` CLI, the tailnet-only dashboard backend, and the paperless archive exposed as MCP tools).

## Ownership

- Host entry: `flake.nix` → `hosts.envy17 = { type = "server"; targetIP = "10.0.0.12"; interface = "enp2s0f1"; prefixLength = 16; }` (deployment-neutral metadata; the SSH target lives in `panix.yml`).
- Runner configuration: `hosts/envy17/gitlab-runner.nix`.
- Runner auth tokens: `hosts/envy17/secrets.yaml` (`gitlab_runner_token`, `gitlab_runner_nixos_token`, `gitlab_runner_group_token`, `gitlab_runner_factory_token`, `gitlab_runner_ai_skills_token`).
- Pipeline definition: `.gitlab-ci.yml` at the repository root.
- Hermes-agent configuration: `hosts/envy17/hermes.nix` (enabled via `default.nix` imports); LAN HTTPS vhost `hermes.home` in `hosts/envy17/https.nix` via `common/https`.
- Hermes credential: `hosts/envy17/secrets.yaml` (`hermes_env`) holds the provider API keys (OpenRouter, Ollama Cloud, Nous Portal), `PAPERLESS_TOKEN` (the paperless API token the MCP server reads) and `HASS_TOKEN` (the Home Assistant long-lived access token the `ha_*` tools read). `hosts/envy17/gcp-config.json` is unused since Google Chat support was removed.

## Local Contracts

### GitLab runners

- Runner services registered:
  - `local-builder` — Docker executor, tag `homelab`.
  - `nixos-deploy` — shell executor, tag `nixos-deploy`; used by `.gitlab-ci.yml`. Created with `access_level=not_protected`, `run_untagged=false`, `locked=true`.
  - `homelab-group` — Docker executor, group runner for `wyssmann/projects`, tag `homelab`.
  - `factory` — sandboxed Docker executor, project runner for `wyssmann/software-factory`, tag `factory`.
  - `ai-skills` — Docker executor, project runner for `papanito/ai-skills` (id `61911338`), tag `homelab`; runs the skills audit jobs in `node:22-bookworm`.
- Shell jobs run as `gitlab-runner` (HOME `/var/lib/gitlab-runner`) inside the service's mount namespace, share envy17's `/nix` store, and use the host `nix-daemon`.
- `services.gitlab-runner.extraPackages` provides `nix`, `git`, and `openssh` on the shell-job PATH; the deploy tool (panix) is fetched per job via `nix run` (pinned commit in `.gitlab-ci.yml`). Add other tools there, not only to `environment.systemPackages`.
- Shell jobs reuse the per-project workspace; a job killed mid-flight leaves a stale `.git/index.lock` plus dirty tree files in it (GitLab's own cleanup does not touch `.git/`). Any nix build in that state aborts with `Unable to create '.git/index.lock': File exists`. Every pipeline job therefore starts with `rm -f .git/index.lock && git reset --hard && git clean -ffdx` (in `.gitlab-ci.yml` `.nix`/`.deploy` before_scripts). If a job starts failing that way again, the workspace `/var/lib/private/gitlab-runner/builds/<hash>/0/papanito/nixos-configuration` on this host needs the manual lock removal.
- `boot.binfmt.emulatedSystems = [ "aarch64-linux" "armv7l-linux" ]` lets envy17 cross-build the rpi4-a closure. Do not remove it without replacing the rpi4-a CI strategy.
- The sandboxed factory runner (`hosts/envy17/factory-sandbox.nix`, tag `factory`) attaches every job to the `factory` bridge on `172.31.0.0/24` and reaches only the SNI allowlist through the redirect on `172.31.0.1:8443`; everything else is dropped in `DOCKER-USER`. `factory-sandbox` creates the bridge and rules at boot, and `factory-sandbox-assert` re-asserts both every 10 minutes, because docker keeps a network across a restart but not across a prune and a firewall reload drops the rules — with `RemainAfterExit` a lost bridge stays silent otherwise. Symptom when it is missing: every factory job fails in two seconds with `failed to set up container networking: network factory not found`. Check with `docker network ls`, `iptables -t nat -L PREROUTING -n`, and `systemctl list-timers factory-sandbox*`.
- The same re-assert starts `factory-sni-proxy` whenever the bridge was already there, because an interrupted switch leaves the units it stopped dead while the rules stay in place (2026-12-13: a `deploy:x86` job was killed by the runner restart it triggered, mid-switch). With nothing listening on `172.31.0.1:8443` the redirect answers with an RST, so every factory job fails at its clone with `Failed to connect to gitlab.com:443 after 3 ms: Could not connect to server` — unlike the missing-network case it looks like a git or network problem in the job, not a host problem. Check `ss -ltn | grep 8443` and `systemctl is-active factory-sni-proxy factory-sandbox`; the timer repairs both within ten minutes, `sudo systemctl start factory-sandbox factory-sni-proxy` immediately.
- `systemd.services.gitlab-runner` sets `restartIfChanged`, `stopIfChanged` **and `reloadIfChanged` (mkForce false)** so deploying envy17 from a job running on envy17 cannot restart or re-render the runner config mid-pipeline. The module's `reloadIfChanged=true` must not be re-added: the unit renderer makes X-ReloadIfChanged and X-RestartIfChanged exclusive, so the switch would take the reload/restart path and touch the runner anyway (pipeline #26, 2026-11-17). Consequence: after changing the runner unit (packages, PATH, executor, service list), restart it manually:
  ```sh
  ssh nixos@10.0.0.12 'sudo systemctl restart gitlab-runner'
  ```
- Those flags do not survive a nixpkgs bump: the switch stops `gitlab-runner` as part of a broad transaction (logind, polkit, udisks2, `local-fs.target`/`remote-fs.target`), and the deploy job dies with it (2026-12-10 and 2026-12-12, issue #3). `Restart=` cannot recover that, so `gitlab-runner-recover.service` + `.timer` (every 2 minutes) start the runner when it is not active. It skips while a `switch-to-configuration` process runs and honours `/run/gitlab-runner-hold` — `sudo touch` that before a deliberate stop, `sudo rm` afterwards. Check with `systemctl list-timers gitlab-runner-recover` and `journalctl -u gitlab-runner-recover`.

### CI credentials

- `NIXOS_SSH_KEY_FILE` (protected, file variable) holds the private key for `ci-deploy@nixos-configuration`; its public key is authorized in `profiles/servers/users/nixos.nix`. Rotated twice, 2026-11-18 (RSA key printed into a job trace) and 2026-11-19 (ed25519 key dumped into the aborted validate trace, job 18155452345). Know the mechanism: a file variable's contents are written during job setup, and a job canceled mid-setup prints that setup into its trace — so a leak repeats whenever jobs get canceled on this runner. Each rotation also has a chicken-and-egg window: no CI deploy can authenticate until a manual deploy from clawfinger (over the keyguard-held `nixos@homelab` keys) has pushed the new `authorized_keys` to the hosts.
- `CI_PUSH_TOKEN` (protected, masked) is the project access token `nixos-ci-push-api` with `api` + `write_repository`, used by the scheduled job to push `chore/update-flake-lock` and create/update its MR through the API.
- `GOOGLE_CHAT_WEBHOOK` (protected) is the Google Chat space webhook the scheduled job posts the MR notice to. GitLab rejects masking values with a query string, so it stays unmasked; the job only passes it to `curl`. Optional: when unset the job logs a warning and skips the notification.
- The shell runner must stay at `access_level=not_protected` so merge-request pipelines can run validation. Do not execute fork pipelines: `ci_allow_fork_pipelines_to_run_in_parent_project` must remain `false`.

### Deployment

- Bootstrap/manual deploy from clawfinger: `nix develop --command panix deploy -t envy17` (fleet in `panix.yml`; the CI runs `panix deploy -t envy17` as the final `deploy:x86` step).
- The pipeline deploys envy17 last, after `envy,lenovo` and `rpi4-a`.

### hermes-agent

- `hermes.nix` imports the NixOS module straight from the `hermes-agent` flake input and runs `services.hermes-agent` on the host (container disabled), state under `/var/lib/hermes`. No chat platform integration — Google Chat (and with it the adapter patch, the Pub/Sub `PYTHONPATH` injection and the `hermes_gcp_key` sops secret) was deliberately removed; re-add it only with the empty-data upstream fix verified (hermes-agent 0.19.1+ ACKed empty `message.data` events).
- The dashboard backend runs as a separate `hermes-backend.service` (`backend.mode = "dashboard"`), bound to the tailscale0 interface address (`waitFor = "interface"`), so the backend itself is reachable **only via the tailnet**. Two direct address strings work: `http://100.77.170.127:9119` (bind address) and `http://envy17.tail6fda3.ts.net:9119` (MagicDNS) — the latter because `dashboard.public_url` was set after the Ares mobile companion got 400s from the Host-header rebinding guard (it sends `Host: envy17.tail6fda3.ts.net:9119`). On the LAN, `https://hermes.home` is served by this host's Caddy (`https.nix`) proxying to `http://100.77.170.127:9119` and rewriting `Host`/`Origin` to the bound host (`100.77.170.127:9119` / `http://100.77.170.127:9119`) so the Host and WebSocket Origin checks pass; `hermes.home` in envy's AdGuard rewrites answers `10.0.0.12`. Settings-only changes do not restart `hermes-backend`; restart it manually after config edits. The backend never serves on the default API-server port 8642.
- Dashboard auth: non-loopback binds require an auth provider, so two are stacked:
  - **Session-token provider** (`backend.sessionTokenFile` → `config.sops.secrets."hermes_dashboard_token"`): token-mode clients authorize with `Authorization: Bearer <token>` or `/api/ws?token=<token>` — this is what the mobile companion and Hermes Desktop use.
  - **Basic provider** (`settings.dashboard.basic_auth.username/password_hash` in the rendered config): browser login form (`aedu`). The scrypt hash is committed, the plaintext password is not; the `secret` (HMAC session key) ships via `config.sops.secrets."hermes_dashboard_secret"` as a systemd EnvironmentFile.
  - Rotation: token/secret live in `hosts/envy17/secrets.yaml` (`sops`, then redeploy); password = regenerate the hash and commit.
- `settings`-only changes do NOT restart `hermes-backend` (the unit file is unchanged); a manual `sudo systemctl restart hermes-backend` is needed after config edits. Without a provider the backend refuses to bind and crash-loops — check `journalctl -u hermes-backend`. 2026-11-18→19 lesson: a cleanly **stopped** `hermes-backend` (journal shows "Deactivated successfully" and then nothing) presents to Ares exactly like a crash-loop, but it only recovers with the next activation or a manual restart — check `systemctl is-active hermes-backend` first and don't assume a crash-loop.
- Secrets: `sops.secrets.hermes_env` from `secrets.yaml` passed as `environmentFiles`; it holds the provider API keys, merged into `HERMES_HOME` by the module's env merge (this is how the OpenRouter key reaches the agent; new keys follow the same path).
- Model providers: default is OpenRouter (`openrouter/free`) via `OPENAI_API_BASE`. Two API-key providers ride along (no OAuth/MCP on this headless host):
  - `ollama-cloud` (Ollama Cloud, ollama.com/v1, built-in provider) — activated by `OLLAMA_API_KEY` in `hermes_env`; model ids keep `model:tag` form (e.g. `gpt-oss:120b`); catalog discovered from `ollama.com/v1/models`.
  - `nous-portal` (Nous Portal / Hermes Cloud inference API) — declared in `settings.providers.nous-portal` (`base_url` `https://inference-api.nousresearch.com/v1`, `key_env: NOUS_PORTAL_API_KEY`); OpenRouter-style model ids; an API key bills Portal credits pay-as-you-go (plan-included usage only via OAuth, not used here).
  - Switch per session with `/model` or `--provider <name>`; changing the default means `settings.model = { provider = ...; default = ...; }` in `hermes.nix`.
- The service runs headless; the `nixos` user (group `hermes`) drives it with hermes CLI commands against `/var/lib/hermes`.
- Paperless archive as MCP tools: `services.hermes-agent.mcpServers.paperless` runs `pkgs.uv` `uvx mcp-server-paperless==0.6.1` as a stdio child of the gateway against `http://10.0.0.61:58080` (lenovo). The command is an **absolute store path**: a bare `uvx` in `command:` is replaced by Hermes's own package-manager copy, which it downloads as a generic dynamically linked binary that this host cannot execute (`staged entry failed verification … exited 127`). For the same reason `UV_PYTHON_DOWNLOADS = "never"` plus `UV_PYTHON` pin the Nix interpreter, and `extraPackages` carries `pkgs.uv` and `pkgs.python314` into the closure. The first start installs the release and its wheels from PyPI into `/var/lib/hermes/.cache/uv`; a failed connect is non-fatal and appears in the startup summary in the journal. `PAPERLESS_MCP_READ_ONLY = "true"` offers only the 12 tools that change nothing (search, read, thumbnails, downloads, paperless AI); do not drop it — the archive is the household record. Tools register as `mcp_paperless_*`.
- `PAPERLESS_TOKEN` is referenced from the Nix config as `${PAPERLESS_TOKEN}` and interpolated at connect time from `$HERMES_HOME/.env`, so the secret lives only in the sops blob. While the value is empty (it ships that way) the gateway logs `Failed to connect to MCP server 'paperless' … invalid configuration: PAPERLESS_TOKEN: Field required` and parks the server; an empty env value counts as missing, so the placeholder itself never reaches paperless. Set it with `sops hosts/envy17/secrets.yaml`, redeploy, and restart the gateway (`sudo systemctl restart hermes-agent` — an MCP-only config change does not restart the unit).
- The paperless MCP server keeps no state of its own; only the uv cache under `/var/lib/hermes/.cache/uv`, already inside the `/var/lib` restic backup (`profiles/servers/restic.nix`).
- Home Assistant on envy (`http://10.0.0.10:8123`) through the official `homeassistant` plugin, pinned by rev in `hermes.nix` and packaged as a directory plugin (`extraPlugins` → symlinked under `$HERMES_HOME/plugins/`); `aiohttp` is already in the hermes python env, so no `extraPythonPackages` entry. The **platform adapter is off** (`platforms.homeassistant.enabled = false`): its events are state changes, and forwarding them would wake the model on every light toggle. The four tools `ha_list_entities`/`ha_get_state`/`ha_list_services`/`ha_call_service` gate on `HASS_TOKEN` alone, so they work with the adapter off; `HASS_URL` is set in `environment`. Turning events on means enabling the platform and adding `extra.watch_domains` or `watch_entities` — without a filter the adapter drops every event and only warns at startup. `HASS_TOKEN` is a long-lived access token from HA (Profile → Security → Long-lived access tokens); empty = tools unavailable, no error. The plugin blocks `shell_command`, `command_line`, `python_script`, `pyscript`, `hassio` and `rest_command` domains.
- Keep `/var/lib/hermes` and `/var/lib/hermes/.hermes` group-read-only (`0750`): hermes-agent's gateway control discovery rejects a group-writable `HERMES_HOME` when the group has another member (`nixos` is in `hermes`), so the gateway owner is unreachable and Ares fails (2026-12-19: connection up, writes refused). tmpfiles alone does **not** hold the mode — the module's own `hermes-agent-setup` activation script runs `install -d -m 2770` / `chmod 2770` on both directories at every switch ("group access by hostUsers") and wins over the tmpfiles queue, which is how the `beca0a2` fix silently reverted at the next deploy. The authority is `system.activationScripts.hermes-home-group-read-only` in `hermes.nix`, ordered `lib.stringAfter [ "hermes-agent-setup" ]`; the tmpfiles rules stay for the boot case. Live repair without a deploy: `sudo systemd-tmpfiles --create --prefix=/var/lib/hermes` (the `z` rules are not duplicates). The module exposes no option for the mode, so do not "fix" this by removing the activation script or by taking `nixos` out of the `hermes` group.

## Work Guidance

- Keep the shell executor's `requestConcurrency = 1`; the pipeline also uses `resource_group: nixos-deploy` to serialize deploys.
- Do not put the SSH deploy key in a world-readable path or in the repo. It lives only in the protected CI variable and is written to `$HOME/.ssh/id_ed25519` for the duration of the deploy job.
- When changing runner tags, update them in GitLab (runner settings) as well as `.gitlab-ci.yml`; tags set via `tagList` are ignored when using an authentication token.

## Verification

```sh
ssh nixos@10.0.0.12 'systemctl status gitlab-runner'
ssh nixos@10.0.0.12 'systemctl show -p DynamicUser -p User gitlab-runner'
ssh nixos@10.0.0.12 'systemctl status hermes-agent'
ssh nixos@10.0.0.12 'systemd-cat --journal-match,_SYSTEMD_UNIT=hermes-agent.service -n 50'
ssh nixos@10.0.0.12 'stat -c "%a %n" /var/lib/hermes /var/lib/hermes/.hermes'   # group-writable (2770) breaks Ares; 2750/0700 is the healthy state
ssh nixos@10.0.0.12 'systemctl is-active hermes-backend; ss -ltn | grep 9119'
ssh nixos@10.0.0.12 'systemctl status caddy; ss -ltn | grep -E ":(80|443)"'
curl -sSI --cacert common/https/internal-ca.crt https://hermes.home/ | head -1
ssh nixos@10.0.0.12 'journalctl -u hermes-agent --since today | grep -i mcp | tail -20'
nix eval --json '.#nixosConfigurations.envy17.config.services.hermes-agent.settings.mcp_servers'
nix eval --raw '.#nixosConfigurations.envy17.config.boot.binfmt.emulatedSystems' \
  --apply 'lib: builtins.concatStringsSep "," lib'
nix eval --raw '.#nixosConfigurations.envy17.config.services.gitlab-runner.services.nixos-deploy.executor'
```

After bootstrap and the manual runner restart, GitLab → Settings → CI/CD → Runners must show `nixos-deploy-envy17` as online.

## Child DOX Index

Not yet split into child docs; all envy17 rules live here.
