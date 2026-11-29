# Replace tailord with tuxedo-control on clawfinger

**Goal:** Hand fan control on clawfinger from `tailord` (tuxedo-rs) to `tuxedo-control`
(AndrewDemsDS), with the board's model id registered and the fan curve selected from Nix.

**Architecture:** A new flake input (pinned to a rev) supplies the daemon, its NixOS module
and its package. The package gets one repo-local patch registering model id `0x18`, because
the daemon refuses fan/EC writes on boards missing from its known-models registry. The host
module enables `services.tuxedo-control` and drops tuxedo-rs, tailor-gui and the Tailor
AC/battery switch.

**Tech Stack:** Nix flakes, NixOS systemd units, Rust package built by `buildRustPackage`.

**Spec:** approved in session 2026-11-29 (no separate design file): probe evidence
`model id 0x18`, `mode 0x0751 = 0x00` (fan-ownership bit clear), `fans-off 1`,
`fans min speed 25 %`, `perf profiles avail 0`, `tuxedo_io 0.3.9`.

## Global Constraints

- Flake input pinned by rev `52ccd3ee1b187b42343135aa6aceedb977329f0b`, never the moving branch.
- `nixpkgs.follows = "nixpkgs"` on that input: one nixpkgs, our rustc.
- Non-goals: performance/TDP management (board reports 0 profiles), AC/battery switching,
  charging profile. Keyboard: brightness only (`white:kbd_backlight`, `max_brightness = 2`).
- Never run two fan controllers: `hardware.tuxedo-rs.enable` must end up `false`.
- Commits: square-bracketed scopes, one concern per commit, no push.

## Review Focus

- Board registry miss: if the patch does not land, the daemon runs read-only and the fan
  never changes — silently. Verification must prove the model name is inside the built binary.
- Duty floor: the driver clamps sub-25 % duties up (off below ~12 %), so a "quiet" curve is
  effectively off-or-25 % below 50 °C; expectations must say so.
- Thermal safety above 75 °C: the daemon's own floor (30 % at 75 °C, 60 % at 85 °C) overrides
  the curve; no task may weaken it.
- Revert path: `/etc/tailord` stays on disk untouched so re-enabling tuxedo-rs restores the
  previous behaviour.
- Unit ordering: `tuxedo-control` must not start beside `tailord`; the module's `mkForce`
  plus deletion of the tuxedo-rs enablement is what guarantees it.

---

### Task 1: Pin the flake input

**Files:**
- Modify: `flake.nix` (inputs block)
- Regenerate: `flake.lock`

**Interfaces:**
- Produces: `inputs.tuxedo-control` with `packages.<system>.default` and
  `nixosModules.default`, for Task 2.

- [ ] **Step 1: Add the input**

```nix
    # Fan/EC control for TUXEDO Uniwill boards via /dev/tuxedo_io. Pinned to the rev
    # that carries the model-gating registry; the daemon refuses fan writes on boards
    # it does not know, so the rev and the patch in hosts/clawfinger must move together.
    tuxedo-control = {
      url = "github:AndrewDemsDS/tuxedo-control/52ccd3ee1b187b42343135aa6aceedb977329f0b";
      inputs.nixpkgs.follows = "nixpkgs";
    };
```

- [ ] **Step 2: Lock it**

Run: `nix flake lock`
Expected: exit 0; `flake.lock` gains `tuxedo-control` and `flake-utils` nodes.

- [ ] **Step 3: Verify the lock points at the pinned rev**

Run: `nix flake metadata --json | jq -r '.locks.nodes["tuxedo-control"].locked.rev'`
Expected: `52ccd3ee1b187b42343135aa6aceedb977329f0b`

- [ ] **Step 4: Commit**

```bash
git add flake.nix flake.lock
git commit -m "feat[flake]: Add tuxedo-control input for fan control"
```

### Task 2: Register the board and swap the daemon

**Files:**
- Create: `hosts/clawfinger/tuxedo-control/0001-register-model-0x18.patch`
- Modify: `hosts/clawfinger/tuxedo.nix`
- Modify: `hosts/clawfinger/default.nix:3-16` (drop `./power.nix` import)
- Delete: `hosts/clawfinger/power.nix`

**Interfaces:**
- Consumes: `inputs.tuxedo-control.packages.<system>.default` (Task 1).
- Produces: `services.tuxedo-control` enabled with `defaultProfile = "Quiet"`,
  `keyboard.backlight.brightness = 2`, `package` = patched derivation.

- [ ] **Step 1: Write the patch file** (register model id `0x18`, keep the existing entry)

