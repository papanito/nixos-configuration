{ config, pkgs, ... }:

let
  # Numeric id of wyssmann/software-factory; the path form would need URL
  # encoding and breaks if the project is renamed.
  projectId = "89709185";

  wake = pkgs.writeShellScript "factory-wake" ''
    set -eu
    token=$(<"$CREDENTIALS_DIRECTORY/factory_trigger_token")
    # Exactly one POST per tick. curl --retry would be wrong here: a retried
    # POST that already reached GitLab starts a second conductor run, and two
    # overlapping runs both see an issue before its phase label is set.
    exec ${pkgs.curl}/bin/curl \
      --silent --show-error --fail-with-body \
      --connect-timeout 10 --max-time 20 \
      --form "token=$token" \
      --form "ref=main" \
      "https://gitlab.com/api/v4/projects/${projectId}/trigger/pipeline"
  '';
in
{
  # A pipeline trigger token, created in the software-factory project's
  # Settings > CI/CD > Pipeline trigger tokens. The conductor pipeline accepts
  # exactly this source (`$CI_PIPELINE_SOURCE == "trigger"`).
  sops.secrets.factory_trigger_token = {
    sopsFile = ./secrets.yaml;
    key = "factory_trigger_token";
    mode = "0400";
  };

  systemd.services.factory-wake = {
    description = "Wake the software-factory conductor through the pipeline trigger API";
    wants = [ "network-online.target" ];
    after = [ "network-online.target" "sops-install-secrets.service" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = wake;
      # Handed over by the manager, so the unit never needs read access to
      # /run/secrets.
      LoadCredential = "factory_trigger_token:${config.sops.secrets.factory_trigger_token.path}";
      TimeoutStartSec = "60s";

      DynamicUser = true;
      NoNewPrivileges = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
      PrivateDevices = true;
      ProtectKernelTunables = true;
      ProtectKernelModules = true;
      ProtectKernelLogs = true;
      ProtectControlGroups = true;
      ProtectClock = true;
      ProtectHostname = true;
      RestrictNamespaces = true;
      RestrictRealtime = true;
      RestrictSUIDSGID = true;
      LockPersonality = true;
      MemoryDenyWriteExecute = true;
      SystemCallFilter = [ "@system-service" ];
      CapabilityBoundingSet = [ "" ];
      # DNS resolves through nss-resolve over AF_UNIX.
      RestrictAddressFamilies = [ "AF_INET" "AF_INET6" "AF_UNIX" ];
    };
  };

  # The hand-off command triggers immediately; this timer only catches state
  # the human changed in GitLab (a triage answer, a manual label). Five minutes
  # matches docs/operations.md in wyssmann/software-factory.
  systemd.timers.factory-wake = {
    description = "Wake the software-factory conductor every five minutes";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "2min";
      OnUnitActiveSec = "5min";
      AccuracySec = "30s";
    };
  };
}
