# clawfinger

## Purpose

Local workstation host (Tuxedo laptop, x86_64, GNOME/Wayland on Intel iGPU, libvirt/KVM). This is the machine agents typically run on.

## Ownership

- Host entry: `flake.nix` → `hosts.clawfinger = { type = "pc"; }` (deployment-neutral metadata; not in the panix fleet in `panix.yml`).
- Local modules in this directory; shared modules under `common/` and `modules/`.

## Local Contracts

### Deployment

- Deployed LOCALLY, not via panix: clawfinger is the panix control host for the remote fleet and is not its own machine entry in `panix.yml` (panix would try to reach it via SSH).
- Manual panix/ssh from clawfinger needs the **keyguard SSH agent running**: `SSH_AUTH_SOCK=/run/user/1000/keyguard-ssh-agent.sock` must exist, and `ssh-add -l` must list the key behind `~/.ssh/nixos@homelab.pub` (fingerprint `SHA256:Qdpn8mHcM4R9Ml+9VK+SgTKal/63qZB/gpaL86ZYN6k`, authorized in `profiles/servers/users/nixos.nix`). The `.pub` file is used with the 1Password-style agent-match pattern, so a dead agent makes ssh print a misleading `Load key "…pub": invalid format`. No on-disk homelab key is a fallback (`id_ssh_nixos@homelab.ed25519` = fingerprint `cfy+…` is NOT authorized).
- Deploy from the repo root with:
  ```sh
  run0 nixos-rebuild switch --flake .#clawfinger
  ```
- panix re-authenticates several times per run (inspect, `nix copy`, each activation step) through its own ControlMaster, which expires after `ControlPersist=60`; the keyguard agent then refuses the fresh signature with `signing failed … agent refused operation` / `Permission denied (publickey)`. Hold the master open for the run and close it afterwards:
  ```sh
  ssh -o ControlMaster=yes -o ControlPath=~/.cache/panix/ssh/%C -o ControlPersist=1800 -fN <ip>
  nix develop --command panix deploy -t <host>
  ssh -O exit -o ControlPath=~/.cache/panix/ssh/%C <ip>
  ```
- Kernel parameter changes require a reboot after the switch to take effect.

### Privilege escalation

- No `sudo`/`doas` binary. Elevation is `run0` (polkit-backed); shells alias `sudo` → `run0` via `common/security/pam.nix` (`modules.security.pam`, sudo disabled by default).
- `run0` needs an interactive polkit password prompt — non-interactive agent shells cannot elevate. Ask the user to run privileged commands.
- `hosts/clawfinger/security.nix` still contains a `security.sudo` block, but it is dead config: the pam module's `sudo.enable = mkForce (!disableSudo)` overrides it. Do not rely on those sudoers rules being active.

### Application firewall (OpenSnitch)

- `networking/opensnitch.nix` owns both halves: `services.opensnitch.enable = true`
  (the `opensnitchd` daemon unit; the UI is a client and reports "not running"
  without it) and `services.opensnitch.rules`, which the NixOS module symlinks
  into `/var/lib/opensnitch/rules` on service start. The whole permanent set is
  declared there (migrated from the old GUI rules); add new permanents to
  `allRules` rather than clicking them in the UI.
- Home-manager cannot own these: the UI (`opensnitch-ui`, installed from
  `private_dot_config/private_home-manager/home.nix` in the chezmoi repo) is only a
  client. Rules belong to the root daemon, whose `Rules.Path` is `root:root 0750` — do
  not point it at a user-writable dir, that would let the user inject allow/deny.
- Evaluation is **lexicographic by rule name**, not numeric priority:
  `daemon/rule/loader.go` sorts active rule names and `FindFirstMatch` returns on the
  first `deny`/`reject` **or `precedence`** match, otherwise the last matching allow
  wins. Since `deny-*` sorts after `allow-*`, every declared rule sets
  `precedence = true`, which makes a declared rule authoritative over a GUI-created
  deny. That is deliberate: declaring a rule *is* the policy decision.
- Known overrides: a declared `allow-always-*` beats a GUI-created `deny-*` on the
  same path, because `allow-*` sorts before `deny-*` and the allow sets `precedence`.
  That is why the stray GUI denies for opencode2, orca-ide and adb no longer apply.
  GUI denies with no matching declared allow (e.g. qoder `runtime-info`) stay effective.
