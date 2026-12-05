{ config, lib, pkgs, ... }:
# Reclaim docker leftovers on the hosts that run it (lenovo, envy17). The CI
# runner on envy17 builds containers constantly: its build cache had grown to
# 106 GB and unused images/volumes filled another 50 GB — that host sat at 85 %
# of a 226 GB disk while the fleet's other hosts were nearly empty.
#
# Volumes are deliberately never pruned: they can hold service data, and the
# reclaimable volume bytes are small next to the image and build-cache gain.
let
  docker = config.virtualisation.docker.package;
  cleanupScript = pkgs.writeShellScript "docker-cleanup" ''
    set -u
    export PATH="${lib.makeBinPath [ docker pkgs.coreutils ]}"
    # stopped containers and unused networks
    docker system prune --force
    # images no container references, once they are two weeks old: the CI
    # runner re-pulls what a job needs, and freshly pulled images stay warm
    docker image prune --all --force --filter until=336h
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

  # Sunday 05:00, after nix-system-cleanup (04:00) has finished.
  systemd.timers.docker-cleanup = lib.mkIf config.virtualisation.docker.enable {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "Sun 05:00";
      RandomizedDelaySec = "30min";
      Persistent = false;
    };
  };
}