```diff
--- a/crates/tuxedoio/src/lib.rs
+++ b/crates/tuxedoio/src/lib.rs
@@ -81,11 +81,18 @@
 /// Registry of validated boards. `fan_max` is tied to `FAN_MAX` because the scaling helpers
 /// (`pct_to_raw`/`raw_to_pct`) use that constant; a board with a different raw max must not
 /// be added here until the scaling is made per-model.
-pub const KNOWN_MODELS: &[KnownModel] = &[KnownModel {
-    model_id: 0x1a,
-    name: "InfinityBook Pro AMD Gen9 (GXxHRXx)",
-    fan_max: FAN_MAX,
-}];
+pub const KNOWN_MODELS: &[KnownModel] = &[
+    KnownModel {
+        model_id: 0x1a,
+        name: "InfinityBook Pro AMD Gen9 (GXxHRXx)",
+        fan_max: FAN_MAX,
+    },
+    KnownModel {
+        model_id: 0x18,
+        name: "InfinityBook Pro Gen8 MK1 (PH4PRX1/PH6PRX1)",
+        fan_max: FAN_MAX,
+    },
+];
 
 /// Look up a validated board by model id; `None` means unsupported (run read-only).
 pub fn known_model(model_id: i32) -> Option<&'static KnownModel> {
```

- [ ] **Step 2: Rewrite `hosts/clawfinger/tuxedo.nix`**

Keep `hardware.tuxedo-drivers.enable = true` (the kernel package pin lives in `hardware.nix`),
drop `hardware.tuxedo-rs`, add the patched package binding, the module, and
`environment.systemPackages = [ tuxedoControl ]` so `tuxedo-prober`/`tuxedo-tui`/`tuxedo-gui`
are on PATH. Header comment: fan owned by `tuxedo-control`, CPU policy by
power-profiles-daemon, never tccd/tailor/tlp beside it.

- [ ] **Step 3: Delete `power.nix` and its import**

`hosts/clawfinger/power.nix` exists only to switch Tailor profiles on AC/battery change; with
tailord gone it has no D-Bus peer. Remove the file and the `./power.nix` line in
`hosts/clawfinger/default.nix`.

- [ ] **Step 4: Verify evaluation**

```sh
nix eval --raw '.#nixosConfigurations.clawfinger.config.systemd.services.tuxedo-control.serviceConfig.ExecStart'
nix eval '.#nixosConfigurations.clawfinger.config.hardware.tuxedo-rs.enable'
nix eval '.#nixosConfigurations.clawfinger.config.boot.kernelModules'
```
Expected: ExecStart ends in `-tuxedo-control-0.3.1/bin/tuxedo-controld <store>/tuxedo-control.json`;
`false`; a list containing `"tuxedo_io"`.

- [ ] **Step 5: Verify the patch really reached the binary**

`wrapGAppsHook4` wraps all four binaries, so the real code is in `.tuxedo-controld-wrapped`:

```sh
out=$(nix build --no-link --print-out-paths '.#nixosConfigurations.clawfinger.config.services.tuxedo-control.package')
grep -a -c 'InfinityBook Pro Gen8 MK1' "$out/bin/.tuxedo-controld-wrapped"
```
Expected: `1`. A `0` means the daemon will run read-only — stop and fix the patch.

- [ ] **Step 6: Commit**

```bash
git add hosts/clawfinger/tuxedo.nix hosts/clawfinger/default.nix hosts/clawfinger/tuxedo-control
git rm -q hosts/clawfinger/power.nix
git commit -m "feat[clawfinger]: Replace tailord with tuxedo-control fan control"
```

### Task 3: Update the host contract

**Files:**
- Modify: `hosts/clawfinger/AGENTS.md` (Work Guidance power/fan bullet; Verification block)

- [ ] **Step 1: Rewrite the power/fan bullet** to state the new split (tuxedo-control owns
  the fan, power-profiles-daemon owns CPU policy, model `0x18` registered by a repo patch,
  patch and flake rev move together, keyboard brightness only), and drop the
  `power.nix`/Tailor-profile paragraph.
- [ ] **Step 2: Replace the two Tailor verification lines** with the tuxedo-control evals
  from Task 2 Steps 4–5.
- [ ] **Step 3: Commit**

```bash
git add hosts/clawfinger/AGENTS.md
git commit -m "docs[clawfinger]: Document tuxedo-control fan ownership"
```

### Task 4: Deploy (user, root)

Not executed by the agent (`run0` needs an interactive polkit prompt).

```sh
run0 nixos-rebuild switch --flake .#clawfinger
journalctl -u tuxedo-control -b --no-pager | tail -20     # model id 0x18, not read-only
run0 tuxedo-prober info                                    # duty follows Quiet, 0 % below 50 °C
systemctl status tailord                                   # gone
```

Rollback: `git revert` the three commits and switch again, or boot the previous generation.
