{ config, pkgs, ... }:

let
  # Numeric id of wyssmann/software-factory; the path form would need URL
  # encoding and breaks if the project is renamed.
  projectId = "89709185";

  wake = pkgs.writeShellScript "factory-wake" ''
    set -eu
    umask 077
    api="https://gitlab.com/api/v4/projects/${projectId}"

    # Tokens go into curl config files, not argv: the process list on a shared
    # host outlives the request.
    tmp=$(${pkgs.coreutils}/bin/mktemp -d)
    trap '${pkgs.coreutils}/bin/rm -rf "$tmp"' EXIT
    printf 'header = "PRIVATE-TOKEN: %s"\n' \
      "$(<"$CREDENTIALS_DIRECTORY/factory_pipelines_token")" > "$tmp/read"
    printf 'form = "token=%s"\nform = "ref=main"\n' \
      "$(<"$CREDENTIALS_DIRECTORY/factory_trigger_token")" > "$tmp/trigger"

    # One wake at a time: a wake that arrives while a run is in flight would
    # dispatch from a label snapshot the running phase is about to change. The
    # next tick picks up whatever changed. The read is best-effort — a broken
    # check must not stop the factory, so every failure falls through.
    pipelines=""
    if ! pipelines=$(${pkgs.curl}/bin/curl --config "$tmp/read" \
          --silent --show-error --fail \
          --connect-timeout 10 --max-time 20 \
          "$api/pipelines?ref=main&per_page=100"); then
      echo "factory-wake: cannot read pipeline state, triggering anyway" >&2
      pipelines=""
    fi
    active=0
    if [[ -n "$pipelines" ]]; then
      active=$(printf '%s' "$pipelines" | ${pkgs.jq}/bin/jq -r '
        [ .[] | select(.source != "push")
              | select(.status == "created" or .status == "waiting_for_resource"
                       or .status == "preparing" or .status == "pending"
                       or .status == "running") ] | length') || active=0
    fi
    if [[ "$active" -gt 0 ]]; then
      echo "factory-wake: $active pipeline(s) in flight, not triggering"
      exit 0
    fi

    # Exactly one POST. curl --retry would be wrong here: a retried POST that
    # already reached GitLab starts a second conductor run.
    ${pkgs.curl}/bin/curl --config "$tmp/trigger" \
      --silent --show-error --fail-with-body \
      --connect-timeout 10 --max-time 20 \
      "$api/trigger/pipeline"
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

  # Read-only PAT of factory-bot-wyssmann (Reporter on the project), scope
  # read_api: the wake needs to see whether a pipeline is already running.
  # Project access tokens are Premium on gitlab.com, so this is a user token.
  sops.secrets.factory_pipelines_token = {
    sopsFile = ./secrets.yaml;
    key = "factory_pipelines_token";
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
      LoadCredential = [
        "factory_trigger_token:${config.sops.secrets.factory_trigger_token.path}"
        "factory_pipelines_token:${config.sops.secrets.factory_pipelines_token.path}"
      ];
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

  # A phase job wakes the conductor itself when it hands over, so this timer is
  # a dead-man switch for what no job can see: an answer typed into GitLab, a
  # label set by hand, a phase that died after moving its label. Fifteen minutes
  # matches docs/operations.md in wyssmann/software-factory (ADR 0021).
  systemd.timers.factory-wake = {
    description = "Wake the software-factory conductor every fifteen minutes";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "5min";
      OnUnitActiveSec = "15min";
      AccuracySec = "30s";
    };
  };
}
