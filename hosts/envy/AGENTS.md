# envy — household services host (10.0.0.10)

## Purpose

Always-on house server: AdGuard Home as the LAN DNS resolver, Jellyfin on the
`/media` disk, the (currently disabled) rclone sync jobs, and Home Assistant.

## Ownership

- Host entry: `flake.nix` → `hosts.envy = { type = "server"; targetIP = "10.0.0.10"; interface = "enp0s20f0u5"; prefixLength = 16; }`; deploy with `nix develop --command panix deploy -t envy` (tag `x86`, also `deploy:x86` in CI).
- Per-service files, all imported from `default.nix`: `adguard.nix` (DNS), `jellyfin.nix` (media), `rclone.nix` (B2 media sync, units disabled), `homeassistant.nix` (smart home), `https.nix` (internal HTTPS vhosts via `common/https`), `networking.nix` (DNS plumbing and firewall), `hardware.nix`.
- Secrets: `hosts/envy/secrets.yaml`, encrypted to both admins + `server_envy` only (`rclone_config` today).

## Local Contracts

### DNS / networking

- AdGuard Home serves DNS on `0.0.0.0:53` and its UI on `0.0.0.0:3003`; upstreams are Quad9 via `127.0.0.1:51` / `[::1]:51`.
- Service and host names for LAN clients (`paperless.home`, `jellyfin.home`, `homeassistant.home`, `ha.home`, `adguard.home`, `<host>.home`, `hermes.home`) are `services.adguardhome.settings.filtering.rewrites` in `adguard.nix`. `mutableSettings` is on and the module merges the Nix settings into `AdGuardHome.yaml` at every start with Nix winning, so the list belongs in the file — a rewrite added only in the UI is replaced on the next restart. `hermes.home` answers envy17's LAN IP (`10.0.0.12`) so LAN clients hit envy17's local Caddy proxy, which forwards to the tailscale0-only dashboard; everything else answers its host's LAN IP. clawfinger keeps the same names in its dnscrypt cloaking rules because it does not use AdGuard as resolver.
- envy is the tailnet's subnet router (`networking.nix`: `useRoutingFeatures = "server"` via `mkForce`, `extraSetFlags = [ "--advertise-routes=10.0.0.0/24" ]`, `checkReversePath = "loose"`), so tailnet clients reach the LAN and the `.home` answers above work remotely. The route needs approval in the Tailscale admin console (Machines → envy → route settings), and split DNS `home` → `100.84.162.30` lives there too — neither is in the repo. Tailnet devices without split DNS still resolve `<host>.tail6fda3.ts.net` through MagicDNS.
- `networking.nix` pins `/etc/resolv.conf` to `127.0.0.1`, disables `resolvconf`, `NetworkManager` DNS and `systemd-resolved`, and sets `net.ipv4.ip_forward = 1` plus `ip_unprivileged_port_start = 0`. Do not re-enable any DNS manager: it overwrites the static file and AdGuard stops answering for the LAN.
- Firewall ports live in `networking.nix`; new services add theirs there or next to their service.

### Internal HTTPS

- `https.nix` enables `homelab.https` (`common/https`) with `jellyfin.home` → `127.0.0.1:8096`, `homeassistant.home` (`ha.home` alias) → `127.0.0.1:8123` and `adguard.home` → `127.0.0.1:3003`; Caddy serves 443/80 with the shared internal CA.
- `homeassistant.nix` sets `external_url`/`internal_url` to `https://homeassistant.home` and trusts Caddy as proxy (`http.trusted_proxies = [ "127.0.0.1" "::1" ]`, `use_x_forwarded_for = true`).

### Jellyfin

- `services.jellyfin.enable`, firewall opened by the module, media on `/media` = `/dev/sda1`.
- `user.max_user_namespaces = 0` (`common/kernel.nix`) forbids the namespace the module's `PrivateUsers=yes` asks for; `jellyfin.nix` forces it to `false`. Any other unit copied from upstream that ships `PrivateUsers=yes` needs the same override, or it dies at step USER (status 217) and the deploy aborts with exit 4.

