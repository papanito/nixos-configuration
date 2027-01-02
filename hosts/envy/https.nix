{ ... }:

{
  homelab.https = {
    enable = true;
    sites = {
      "jellyfin.home" = {
        upstream = "http://127.0.0.1:8096";
      };
      "homeassistant.home" = {
        aliases = [ "ha.home" ];
        upstream = "http://127.0.0.1:8123";
      };
      "adguard.home" = {
        upstream = "http://127.0.0.1:3003";
      };
    };
  };
}
