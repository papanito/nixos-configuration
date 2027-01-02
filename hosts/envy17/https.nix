{ ... }:

{
  homelab.https = {
    enable = true;
    sites = {
      # The dashboard still binds tailscale0 only and keeps its tailnet
      # public_url; Caddy reaches it on that tailnet address and rewrites Host
      # and Origin to the bound host so the DNS-rebinding and WebSocket origin
      # checks accept requests made through https://hermes.home.
      "hermes.home" = {
        upstream = "http://100.77.170.127:9119";
        headerUp = {
          Host = "100.77.170.127:9119";
          Origin = "http://100.77.170.127:9119";
        };
      };
    };
  };
}
