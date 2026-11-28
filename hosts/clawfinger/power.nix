{ pkgs, ... }:
# This board splits hardware control between two non-overlapping daemons:
# power-profiles-daemon owns intel_pstate EPP (no platform_profile here, so the
# GNOME slider cannot reach fans or TDP), tailord owns the fan curve and never
# writes CPU policy. tlp/tuned/auto-cpufreq and TCC's tccd must not be added:
# the first three collide with ppd, tccd drives the same /dev/tuxedo_io as tailord.
#
# tailord has no AC/battery profile switch; this unit adds one. Profile names
# are tailor state in /etc/tailord, not Nix — create them in tailor_gui.
let
  acProfile = "balanced";
  onBatteryProfile = "quiet";

  powerStateScript = pkgs.writeShellScript "tailor-power-state" ''
    set -u

    log() { ${pkgs.util-linux}/bin/logger -t tailor-power-state "$*"; }

    online=""
    for ps in /sys/class/power_supply/*; do
      [ -r "$ps/type" ] || continue
      read -r type < "$ps/type" || continue
      [ "$type" = Mains ] || continue
      read -r online < "$ps/online" || continue
      break
    done

    if [ -z "$online" ]; then
      log "no Mains power supply reported yet — profile unchanged"
      exit 0
    fi

    if [ "$online" = 1 ]; then
      target=${acProfile}
    else
      target=${onBatteryProfile}
    fi

    if ! ${pkgs.systemd}/bin/busctl status com.tux.Tailor >/dev/null 2>&1; then
      log "tailord is not running — profile unchanged"
      exit 0
    fi

    if ! ${pkgs.systemd}/bin/busctl call com.tux.Tailor /com/tux/Tailor \
         com.tux.Tailor.Profiles GetProfile s "$target" >/dev/null 2>&1; then
      log "tailor profile '$target' missing (create it in tailor_gui) — profile unchanged"
      exit 0
    fi

    ${pkgs.systemd}/bin/busctl call com.tux.Tailor /com/tux/Tailor \
      com.tux.Tailor.Profiles SetActiveProfileName s "$target" >/dev/null
    log "AC online=$online -> tailor profile '$target'"
  '';
in
{
  systemd.services.tailor-power-state = {
    description = "Apply the tailor profile matching the current AC state";
    after = [ "tailord.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = powerStateScript;
    };
  };

  # Matched on the supply type: the AC device name is firmware dependent.
  services.udev.extraRules = ''
    SUBSYSTEM=="power_supply", ACTION=="change", ATTR{type}=="Mains", TAG+="systemd", ENV{SYSTEMD_WANTS}+="tailor-power-state.service"
  '';
}
