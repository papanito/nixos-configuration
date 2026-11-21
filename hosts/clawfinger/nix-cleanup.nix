{ lib, pkgs, ... }:
# Weekly nix hygiene for clawfinger's SYSTEM profile: keep the last 4 system
# generations and then run a store-wide GC. This is the host-side twin of the
# CI `nixos-cleanup` schedule (which does the same on envy17); the daily
# nix-gc from common/nix.nix never prunes generations, it only ages store
# paths out after 30 days.
#
# Runs as root via a SYSTEM unit (the profile lives under /nix/var/nix —
# root-only, same reason the CI job sshs to a sudoer). Same
# background-maintenance posture as nix-gc: idle I/O class, low weights, and
# no boot catch-up (Persistent = false — a missed Sunday waits for the next
# slot instead of competing with session startup on boot).
let
  # `head -n -4` on the ascending generation list keeps newest 4 (current
  # included); the empty case is guarded because `nix-env
  # --delete-generations` errors on an empty list.
  cleanupScript = pkgs.writeShellScript "nix-system-cleanup" ''
    set -u
    export PATH="${pkgs.nix}/bin:${pkgs.coreutils}/bin"
    ids=$(nix-env -p /nix/var/nix/profiles/system --list-generations 2>/dev/null \
          | grep -E '^[[:space:]]*[0-9]+' | awk '{print $1}')
    echo "system generations before: $(echo $ids | wc -w) (current: $(readlink /nix/var/nix/profiles/system | grep -oE '[0-9]+'))"
    old=$(echo "$ids" | tr ' ' '\n' | head -n -4 | tr '\n' ' ')
    if [ -n "$old" ]; then
      echo "deleting: $old"
      nix-env -p /nix/var/nix/profiles/system --delete-generations $old
    fi
    nix-collect-garbage | tail -1
    echo "store after: $(df -h /nix | tail -1 | awk '{print \"used \" \$3 \", free \" \$4}')"
  '';
in
{
  systemd.services.nix-system-cleanup = {
    description = "Prune clawfinger's system nix profile to the last 4 generations and GC";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = cleanupScript;
      Nice = 19;
      IOSchedulingClass = "idle";
      CPUWeight = 20;
      IOWeight = 20;
    };
  };

  # Sunday 04:00 keeps clear of the fleet's other maintenance windows
  # (nix-gc 00:00+1h jitter, auto-upgrade 02:00+45min) and matches the CI
  # nixos-cleanup Sunday cadence (which runs on envy17, not here).
  systemd.timers.nix-system-cleanup = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "Sun 04:00";
      RandomizedDelaySec = "30min";
      Persistent = false;
    };
  };
}
