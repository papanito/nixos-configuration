{ lib, pkgs, ... }:
# Weekly user-profile nix hygiene for the papanito account (home-manager and
# other user-level generations). Complements the system-profile nix-gc from
# common/nix.nix, which only ages generations out after 30 days and never
# touches the user profile.
#
# Runs as a SYSTEM unit with User=papanito (not a user timer) so it fires
# whether or not a graphical session is up. Same background-maintenance
# posture as nix-gc: idle I/O class, low weights, and no boot catch-up
# (Persistent = false — a missed Sunday waits for the next slot instead of
# competing with session startup on boot).
let
  # Keep the newest 4 generations of the user profile, then free the store.
  # The list is ascending, so `head -n -4` keeps current + 3; empty output is
  # guarded because `nix-env --delete-generations` errors on an empty list.
  cleanupScript = pkgs.writeShellScript "nix-user-cleanup" ''
    set -u
    export PATH="${pkgs.nix}/bin:${pkgs.coreutils}/bin"
    prof="$HOME/.local/state/nix/profiles/profile"
    ids=$(nix-env -p "$prof" --list-generations 2>/dev/null \
          | grep -E '^[[:space:]]*[0-9]+' | awk '{print $1}')
    echo "user generations: $(echo $ids | wc -w)"
    old=$(echo "$ids" | tr ' ' '\n' | head -n -4 | tr '\n' ' ')
    if [ -n "$old" ]; then
      echo "deleting old generations: $old"
      nix-env -p "$prof" --delete-generations $old
    fi
    nix-collect-garbage | tail -1
    echo "store after: $(df -h /nix | tail -1 | awk '{print \"used \" \$3 \", free \" \$4}')"
  '';
in
{
  systemd.services.nix-user-cleanup = {
    description = "Prune the papanito nix profile to the last 4 generations and GC";
    serviceConfig = {
      Type = "oneshot";
      User = "papanito";
      Group = "users";
      Environment = "HOME=/home/papanito";
      ExecStart = cleanupScript;
      Nice = 19;
      IOSchedulingClass = "idle";
      CPUWeight = 20;
      IOWeight = 20;
    };
  };

  # Sunday 04:00 keeps clear of the fleet's other maintenance windows
  # (nix-gc 00:00+1h jitter, auto-upgrade 02:00+45min, CI cleanup 04:00
  # runs on envy17, not here).
  systemd.timers.nix-user-cleanup = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "Sun 04:00";
      RandomizedDelaySec = "30min";
      Persistent = false;
    };
  };
}
