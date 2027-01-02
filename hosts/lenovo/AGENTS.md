# lenovo — wired server host (10.0.0.61)

## Purpose

Server host running the household document pipeline: paperless-ngx (`paperless-ngx.nix`), its consume-area fileserver (`fileserver.nix`, rsync target for clawfinger), and the panix/CI-deployed NixOS system itself.

## Ownership

- Deployed with panix from the deploy host: `nix develop --command panix deploy -t lenovo` (fleet in `panix.yml`; see root AGENTS.md deployment rules). Merges to `main` deploy it via the `deploy:x86` CI job.
- `paperless-ngx.nix` owns the paperless service account, AI settings, and the sops secret/templates for the AI key; `https.nix` serves `paperless.home` over HTTPS via `common/https`. `fileserver.nix` owns the paperless ingest path into the host: the `hp-push-scan` listener (HP "Scan to Computer" push via `node-hp-scan-to adf-autoscan` into `/var/lib/paperless/consume`) and its `hp-push-scan-watchdog` timer, which restarts the listener when its poll loop stalls (it does no I/O while wedged, so an unchanged `rchar` over a minute is the trigger; a healthy listener polls continuously).
- The AI API key lives in this host's own sops file: `sops hosts/lenovo/secrets.yaml` (creation rule in the repo root `.sops.yaml`; key `paperless_ai_api_key`, encrypted to both admins + `server_lenovo`). It ships with an empty placeholder value — set the real key before relying on AI.

- AI provider switched from ollama.com to OpenRouter (free tier: 50 requests/day, rises to 1,000 after $10 one-time credit, no credit card required for basic use). Update `PAPERLESS_AI_LLM_ENDPOINT` and `PAPERLESS_AI_LLM_MODEL` in `hosts/lenovo/paperless-ngx.nix` (already done). Add an OpenRouter API key to `hosts/lenovo/secrets.yaml` — get a free key at <https://openrouter.ai/keys> and encrypt it with sops (the key replaces the `paperless_ai_api_key` entry, encrypted to both admins + `server_lenovo`). Free models ending in `:free` cost zero tokens (e.g. `recursive/flint-v1.1:free`, which passes the account's `free_model_training_disabled` privacy setting).
- The 3.x paperless package comes from `pkgs-unstable.paperless-ngx`; contract details (version coupling, `PAPERLESS_ENABLE_NLTK = false`, one-way migrations, sops key) are documented in the root AGENTS.md *Package pins* section — keep the two in sync.
- `gitlab-runner.nix` runs two registrations: `local-builder` (docker executor) and `deploy-envy17` (shell executor, tag `deploy-envy17`), registered as a project runner for `papanito/nixos-configuration` with its token in this host's sops file. The shell runner exists so `deploy:envy17` runs here instead of on envy17: activating envy17 stops its own runner, so the job that runs the switch must not live there (issue #3). Shell jobs need `extraPackages` (nix/git/curl/jq/openssh) and `nix.settings.trusted-users` for the pipeline's `NIX_CONFIG`; the CI key comes from the protected `NIXOS_SSH_KEY_FILE` variable like on envy17.

## Local Contracts

