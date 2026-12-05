{ lib, pkgs, ... }:
# Weekly nix hygiene for every host: prune each profile to its last few
# generations, then run a store-wide GC. The daily nix-gc from common/nix.nix
# only ages paths out after 30 days and never prunes generations, and a
# generation link roots its whole closure — so nothing is freed until the old
# generations go (lenovo had 31 generations and a 23 GB store, envy17 35 GB).
#
# Runs as root via a SYSTEM unit: the profiles live under /nix/var/nix, which
# only root can write. Same background-maintenance posture as nix-gc: idle I/O
# class, low weights, and no boot catch-up (Persistent = false — a missed run
# waits for the next slot instead of competing with boot).
let
  cleanupScript = pkgs.writeShellScript "nix-system-cleanup" ''
    set -u
    export PATH="${lib.makeBinPath [ pkgs.nix pkgs.coreutils pkgs.gnugrep pkgs.gawk pkgs.findutils ]}"

    # `head -n -N` on the ascending generation list keeps the newest N (current
    # included); the guard covers a profile with fewer generations than N,
    # where `nix-env --delete-generations` would error on an empty list.
    prune() {
      profile=$1
      keep=$2
      [ -e "$profile" ] || return 0
      ids=$(nix-env -p "$profile" --list-generations 2>/dev/null \
            | grep -E '^[[:space:]]*[0-9]+' | awk '{print $1}')
      old=$(echo "$ids" | head -n -"$keep" | tr '\n' ' ')
      if [ -n "$old" ]; then
        echo "pruning $profile to the last $keep: deleting $old"
        nix-env -p "$profile" --delete-generations $old
      else
        echo "$profile: nothing to prune"
      fi
    }

    prune /nix/var/nix/profiles/system 4
    # home-manager user profiles accumulate on their own: the system GC cannot
    # reach them, and no other timer prunes them.
    for profile in /nix/var/nix/profiles/per-user/*/home-manager; do
      prune "$profile" 3
    done

    nix-collect-garbage | tail -1
    echo "store after: $(df -h /nix | tail -1 | awk '{print "used " $3 ", free " $4}')"
  '';
in
{
  systemd.services.nix-system-cleanup = {
    description = "Prune nix profiles to their last generations and GC the store";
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
  # (nix-gc 00:00+1h jitter, auto-upgrade 02:00+45min).
  systemd.timers.nix-system-cleanup = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "Sun 04:00";
      RandomizedDelaySec = "30min";
      Persistent = false;
    };
  };
}
