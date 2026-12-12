{ config, pkgs, ... }:
let
  printer_ip = "10.0.0.100";
  target_dir = "/var/lib/paperless/consume";
in
{
  environment.systemPackages = with pkgs; [
    nodejs
  ];

  # Allow the specific port HP uses for the "Scan to Computer" handshake
  networking.firewall.allowedTCPPorts = [ 8080 3389 445 ]; # 8080 is often used by the listener
  networking.firewall.allowedUDPPorts = [ 137 138 5353 ]; # mDNS/Avahi for discovery

  # 2. Create a background service to listen for the printer
  systemd.services.hp-push-scan = {
    description = "HP Scan-to-Computer Push Listener";
    after = [ "network.target" ];
    wantedBy = [ "multi-user.target" ];

    # Ensure the service has the necessary binaries in its environment
    path = with pkgs; [
      bash
      coreutils
      nodejs
    ];

    serviceConfig = {
      # We use npx to run the tool without 'installing' it globally
      ExecStart = "${pkgs.nodejs}/bin/npx node-hp-scan-to adf-autoscan -n'HP ENVY Inspire 7900e' -a ${printer_ip} -d ${target_dir} -r 300 --pdf -p yyyymmdd_hhMMdss";
      User = "paperless";
      Group = "paperless";
      # Hardening: prevent the service from gaining new privileges
      NoNewPrivileges = true;
      ProtectSystem = "strict";

      # This creates a virtual /tmp just for this service
      PrivateTmp = true;

      StateDirectory = "paperless"; # Creates /var/lib/paperless with correct perms
      Restart = "always";

      # This environment variable helps npm/npx know where to store its cache:with ; ;
      Environment = "HOME=/var/lib/paperless";
    };
  };

  # After repeated 502/ECONNRESET answers from the printer the listener stops
  # polling while the npx wrapper keeps the process alive, so Restart=always
  # never fires. A stalled loop does no I/O at all; a healthy one polls the
  # printer continuously, so an unchanged rchar over a minute means it is wedged.
  systemd.services.hp-push-scan-watchdog = {
    description = "Restart the HP scan listener when its poll loop stalls";
    path = with pkgs; [ coreutils curl gawk ];
    serviceConfig.Type = "oneshot";
    script = ''
      # Nothing to restart while the printer itself is unreachable.
      curl -sS -m 3 -o /dev/null http://${printer_ip}:8080/Scan/Status || exit 0

      cgroup=/sys/fs/cgroup/system.slice/hp-push-scan.service
      rchar() {
        total=0
        for pid in $(cat "$cgroup/cgroup.procs" 2>/dev/null); do
          [ -r "/proc/$pid/io" ] && total=$((total + $(awk '/^rchar/{print $2}' "/proc/$pid/io")))
        done
        echo "$total"
      }

      before=$(rchar)
      sleep 60
      after=$(rchar)
      if [ "$before" = "$after" ]; then
        echo "poll loop stalled (rchar unchanged at $before), restarting hp-push-scan"
        ${config.systemd.package}/bin/systemctl restart hp-push-scan.service
      fi
    '';
  };

  systemd.timers.hp-push-scan-watchdog = {
    wantedBy = [ "timers.target" ];
    timerConfig.OnCalendar = "*-*-* *:0/5:00";
  };
}