- `allow-always-bin-panix` covers panix's own reachability probe: the probe is a Go
  TCP dial inside the panix process, NOT the `ssh` child processes it spawns (those
  match the `ssh` rules). Without it every panix probe/deploy from clawfinger hangs
  until timeout and reports "regular SSH is unreachable". `nix`, `ssh`,
  `gitlab-runner` already have rules, so this one rule unlocks the whole panix
  deploy pipeline from this host.
- Process rules use `type = "regexp"` (`/nix/store/.*/<binary>`): `simple` compares
  with exact `EqualFold`, so a hash-pinned path would silently stop matching on the
  next upgrade. This was the failure mode of several old GUI rules (a few carried
  regex metacharacters under `type = "simple"`, i.e. they never matched at all).
- OpenSnitch intercepts **loopback** (all traffic traverses the OUTPUT hook), so
  `000-allow-localhost` (`dest.network` `127.0.0.0/8`) is load-bearing: agent CLIs
  spawn a local helper server on loopback and connect to it.
- A `duration` other than `always` expires, and `once` is never registered in the
  running rule set — declarative rules must use `always`.
- Temporary rules (`duration` != `always`) are memory-only: the daemon writes a rule to
  `/var/lib/opensnitch/rules` only when it is `always` (`daemon/main.go` calls
  `rules.Add(r, true)` vs `false`). Read the live temp set from the journal —
  `Added new rule:` = temporary, `Saved new rule:` = persisted — since the rules dir is
  `root:root 0750` and unreadable to the user. Promote what should survive into `allRules`.

### Orca Mobile

- `networking/default.nix` allows TCP 6768 only on `tailscale0` for direct Orca Mobile
  pairing; do not expose it globally. Desktop Orca owns the listener, so do not start a
  second `orca serve` for the same profile.

### DNS resolver stack and Tailscale

- clawfinger does not run `systemd-resolved` (`services.resolved.enable = false`) and has
  `networking.resolvconf.enable = false`, NetworkManager `dns = "none"`. Resolution is
  `dnscrypt-proxy` on `127.0.0.1:53`; `dnsmasq` on `127.0.0.1:5353` serves only the
  `.calico`/`.cluster`/`.envoy` names for the kind cluster. All of it lives in
  `networking/dns.nix`.
- That stack cannot accept Tailscale's DNS rewrite: `tailscaled` updates the system
  resolver through `resolvconf`, finds the `systemd` shim in `PATH`, and fails with
  `resolvconf: option '-i' requires an argument` (visible as
  `tailscale status` → "failed to fetch the DNS configuration of your device").
  `networking/dns.nix` therefore sets `services.tailscale.extraSetFlags = [ "--accept-dns=false" ]`
  for this host only; MagicDNS is deliberately off.
- Fleet names resolve through dnscrypt **cloaking** rules
  (`environment.etc."cloaking-rules.txt"`), a static `<name>.tail6fda3.ts.net` → `100.x`
  map plus the service names that mirror the AdGuard rewrites on envy
  (`paperless.home`, `jellyfin.home`, `homeassistant.home`, `adguard.home`, `<host>.home`,
  `hermes.home` → tailnet IP). Re-check the tailnet map when a node is re-added, and
  update the service list together with `hosts/envy/adguard.nix`; `dnscrypt-proxy` carries a
  `restartTriggers` entry on that file so activation reloads it.
- Never re-enable resolved or resolvconf to make MagicDNS work: tailscaled would write a
  resolver into a chain dnscrypt owns, and the whole local stack depends on
  `127.0.0.1:53` being dnscrypt.

## Work Guidance

- Build parallelism is capped by `nix.settings.cores = 8` in `default.nix`. binfmt/qemu-user
  runs one `qemu-aarch64` process per emulated process, so an un-capped `cores = 0` aarch64
  kernel build (`-j20`) spawns ~90 qemu processes and pins all 20 cores. Override for a
  single invocation with `NIX_CONFIG='cores = N'`; raise the setting if native builds need
  more.