- paperless serves on 10.0.0.61:58080 (LAN HTTPS `https://paperless.home` via Caddy → `127.0.0.1:58080`), firewall-opened; data lives under `/var/lib/paperless` (SQLite). Clients (mobile app, browsers) use `http://lenovo.tail6fda3.ts.net:58080` over Tailscale, `https://paperless.home` on the LAN, or the LAN address; every access path must be listed in `PAPERLESS_ALLOWED_HOSTS` (and the browser origins in `PAPERLESS_CSRF_TRUSTED_ORIGINS`/`PAPERLESS_CORS_ALLOWED_HOSTS`) because the module derives them from `domain` only and Django answers 400 to any other `Host`. `PAPERLESS_URL` comes from the module as `https://paperless.home`.
- Document content is sent to `openrouter.ai` while AI features are on; RAG/chat embeddings run locally through the huggingface backend (`paraphrase-multilingual-MiniLM-L12-v2`), so the first index build downloads that model from huggingface.co.
- `user.max_user_namespaces = 0` (`common/kernel.nix`) forbids user namespaces fleet-wide, so the paperless and redis units must keep `PrivateUsers = false` (`paperless-ngx.nix` overrides the module's `PrivateUsers=yes`). With the namespace request in place every unit dies at step USER (status 217) and the deploy aborts with exit 4.
- `paperless-task-queue` and `paperless-web` also need `MemoryDenyWriteExecute = false`. torch (the `huggingface` embedding backend) asks for a writable-and-executable mapping for its kernels; with the flag on, the mapping is refused and llama-index reports `RuntimeError: could not create a primitive` from `transformers/activations.py`, so `update_document_in_llm_index` fails for every document while filing, OCR and search stay fine. Both overrides are `lib.mkMerge`d in `paperless-ngx.nix` — a plain `//` on the unit attrsets silently drops the `PrivateUsers` override for the units listed in both.
- The `huggingface` embedding model must stay usable in the unit sandbox: `/dev/shm` (3.9 GiB, plenty) is not the limit here, and `PrivateDevices`, `PrivateTmp`, `SystemCallFilter` and `ProtectProc` were each ruled out by bisection (2026-12-12).
- clawfinger's restic does NOT cover `/var/lib/paperless` here — before any paperless version bump, back up `/var/lib/paperless/data` on the host itself.
- Title suggestions come from a patched upstream prompt. `src/paperless_ai/prompts/classification.j2` is the only place the model is told what a title is; it offers no setting for extra instructions (`PAPERLESS_AI_LLM_EXTRA_PARAMS` forwards decode params such as `temperature` only), and the UI's *Application configuration* page writes the DB `ApplicationConfiguration` row — env-set fields render with "set externally" and stay empty. `hosts/lenovo/paperless-ai/0001-title-convention.patch` replaces the single line `- title: a short descriptive title` with the house rule `<Dokumenttyp> <Kennung>` plus examples from the archive. It is applied in `postPatch` over `overrideAttrs`, so `finalAttrs.src` and therefore the cached `passthru.frontend` derivation are untouched; `doCheck = false` skips the upstream test suite for what is prompt text only. If upstream rewords that line the build fails at `patch -p1` instead of shipping the old prompt silently — re-cut the patch from the new upstream file on every version bump.
- `hosts/lenovo/paperless-ai/0002-tolerant-candidate-ids.patch` relaxes the four `*_ids` schema fields to `list[int | None]`. The model sometimes answers the reconciliation step with `[null, null]`, upstream types those lists `list[int]`, and pydantic then rejects the whole answer — which `documents/views.py` reports as a misleading `400 {"ai": ["Invalid AI configuration."]}`. The consuming zip already drops ids outside the candidate allowlist, so nulls are simply skipped. `PAPERLESS_AI_LLM_EXTRA_PARAMS = '{"temperature": 0}'` keeps runs reproducible; it is not a substitute for the patch.

## Work Guidance

- Changing AI settings only needs `PAPERLESS_AI_*` entries in `services.paperless.settings`; the API key stays environment-only (`environmentFile`), never inline.
- Title wording is not a setting: edit `hosts/lenovo/paperless-ai/0001-title-convention.patch` (rule text and examples), never the UI's config page and never `PAPERLESS_AI_LLM_EXTRA_PARAMS`. Keep the examples German and archive-shaped, since the RAG context feeds the titles of five similar documents back into the same prompt.
- After changing the embedding model, rebuild the index once: `paperless-ngx-manage document_llmindex rebuild` as the `paperless` user on lenovo (the nightly cron also refreshes it).

## Verification

- `nix eval .#nixosConfigurations.lenovo.config.services.paperless.package.version` (expects 3.4.2 or newer).
- Title-convention patch landed in the built package and still matches upstream's template:
  ```sh
  out=$(nix build --no-link --print-out-paths '.#nixosConfigurations.lenovo.config.services.paperless.package')
  grep -c 'house convention' "$out/lib/paperless-ngx/src/paperless_ai/prompts/classification.j2"   # 1
  grep -c 'int | None' "$out/lib/paperless-ngx/src/paperless_ai/base_model.py"                    # 5
  ```
- Unit overrides survived the merge (both must be `false` for the two AI units, `PrivateUsers=false` for all five):
  ```sh
  nix eval --json .#nixosConfigurations.lenovo.config.systemd.services.paperless-task-queue.serviceConfig \
    --apply 'c: { PrivateUsers = c.PrivateUsers; MDWE = c.MemoryDenyWriteExecute; }'
  ```
- After deploy: `systemctl status paperless-web caddy` on lenovo; `curl -sSI --cacert common/https/internal-ca.crt https://paperless.home/ | head -1`; AI suggestions in the web UI; document chat answers with source-document links.
- LLM index works in the sandbox (must finish without `could not create a primitive`):
  ```sh
  sudo -u paperless /run/current-system/sw/bin/paperless-ngx document_llmindex update
  journalctl -u paperless-task-queue --since today | grep -c "could not create a primitive"   # 0
  ```

## Child DOX Index

No child AGENTS.md files — flat file list, no durable sub-boundaries.
