
{ config, pkgs, ... }:
{
  services.adguardhome = {
    enable = true;
    settings = {
      http = {
        # You can select any ip and port, just make sure to open firewalls where needed
        address = "0.0.0.0:3003";
      };
      dns = {
        bind_hosts = [ "0.0.0.0" ]; # **Crucial: Tells AGH to listen on all interfaces**
        port = 53;                  # **Crucial: Binds to the standard DNS port**
        upstream_dns = [
          "9.9.9.9:53"
          "127.0.0.1:51"
          "[::1]:51"
        ];
        bootstrap_dns = [
          "9.9.9.9:53"
          "127.0.0.1:51"
          "[::1]:51"
        ];
        dnssec_enabled = true;
      };
      filtering = {
        protection_enabled = true;
        filtering_enabled = true;
        whitelist_enabled = true;

        # Service and host names for LAN clients (AdGuard is their resolver).
        # The module merges these into the state file at every start and the
        # Nix list wins, so this is the place to add records — a rewrite
        # added only in the UI's Filters -> DNS rewrites page is replaced.
        rewrites = [
          { domain = "paperless.home"; answer = "10.0.0.61"; enabled = true; }
          { domain = "jellyfin.home"; answer = "10.0.0.10"; enabled = true; }
          { domain = "homeassistant.home"; answer = "10.0.0.10"; enabled = true; }
          { domain = "ha.home"; answer = "10.0.0.10"; enabled = true; }
          { domain = "adguard.home"; answer = "10.0.0.10"; enabled = true; }
          { domain = "envy.home"; answer = "10.0.0.10"; enabled = true; }
          { domain = "envy17.home"; answer = "10.0.0.12"; enabled = true; }
          { domain = "lenovo.home"; answer = "10.0.0.61"; enabled = true; }
          { domain = "rpi4-a.home"; answer = "10.0.0.11"; enabled = true; }
          # LAN clients reach hermes through envy17's local Caddy proxy, which
          # forwards to the tailscale0-only backend. Tailnet clients keep the
          # direct ts.net/IP path.
          { domain = "hermes.home"; answer = "10.0.0.12"; enabled = true; }
        ];

        parental_enabled = false;  # Parental control-based DNS requests filtering.
        safe_search = {
          enabled = true;  # Enforcing "Safe search" option for search engines, when possible.
        };
        blocked_services = {
          ids = [
            "kik"
            "betway"
            "vk"
          ];
        };
      };
      tls = {
        enabled = false;
      };
      # The following notation uses map
      # to not have to manually create {enabled = true; url = "";} for every filter
      # This is, however, fully optional
      filters = map(url: { enabled = true; url = url; }) [
        "https://adguardteam.github.io/HostlistsRegistry/assets/filter_9.txt"  # The Big List of Hacked Malware Web Sites
        "https://adguardteam.github.io/HostlistsRegistry/assets/filter_11.txt" # malicious url blocklist
        "https://adguardteam.github.io/HostlistsRegistry/assets/filter_1.txt"  # AdGuard DNS filter
        "https://adguardteam.github.io/HostlistsRegistry/assets/filter_30.txt" # Phishing URL Blocklist (PhishTank and OpenPhish)
        "https://adguardteam.github.io/HostlistsRegistry/assets/filter_50.txt" # uBlock₀ filters – Badware risks
        "https://adguardteam.github.io/HostlistsRegistry/assets/filter_29.txt" # CHN: AdRules DNS List
        "https://adguardteam.github.io/HostlistsRegistry/assets/filter_24.txt" # 1Hosts (Lite)
        "https://adguardteam.github.io/HostlistsRegistry/assets/filter_53.txt" # AWAvenue Ads Rule
        "https://adguardteam.github.io/HostlistsRegistry/assets/filter_59.txt" # AdGuard DNS Popup Hosts filter
        "https://adguardteam.github.io/HostlistsRegistry/assets/filter_5.txt"  # OISD Blocklist Small
        "https://adguardteam.github.io/HostlistsRegistry/assets/filter_48.txt" # HaGeZi's Pro Blocklist
        "https://adguardteam.github.io/HostlistsRegistry/assets/filter_4.txt"  # Dan Pollock's List
        "https://adguardteam.github.io/HostlistsRegistry/assets/filter_47.txt" # HaGeZi's Gambling Blocklist
        "https://adguardteam.github.io/HostlistsRegistry/assets/filter_57.txt" # ShadowWhisperer's Dating List
        "https://adguardteam.github.io/HostlistsRegistry/assets/filter_46.txt" # HaGeZi's Anti-Piracy Blocklist
        "https://adguardteam.github.io/HostlistsRegistry/assets/filter_18.txt" # Phishing Army
        "https://adguardteam.github.io/HostlistsRegistry/assets/filter_63.txt" # HaGeZi's Windows/Office Tracker Blocklist
        "https://adguardteam.github.io/HostlistsRegistry/assets/filter_62.txt" # Ukrainian Security Filter
        "https://adguardteam.github.io/HostlistsRegistry/assets/filter_7.txt"  # Perflyst and Dandelion Sprout's Smart-TV Blocklist
        "https://adguardteam.github.io/HostlistsRegistry/assets/filter_6.txr"  # Dandelion Sprout's Game Console Adblock List
        "https://adguardteam.github.io/HostlistsRegistry/assets/filter_61.txt" # HaGeZi's Samsung Tracker Blocklist
      ];
      whitelist_filters = [
      {
        enabled = true;
        name = "papanito's Allowlist";
        url = "https://gitlab.com/papanito/adguard-filters/-/raw/main/allowlist.txt";
      }
      ];
    };
    # Ensure the firewall is open (see next step)
    openFirewall = true;
  };
}
