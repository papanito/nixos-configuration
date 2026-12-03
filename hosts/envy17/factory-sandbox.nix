{ pkgs, ... }:

let
  subnet = "172.31.0.0/24";
  gateway = "172.31.0.1";
  proxyPort = 8443;
in
{
  # The factory runner's jobs join their own bridge. It exists so egress can be
  # filtered on one known source range instead of docker0, which every other
  # container on this host shares.
  systemd.services.factory-sandbox = {
    description = "Docker network and egress rules for the factory sandbox";
    wantedBy = [ "multi-user.target" ];
    after = [ "docker.service" "firewall.service" ];
    requires = [ "docker.service" ];
    path = [ pkgs.docker pkgs.iptables ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      docker network inspect factory >/dev/null 2>&1 || \
        docker network create --driver bridge --subnet ${subnet} --gateway ${gateway} factory

      # Port 443 leaves the subnet only towards the SNI allowlist below.
      iptables -t nat -C PREROUTING -s ${subnet} -p tcp --dport 443 \
        -j REDIRECT --to-ports ${toString proxyPort} 2>/dev/null || \
      iptables -t nat -A PREROUTING -s ${subnet} -p tcp --dport 443 \
        -j REDIRECT --to-ports ${toString proxyPort}

      # Everything else the subnet tries to route is dropped, including the
      # LAN and other docker networks.
      iptables -C DOCKER-USER -s ${subnet} -j DROP 2>/dev/null || \
        iptables -I DOCKER-USER -s ${subnet} -j DROP
    '';
    preStop = ''
      iptables -t nat -D PREROUTING -s ${subnet} -p tcp --dport 443 \
        -j REDIRECT --to-ports ${toString proxyPort} 2>/dev/null || true
      iptables -D DOCKER-USER -s ${subnet} -j DROP 2>/dev/null || true
    '';
  };

  # SNI allowlist: the TLS handshake is passed through untouched, so there is
  # no interception and no client configuration. Anything not named below is
  # sent to the discard port and fails closed.
  environment.etc."factory-sni-proxy/nginx.conf".text = ''
    worker_processes 1;
    pid /run/nginx-factory/nginx.pid;
    error_log stderr warn;

    events {
      worker_connections 256;
    }

    stream {
      access_log off;

      map $ssl_preread_server_name $upstream {
        # ADR 0014: the module hosts each pilot's install step needs.
        gitlab.com              gitlab.com:443;
        registry.gitlab.com     registry.gitlab.com:443;
        ollama.com              ollama.com:443;
        proxy.golang.org        proxy.golang.org:443;
        sum.golang.org          sum.golang.org:443;
        storage.googleapis.com  storage.googleapis.com:443;
        registry.npmjs.org      registry.npmjs.org:443;
        default                 127.0.0.1:9;
      }

      server {
        listen ${gateway}:${toString proxyPort};
        ssl_preread on;
        proxy_pass $upstream;
        resolver 127.0.0.53 valid=60s;
        resolver_timeout 5s;
        proxy_connect_timeout 10s;
        proxy_timeout 300s;
      }
    }
  '';

  systemd.services.factory-sni-proxy = {
    description = "SNI allowlist for the factory sandbox";
    wantedBy = [ "multi-user.target" ];
    after = [ "factory-sandbox.service" "systemd-resolved.service" ];
    requires = [ "factory-sandbox.service" ];
    serviceConfig = {
      ExecStart = "${pkgs.nginx}/bin/nginx -c /etc/factory-sni-proxy/nginx.conf -g 'daemon off;'";
      RuntimeDirectory = "nginx-factory";
      DynamicUser = true;
      Restart = "on-failure";
      NoNewPrivileges = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
    };
  };

  # The redirect targets the proxy on the bridge address; the firewall still
  # needs the port open for that hop.
  networking.firewall.allowedTCPPorts = [ proxyPort ];
}
