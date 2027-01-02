{ config, lib, ... }:

let
  cfg = config.homelab.https;
  caId = "homelab";
in
{
  options.homelab.https = {
    enable = lib.mkEnableOption "internal HTTPS reverse proxy for .home services";

    sites = lib.mkOption {
      default = { };
      description = ''
        Virtual hosts served by Caddy, keyed by hostname. Certificates are
        issued by the shared internal CA; HTTP requests redirect to HTTPS.
      '';
      type = lib.types.attrsOf (lib.types.submodule {
        options = {
          upstream = lib.mkOption {
            type = lib.types.str;
            example = "http://127.0.0.1:8080";
            description = "Origin URL the proxy forwards requests to.";
          };
          aliases = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [ ];
            description = "Extra hostnames served with the same certificate and settings.";
          };
          headerUp = lib.mkOption {
            type = lib.types.attrsOf lib.types.str;
            default = { };
            example = { Host = "127.0.0.1:9119"; };
            description = "Request headers rewritten before forwarding to the upstream.";
          };
          extraConfig = lib.mkOption {
            type = lib.types.lines;
            default = "";
            description = "Extra Caddyfile directives appended inside the site block.";
          };
        };
      });
    };
  };

  config = lib.mkMerge [
    # The root certificate is public; every host trusts it so curl/tools see the
    # same chain browsers do once the root is installed on them.
    {
      security.pki.certificateFiles = [ ./internal-ca.crt ];
    }

    (lib.mkIf cfg.enable {
      # Shared internal CA root key, encrypted to all server hosts. The root
      # certificate itself is committed next to this module.
      sops.secrets.internal_ca_key = {
        sopsFile = ../../profiles/servers/secrets.yaml;
        key = "internal_ca_key";
        owner = "root";
        group = "caddy";
        mode = "0440";
      };

      services.caddy = {
        enable = true;
        globalConfig = ''
          skip_install_trust
          pki {
            ca ${caId} {
              name "Homelab Internal CA"
              root {
                format pem_file
                cert ${./internal-ca.crt}
                key ${config.sops.secrets.internal_ca_key.path}
              }
            }
          }
        '';
        virtualHosts = lib.mapAttrs
          (host: site: {
            serverAliases = site.aliases;
            extraConfig = ''
              tls {
                issuer internal {
                  ca ${caId}
                }
              }
              reverse_proxy ${site.upstream} {
                ${lib.concatStringsSep "\n" (
                  lib.mapAttrsToList (name: value: ''header_up ${name} "${value}"'') site.headerUp
                )}
              }
              ${site.extraConfig}
            '';
          })
          cfg.sites;
      };

      networking.firewall.allowedTCPPorts = [ 80 443 ];
    })
  ];
}
