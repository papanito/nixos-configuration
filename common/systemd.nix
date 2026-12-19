{ lib, config, pkgs, version, ... }:
{
  services.journald.settings.Journal = {
    SystemMaxUse = "2G";
  };

  # Do not disable systemd-coredump: with it off, kernel.core_pattern falls
  # back to the literal `core`, so every crash drops an uncapped core.<pid>
  # into the crashing process's CWD (that is how ~19k cores / 21 GB piled up
  # in $HOME, the repo, and a stopped podman container's overlay layer).
  # Keep dumps, but bounded and in one place, so `coredumpctl` still works.
  systemd.coredump = {
    enable = true;
    settings.Coredump = {
      Storage = "external";
      Compress = "yes";
      ProcessSizeMax = "2G";
      MaxUse = "5G";
      KeepFree = "1G";
    };
  };
  # Never touch dbus-broker during activation: nixpkgs bumps change its unit
  # file, and a reload or a stop+start restart kills switch-to-configuration's
  # own D-Bus transport mid-wait, failing every deploy with exit 4/1
  # ("disconnected from D-Bus?"). The unit change instead takes effect at the
  # next reboot; reloadIfChanged=false also covers the lenovo/envy case.
  systemd.services.dbus-broker = {
    reloadIfChanged = lib.mkForce false;
    restartIfChanged = lib.mkForce false;
    # dbus.nix sets restartTriggers = [ configDir ]; switch-to-configuration
    # restarts the unit whenever that store path changes (nixpkgs bumps,
    # policy edits) — bypassing restartIfChanged — and killing the bus mid-
    # switch fails the activation. The live-update timer applies those
    # changes outside the switch instead.
    restartTriggers = lib.mkForce [ ];
  };
  systemd.user.services.dbus-broker = {
    reloadIfChanged = lib.mkForce false;
    restartIfChanged = lib.mkForce false;
    restartTriggers = lib.mkForce [ ];
  };

  # dbus-broker restart is applied by a timer instead of activation (where it
  # would kill switch-to-configuration's own bus connection): when the running
  # broker differs from the generation's binary or the bus policy file
  # changed, restart it at a quiet slot. Keeps servers that never reboot on
  # current dbus without deploy-time bus teardown.
  systemd.services.dbus-broker-live-update = {
    description = "Apply a pending dbus-broker update/policy change";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = pkgs.writeShellScript "dbus-broker-live-update" ''
        set -u
        state=/var/lib/dbus-broker-live-update.state
        running=$(readlink -f "/proc/$(${pkgs.procps}/bin/pidof -s dbus-broker-launch 2>/dev/null)/exe" 2>/dev/null || echo none)
        current=$(readlink -f /run/current-system/sw/bin/dbus-broker-launch)
        # The bus policy spans two trees: /etc/dbus-1 (system.conf) and the
        # generation's share/dbus-1/system.d, where per-service policies are
        # symlinks into the store (-L reads through them).
        confhash=$(${pkgs.findutils}/bin/find -L /etc/dbus-1 /run/current-system/sw/share/dbus-1 -type f -print0 2>/dev/null | sort -z | ${pkgs.coreutils}/bin/xargs -0 ${pkgs.coreutils}/bin/sha256sum 2>/dev/null | ${pkgs.coreutils}/bin/sha256sum | ${pkgs.coreutils}/bin/cut -d' ' -f1)
        lastconf=$(cat "$state" 2>/dev/null || echo "$confhash")
        if [ "$running" != "$current" ] || [ "$confhash" != "$lastconf" ]; then
          echo "restarting dbus-broker: binary $running -> $current, policy changed=$([ "$confhash" != "$lastconf" ] && echo yes || echo no)"
          ${pkgs.systemd}/bin/systemctl restart dbus-broker
          echo "$confhash" > "$state"
        else
          echo "dbus-broker up to date ($current)"
        fi
      '';
      Nice = 10;
    };
  };
  systemd.timers.dbus-broker-live-update = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "05:00";
      RandomizedDelaySec = "30min";
      Persistent = false;
    };
  };
}
