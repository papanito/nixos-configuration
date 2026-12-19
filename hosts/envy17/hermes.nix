{
  inputs,
  pkgs,
  lib,
  config,
  sops-nix,
  ...
}:
{
  imports = [
    inputs.hermes-agent.nixosModules.default # Import the NixOS module directly from the flake
  ];

  # Allow the nixos user to run hermes CLI commands against the service state
  users.users.nixos.extraGroups = [ "hermes" ];

  # SOPS secret for API key
  sops.secrets."hermes_env" = {
    sopsFile = ./secrets.yaml;
  };
  # Session token authorizing the dashboard backend's REST API and
  # /api/ws connections (token-mode clients: mobile agent, Hermes Desktop).
  sops.secrets."hermes_dashboard_token" = {
    sopsFile = ./secrets.yaml;
    owner = "hermes";
    group = "hermes";
    mode = "0400";
  };
  # EnvironmentFile for the dashboard session signing secret
  # (HERMES_DASHBOARD_BASIC_AUTH_SECRET), read by systemd.
  sops.secrets."hermes_dashboard_secret" = {
    sopsFile = ./secrets.yaml;
    mode = "0400";
  };

  # Configuration for hermes-agent service.
  # No chat platform integration (Google Chat removed); the service runs
  # headless and is driven via the hermes CLI by users in the `hermes` group.
  services.hermes-agent = {
    enable = true;
    container.enable = false;
    # honcho was dropped upstream (no longer an optional-dependency group);
    # only groups defined in hermes-agent's pyproject.toml validate.
    extraDependencyGroups = [
      "messaging"
      "firecrawl"
    ];
    settings = {
      # Default stays OpenRouter; switch per session via /model.
      model.default = "openrouter/free";

      # Ollama Cloud (ollama.com) is a built-in provider (ollama-cloud); it
      # needs only OLLAMA_API_KEY in the hermes_env sops blob, which the
      # module's env merge ships to HERMES_HOME.

      # Nous Portal / Hermes Cloud via API key (no OAuth): the Portal
      # inference API is OpenAI-compatible with OpenRouter-style model ids.
      # NOTE: an API key bills Portal credits pay-as-you-go; plan-included
      # usage would require the OAuth login, which a headless host avoids.
      providers.nous-portal = {
        name = "Nous Portal";
        base_url = "https://inference-api.nousresearch.com/v1";
        key_env = "NOUS_PORTAL_API_KEY";
      };

      # The Ares mobile companion uses the MagicDNS name; the dashboard pins
      # the Host header to the bind address (GHSA-ppp5-vxwm-4cf7 rebinding
      # guard) and returns 400 for anything else. Declaring public_url
      # adds envy17.tail6fda3.ts.net to the trusted hosts + CORS origins;
      # the auth gate is already on (basic + session token).
      dashboard.public_url = "http://envy17.tail6fda3.ts.net:9119";

      # Dashboard browser login (stacks with the session-token provider):
      # scrypt hash only, password is not at rest in repo or state.
      dashboard.basic_auth = {
        username = "aedu";
        password_hash = "scrypt$16384$8$1$K2/OEVgQvPW8jhbX4rYE2w==$LTxFOdMXkjsgbgWBlLEmfSLwtk2dvGpk67tKSGMvavY=";
      };

      toolsets = [ "all" ];
      terminal = {
        backend = "local";
        timeout = 180;
      };
      display = {
        compact = false;
        personality = "kawaii";
      };
      memory = {
        memory_enabled = true;
        user_profile_enabled = true;
      };
    };

    # Paperless archive as MCP tools (mcp-server-paperless, stdio). uvx comes
    # from extraPackages and fetches the pinned release from PyPI on first
    # start. The interpreter is the Nix python: uv's downloaded standalone
    # CPython is a generic dynamically linked binary that this host cannot
    # execute (no nix-ld), so downloads stay off and UV_PYTHON points at the
    # store path. Read-only: the archive is the household record, so the
    # agent may search, read and download but not change or delete.
    # PAPERLESS_TOKEN is interpolated from the process env at connect time
    # (the hermes_env sops blob), so no secret reaches the Nix store.
    mcpServers.paperless = {
      # Absolute path on purpose: a bare `uvx` is replaced by Hermes's own
      # package-manager copy, which it downloads as a generic dynamically
      # linked binary this host cannot execute.
      command = "${pkgs.uv}/bin/uvx";
      args = [ "mcp-server-paperless==0.6.1" ];
      env = {
        PAPERLESS_URL = "http://10.0.0.61:58080";
        PAPERLESS_TOKEN = "\${PAPERLESS_TOKEN}";
        PAPERLESS_MCP_READ_ONLY = "true";
        UV_PYTHON_DOWNLOADS = "never";
        UV_PYTHON = "${pkgs.python314}/bin/python3.14";
      };
      timeout = 120;
    };
    extraPackages = [
      pkgs.uv
      pkgs.python314
    ];

    # Home Assistant (envy, 10.0.0.10): official plugin from the catalog repo
    # shipped as a directory plugin. The platform adapter stays off — its
    # events are state changes, and forwarding them would wake the model on
    # every light toggle. The four ha_* tools only need HASS_TOKEN, which the
    # plugin reads from the env like the paperless token. Enabling the
    # platform later requires watch_domains/watch_entities filters; without
    # them the adapter drops every event.
    extraPlugins = [
      (pkgs.runCommand "hermes-plugin-homeassistant" { } ''
        mkdir -p $out
        cp -r ${pkgs.fetchFromGitHub {
          owner = "NousResearch";
          repo = "hermes-official-plugins";
          rev = "104633dfa7e0f3a8e9fe20462ddc7dd3f16c0060";
          hash = "sha256-WxZpnCg/JB0vYRdTt9ApMKxvHQ6d4g6FyDLwe2CIXk8=";
        }}/homeassistant/. $out/
      '')
    ];
    # aiohttp is already in the hermes python env (messaging group), no
    # extraPythonPackages needed.

    settings.platforms.homeassistant = {
      enabled = false;
      extra.url = "http://10.0.0.10:8123";
    };

    environment = {
      OPENAI_API_BASE = "https://openrouter.ai/api/v1";
      HERMES_LOG_LEVEL = "DEBUG";
      HASS_URL = "http://10.0.0.10:8123";
    };

    environmentFiles = [
      config.sops.secrets.hermes_env.path
      config.sops.secrets."hermes_dashboard_secret".path
    ];
    addToSystemPackages = true;

    # Web dashboard backend (hermes-agent module term: `serve`+UI). Runs as a
    # separate hermes-backend.service sharing HERMES_HOME with the gateway.
    # Bound to the tailscale0 interface address so the dashboard is reachable
    # ONLY via the tailnet: http://100.77.170.127:9119 (MagicDNS is off; use
    # the IP — the backend pins the Host header to what it binds).
    # Non-loopback bind enables the dashboard auth gate; credentials are set
    # in the browser on first visit.
    backend = {
      mode = "dashboard";
      waitFor = "interface";
      interfaceName = "tailscale0";
      # Auth gate for the non-loopback bind: the bundled session-token
      # provider reads this sops file at each start and authorizes bearer
      # REST + /api/ws?token= connections.
      sessionTokenFile = config.sops.secrets."hermes_dashboard_token".path;
    };
  };

  # Group-writable HERMES_HOME is rejected by hermes-agent's gateway control
  # socket discovery whenever the group has another member (nixos is in
  # `hermes` for CLI/log access): the backend then cannot reach the gateway
  # owner and Ares connects but every session write fails. Keep the group
  # read-only (0750); nixos keeps read access, not write.
  #
  # tmpfiles alone does NOT hold this: the module's own `hermes-agent-setup`
  # activation script runs `install -d -m 2770` / `chmod 2770` on both
  # directories at every switch ("group access by hostUsers"), so the
  # 2026-12-19 10:43 activation left them 2770 and Ares stopped working again.
  # The activation script below runs after that one and is the authority; the
  # tmpfiles rules stay for the boot-time case.
  systemd.tmpfiles.rules = [
    "d /var/lib/hermes 0750 hermes hermes -"
    "d /var/lib/hermes/.hermes 0750 hermes hermes -"
    "z /var/lib/hermes 0750 hermes hermes -"
    "z /var/lib/hermes/.hermes 0750 hermes hermes -"
    "z /var/lib/hermes/.hermes/.hermes_history 0640 hermes hermes -"
  ];

  system.activationScripts.hermes-home-group-read-only = lib.stringAfter
    [ "hermes-agent-setup" ]
    ''
      chmod 0750 /var/lib/hermes /var/lib/hermes/.hermes
    '';
}