### Home Assistant

- Native `services.home-assistant` (`homeassistant.nix`), no supervisor and no add-on store. The base config is `default_config` + name/unit system; location, units and the owner account are created during onboarding and stored in `/var/lib/hass/.storage`.
- `configuration.yaml` is a read-only store link (the module's default). YAML-level changes go into `homeassistant.nix` and a deploy; everything the UI manages (entities, automations, dashboards, integrations) lives in `.storage` and survives deploys.
- An integration only works when its Python dependencies are in `services.home-assistant.extraComponents` (list in `homeassistant.nix`: `default_config`, `met`, `esphome`, `hue`, `adguard`, `google`, `google_assistant`, `google_generative_ai_conversation`, `google_translate`, `home_connect`). The UI then says `Config flow could not be loaded: Invalid handler specified` until the component is added — add the integration's slug (the URL part, e.g. `hue`) to the list, deploy, and restart the unit. The NixOS module already sets `PrivateUsers = false` for this unit, so the kernel's `max_user_namespaces = 0` is not a problem here.
- Firewall: `8123` is opened in `homeassistant.nix`. Zeroconf discovery does not need avahi; HomeKit would need `21063` plus UDP `5353` (`openFirewallForComponents` covers both).
- The module switches `hardware.bluetooth` on by itself because the default component set pulls the Bluetooth stack in (`habluetooth`/`bleak`); `bluetooth.service` therefore runs on envy (the board has an adapter, `hci0`), and the `homeassistant` user may scan BLE devices. bluez's D-Bus policy (`bluetooth.conf` in the generation's `share/dbus-1/system.d`) is only read when `dbus-broker` starts — after a deploy that first adds bluez, `bluetooth.service` fails with `Request to own name refused by policy` and Home Assistant logs `habluetooth.scanner` errors. Repair live with `sudo systemctl restart dbus-broker && sudo systemctl start bluetooth`; the daily `dbus-broker-live-update` timer now hashes the store policy tree too (`common/systemd.nix`), so later policy additions apply without a reboot.
- Backup: `/var/lib/hass` sits under `/var/lib`, so `profiles/servers/restic.nix` backs it up daily with the host's B2 repository. Restoring `config/` and `.storage` is enough to bring the instance back.

## Work Guidance

- Prefer the UI for automations and dashboards (they land in `.storage`, are backed up, and need no deploy); reserve `homeassistant.nix` for services, components and the base `homeassistant` block.
- Things that are add-ons upstream become separate NixOS units here: `services.mosquitto` (MQTT), `services.zigbee2mqtt` or `services.zwave-js` (USB stick + udev rule), `services.esphome`, `services.matter-server`.
- Keep AdGuard's ports and DNS wiring untouched when adding a service; a second listener on UDP 53 breaks the LAN resolver.

## Verification

```sh
nix eval --raw '.#nixosConfigurations.envy.config.services.home-assistant.enable'
nix eval --json '.#nixosConfigurations.envy.config.systemd.services.home-assistant.serviceConfig' \
  --apply 'c: { PrivateUsers = c.PrivateUsers; User = c.User; }'   # false, "hass"
ssh nixos@10.0.0.10 'systemctl status home-assistant'
ssh nixos@10.0.0.10 'ss -ltn | grep 8123'
ssh nixos@10.0.0.10 'stat -c "%a %U %n" /var/lib/hass /var/lib/hass/.storage'
ssh nixos@10.0.0.10 'systemctl status caddy; ss -ltn | grep -E ":(80|443)"'
curl -sSI --cacert common/https/internal-ca.crt https://homeassistant.home/ | head -1
```

## Child DOX Index

No child AGENTS.md files — flat file list, no durable sub-boundaries.
