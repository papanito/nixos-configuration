{ ... }:

{
  homelab.https = {
    enable = true;
    sites = {
      "paperless.home" = {
        upstream = "http://127.0.0.1:58080";
      };
    };
  };
}
