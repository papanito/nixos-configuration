{ config, lib, pkgs, ... }:
# Reclaim docker leftovers on the hosts that run it (lenovo, envy17). The CI
# runner on envy17 builds containers constantly: its build cache had grown to
# 106 GB and unused images to 39 GB — that host sat at 85 % of a 226 GB disk
# while the rest of the fleet was nearly empty. Weekly was too slow for a
# runner that pulls and builds every day, so this runs daily.
#
# Volumes are deliberately never pruned: they can hold service data, and the
# reclaimable volume bytes are small next to the image and build-cache gain.
# Networks are never pruned either, and `docker system prune` is not used: it
# removes unused networks, and the factory runner attaches every sandboxed job
# to a named bridge that has no containers between jobs (2026-12-06).
let
  docker = config.virtualisation.docker.package;
  cleanupScript = pkgs.writeShellScript "docker-cleanup" ''
    set -u
    export PATH="${lib.makeBinPath [ docker pkgs.coreutils ]}"
    # stopped containers only
    docker container prune --force
    # images no container references, once they are three days old: a CI job
    # re-pulls what it needs, and the window keeps a day of rebuilds warm
    docker image prune --all --force --filter until=72h
    # the CI build cache is the big one; keep a 20 GB working set
    docker builder prune --all --force --keep-storage 20GB
    df -h / | tail -1
  '';
in
{
  systemd.services.docker-cleanup = lib.mkIf config.virtualisation.docker.enable {
    description = "Reclaim unused docker images, stopped containers and build cache";
    requires = [ "docker.service" ];
    after = [ "docker.service" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = cleanupScript;
      Nice = 19;
      IOSchedulingClass = "idle";
      CPUWeight = 20;
      IOWeight = 20;
    };
  };

  # Daily at 05:00, after the 04:00 nix cleanup on Sundays. No boot catch-up:
  # a missed run waits for the next slot (see nix-gc in common/nix.nix).
  systemd.timers.docker-cleanup = lib.mkIf config.virtualisation.docker.enable {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "*-*-* 05:00:00";
      RandomizedDelaySec = "30min";
      Persistent = false;
    };
  };
}