- Suspend/GNOME-freeze mitigations live here and must stay when touching boot/sleep config:
  - `hardware.nix`: `i915.enable_dc=0`, `i915.enable_psr=0`, `i915.enable_fbc=0` (post-resume shell freeze: pointer moves but clicks/overview die).
  - `default.nix`: `SYSTEMD_SLEEP_FREEZE_USER_SESSIONS = "false"` on all four systemd sleep services (KVM deadlock during suspend).
  - `hardware.nix`: `loader.systemd-boot.configurationLimit = 12` (overrides the repo default of 5 in `common/nix.nix`) to keep rollback generations.
- Use the system nix binary from `/nix/store/*-nix-*/bin/nix` for evals if the profile nix misbehaves.
- Verify flake.lock pins a channel commit before deploying (cache-miss/gap-commit issue).
- DisplayLink dock hotplug needs the USBGuard allow rules for its chained VIA Labs hubs/billboard
  (`2109:0822`, `1822`, `2822`, `3822`, `4822`, `6822`, `8822`) and the composite DisplayLink device
  (`17e9:7000`, which also carries the dock's Ethernet/audio interfaces) in `common/security/usbguard.nix`:
  `presentDevicePolicy = "allow"` only covers a dock attached at boot, hotplug is otherwise blocked before
  `evdi`/`DisplayLinkManager` see it. The dock-keyboard (`1a81:2014`), mouse (`1c4f:0054`) and Logitech
  C920 webcam (`046d:08e5`) are composite devices, so the single-interface `03:*:*`/`0e:*:*` allow rules do not
  match them; they need explicit `allow id` rules. The dock's card-reader/storage (`21c4:b060`) stays blocked.
- Kernel policy: `hardware.nix` sets `kernelPackages = pkgs.linuxPackages_latest` — never pin a
  numbered series (`linuxPackages_7_2`). nixpkgs deletes EOL series outright (`error: linux 7.2
  was removed because it has reached its end of life upstream`), which hard-fails evaluation on
  the next lock bump, and any series pin breaks when its own EOL arrives. What actually breaks
  on a kernel bump are the out-of-tree modules: `evdi` (DisplayLink, `extraModulePackages`),
  `tuxedo-drivers` (`hardware.tuxedo-drivers`), `opensnitch-ebpf`. Check them with
  `nix build ".#nixosConfigurations.clawfinger.config.boot.kernelPackages.<name>"`; only the
  channel-default kernel gets cached module builds, so a non-default kernel rebuilds
  `tuxedo-drivers` locally.
- `tuxedo-drivers` carries a local override in `hardware.nix`: nixpkgs' 4.20.1 still registers a
  `struct acpi_driver`, which kernel 7.3 removed (`'struct acpi_driver' has no member named
  'name'`), so the set is `linuxPackages_latest.extend` with the package pinned to upstream
  v4.25.0. 4.25.0 also moved the udev rules to `files/usr/lib/udev/rules.d`, hence the
  `postInstall` override — without it `substituteInPlace` aborts on an unmatched glob. Drop both
  once nixpkgs ships >= 4.25 and the plain package builds.
- NVMe/BTRFS read-only mitigations in `hardware.nix`: kernel params
  `nvme_core.default_ps_max_latency_us=0 pcie_aspm=off pcie_port_pm=off`, plus a udev rule
  pinning every NVMe PCI function to full power (`SUBSYSTEM=="pci", DRIVER=="nvme"` — do NOT
  match `KERNEL=="nvme*"` + `SUBSYSTEM=="pci"`, that combination never fires).
- `btrfs-readonly-monitor.service` polls `/home` writability; on failure it self-heals by
  PCI remove+rescan of ONLY the NVMe function backing `/home` (resolved via findmnt ->
  dm-N -> slaves -> nvme class dir), then rw remounts; alerts if still broken. Never widen
  the removal to all NVMe devices — the other drive hosts the root filesystem.
- `services.btrfs.autoScrub` scrubs `/home` weekly (single-device btrfs has no
  redundancy — scrub detects checksum errors, restic restore is the repair path).
- Power/fan policy is split between two non-overlapping owners; do not add a third
  (`tlp`, `tuned`, `auto-cpufreq` are asserted against by nixpkgs, and TCC's `tccd`
  and tuxedo-rs/`tailord` may never run beside `tuxedo-control` — all of them drive
  `/dev/tuxedo_io`):
  - **power-profiles-daemon owns CPU policy.** Enabled by the GNOME desktop module
    (`services.power-profiles-daemon.enable` defaults to true there), so it must not
    be listed in `packages.nix` again. On this board it only drives intel_pstate EPP
    — there is no `/sys/firmware/acpi/platform_profile` (`PlatformDriver:
    placeholder`), so the GNOME power-mode slider cannot reach fans or TDP.
  - **tuxedo-control owns the fan curve** (`hosts/clawfinger/tuxedo.nix`), running its
    `Quiet` profile: 0 % up to 50 °C, 20 % at 51 °C, 33 % at 70 °C, 70 % at 85 °C, plus
    its own floor from 75 °C (30 % at 75, 60 % at 85). The driver clamps sub-25 %
    duties up (off below ~12 %), so under 50 °C the fan is effectively off-or-25 %;
    above that the noise is thermal, not policy.
  - **This board is registered by a repo patch, not upstream.** tuxedo-control refuses
    every fan/EC write for model ids missing from its `KNOWN_MODELS` registry and then
    runs read-only *silently*. `hosts/clawfinger/tuxedo-control/0001-register-model-0x18.patch`
    (applied through `overrideAttrs`) adds model `0x18` — InfinityBook Pro Gen8 MK1,
    `PH4PRX1/PH6PRX1`, NB02 universal fan path, `0x0751` bit `0x40` clear in probe. The
    flake input is pinned to a rev, so the pin and that hunk move together; after a bump
    re-run the registry grep under Verification.
  - **No performance/TDP management:** the board reports `perf profiles avail = 0`, so
    profile `perf` fields are inert here (tailord said the same: "No performance profile
    handler available").
  - **Keyboard: brightness only.** `keyboard.backlight.brightness = 2` on
    `white:kbd_backlight` (max 2). tailord's colour cycle is gone; `/etc/tailord` stays on
    disk untouched, so re-enabling tuxedo-rs restores the previous behaviour.
- The Tailor AC/battery switch went with tailord (`power.nix` deleted): tuxedo-control has
  no power-source trigger, so one profile runs on AC and battery alike. A battery profile
  would have to drive the daemon's socket (`/run/tuxedo-control.sock`) — add it only if
  that split is actually wanted.
- FIDO unlock comes from `modules/solokey.nix` and is enabled **per service only**:
  `login` (GDM unlock/login, since `gdm-password` does `auth substack login`) and
  `polkit-1` (the `run0` prompt). Never set `security.pam.u2f.enable = true`: it
  defaults every service to u2f, so `sshd`, `cups`, `runuser`, `su` and
  `gdm-launch-environment` would wait for a touch in front of their password prompt,
  and dialogs that cannot render the `cue` text stall silently.
- The authfile is `/etc/security/fido2_keys`, mutable state outside Nix. Enrollment
  (run via `run0`): `pamu2fcfg > /etc/security/fido2_keys` for the first key,
  `pamu2fcfg -n >> /etc/security/fido2_keys` for each additional one. pam_u2f only
  rejects an authfile that is group/world-writable, so the user-owned `0644` file is
  valid; the root-owned `security.pam.u2f.settings` module config file is not used.
- The enrolled key is a Solo 2 (VID/PID `1209:beee`) whose CTAP2 parser rejects every
  request with a nested structure: `getAssertion` carrying an `allowList` and
  `makeCredential` with `rp`/`user`/`pubKeyCredParams` answer `0x12 INVALID_CBOR`,
  while `authenticatorGetInfo` and a flat `getAssertion` succeed. pam_u2f always sends
  an `allowList`, so FIDO auth cannot succeed with this key — the `cue` still appears,
  the touch is ignored, and the stack falls through to the password. Repro under
  Verification before blaming PAM. The only software repair is a Solo 2 DFU re-flash;
  a replacement key needs re-enrollment in the authfile.
- The key also drops off the USB bus while plugged in (`USB disconnect`,
  `device descriptor read/64, error -110`, ports 3-2/3-4), and after such a reset the
  HID interface can stay claimed by `usbfs` with no `/dev/hidraw` node until the key is
  replugged. Check with `journalctl -k -b | grep -E 'usb 3-(2|4):'` and
  `readlink -f /sys/bus/usb/devices/*:1.1/driver`.

## Verification

```sh
# Eval resolved kernel params and generation limit without building
nix eval --raw '.#nixosConfigurations.clawfinger.config.boot.kernelParams' \
  --apply 'p: builtins.concatStringsSep " " p'
nix eval '.#nixosConfigurations.clawfinger.config.boot.loader.systemd-boot.configurationLimit'
nix eval '.#nixosConfigurations.clawfinger.config.nix.settings.cores' # must be 8
# Verify udev rule targets the PCI function (must contain DRIVER=="nvme")
nix eval --raw '.#nixosConfigurations.clawfinger.config.services.udev.extraRules' | grep DRIVER
# Orca Mobile is exposed only through Tailscale
nix eval --json '.#nixosConfigurations.clawfinger.config.networking.firewall.interfaces.tailscale0.allowedTCPPorts' # must be [6768]
# Tailnet names come from dnscrypt cloaking; tailscaled must not manage DNS here
nix eval --raw '.#nixosConfigurations.clawfinger.config.systemd.services.tailscaled-set.script' # --accept-dns=false
nix eval --raw '.#nixosConfigurations.clawfinger.config.environment.etc."cloaking-rules.txt".text'
nix eval --json '.#nixosConfigurations.clawfinger.config.systemd.services.dnscrypt-proxy.restartTriggers' # must list etc-cloaking-rules.txt
# After a switch: names resolve, and the status health check is silent
dig +short envy.tail6fda3.ts.net @127.0.0.1
tailscale status | sed -n '/Health check/,$p'
# Declared OpenSnitch rules resolve (126 entries; adb + keyguard allows present)
nix eval --json '.#nixosConfigurations.clawfinger.config.services.opensnitch.rules' --apply 'r: builtins.attrNames r' \
  | tr ',' '\n' | grep -E 'allow-always-android-platform-tools-adb|allow-always-bin-keyguard-wrapped'
# Fan control: tuxedo-control is the only controller, and the board is in its registry
nix eval --raw '.#nixosConfigurations.clawfinger.config.systemd.services.tuxedo-control.serviceConfig.ExecStart'
nix eval --json '.#nixosConfigurations.clawfinger.config.systemd.services' --apply 's: builtins.hasAttr "tailord" s' # false
out=$(nix build --no-link --print-out-paths '.#nixosConfigurations.clawfinger.config.services.tuxedo-control.package')
grep -a -c 'InfinityBook Pro Gen8 MK1' "$out/bin/.tuxedo-controld-wrapped" # 1 — 0 means read-only mode
nix eval --json '.#nixosConfigurations.clawfinger.config.boot.kernelModules' | grep -q tuxedo_io
# FIDO is scoped: login + polkit-1 carry pam_u2f, nothing else does
for s in login polkit-1 sshd cups runuser su gdm-launch-environment; do
  p=$(nix build ".#nixosConfigurations.clawfinger.config.environment.etc.\"pam.d/$s\".source" --no-link --print-out-paths)
  printf '%-22s %s\n' "$s" "$(grep -c pam_u2f "$p")"
done
# FIDO CTAP2 parser: flat getInfo must answer 0x00, and getAssertion must answer 0x2e
# flat but 0x12 once an allowList is added (that 0x12 is the defect, not a device state)
nix shell --impure --expr '(import <nixpkgs> {}).python3.withPackages (p: [ p.fido2 ])' -c python3 - <<'PY'
import os
from fido2.hid import CtapHidDevice
from fido2 import cbor
dev = next(CtapHidDevice.list_devices()); h = b"\x01" * 32; cred = os.urandom(32)
def call(label, body=None):
    resp = dev.call(0x10, b"\x04" if body is None else b"\x02" + cbor.encode(body))
    print(label, hex(resp[0]))
call("getInfo            ", None)
call("assert flat        ", {1: "example.com", 2: h})
call("assert allowList   ", {1: "example.com", 2: h, 3: [{1: "public-key", 2: cred}]})
PY
```

After deploy + reboot: `/proc/cmdline` must contain `i915.enable_dc=0`; `journalctl -b | grep 'froze unit'` should show no user.slice freezing on suspend. After a switch (no reboot required): both `/sys/class/nvme/nvme*/device/power/control` must be `on` and `d3cold_allowed` must be `0`. After a switch: `journalctl -u tuxedo-control -b` logs model id `0x18` and must not say read-only, and `run0 tuxedo-prober info` shows a duty following the `Quiet` curve (0 % below 50 °C) instead of tailord's 76 % at 81 °C.

## Child DOX Index

Not yet split into child docs; all clawfinger rules live here.
