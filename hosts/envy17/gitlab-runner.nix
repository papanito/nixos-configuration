{ config, lib, pkgs, ... }:

{
  sops = {
    secrets.gitlab_runner_token = {
      sopsFile = ./secrets.yaml;
      # GitLab runner runs as the "gitlab-runner" user
      #owner = "gitlab-runner";
      key = "gitlab_runner_token";
      owner = "gitlab-runner";
      # Ensure the file is NOT executable so the shell won't try to run it
      mode = "0400";
    };

    # Authentication token for the project-scoped shell runner used by the
    # nixos-configuration pipeline (tag: nixos-deploy, untagged: false).
    # The token is created in GitLab under Settings > CI/CD > Runners and
    # stored in secrets.yaml as `gitlab_runner_nixos_token`.
    secrets.gitlab_runner_nixos_token = {
      sopsFile = ./secrets.yaml;
      key = "gitlab_runner_nixos_token";
    };

    # Authentication token for the existing local-builder runner.
    templates."gitlab-runner-env".content = ''
      CI_SERVER_URL="https://gitlab.com";
      CI_SERVER_TOKEN="${config.sops.placeholder.gitlab_runner_token}"
    '';

    # Authentication token for the nixos-configuration project runner.
    templates."gitlab-runner-nixos-env".content = ''
      CI_SERVER_URL="https://gitlab.com";
      CI_SERVER_TOKEN="${config.sops.placeholder.gitlab_runner_nixos_token}"
    '';

    # Authentication token for the homelab group runner (wyssmann/projects,
    # tag: homelab). Separate from the project runner tokens above so the
    # group registration can be rotated independently.
    secrets.gitlab_runner_group_token = {
      sopsFile = ./secrets.yaml;
      key = "gitlab_runner_group_token";
    };

    templates."gitlab-runner-group-env".content = ''
      CI_SERVER_URL="https://gitlab.com";
      CI_SERVER_TOKEN="${config.sops.placeholder.gitlab_runner_group_token}"
    '';

    # Authentication token for the sandboxed factory runner
    # (wyssmann/software-factory, tag: factory). Registered in GitLab as a
    # project runner, locked to that project.
    secrets.gitlab_runner_factory_token = {
      sopsFile = ./secrets.yaml;
      key = "gitlab_runner_factory_token";
    };

    templates."gitlab-runner-factory-env".content = ''
      CI_SERVER_URL="https://gitlab.com";
      CI_SERVER_TOKEN="${config.sops.placeholder.gitlab_runner_factory_token}"
    '';

    # Authentication token for the project runner serving papanito/ai-skills
    # (tag: homelab). Separate from local-builder and homelab-group so it can
    # be rotated independently.
    secrets.gitlab_runner_ai_skills_token = {
      sopsFile = ./secrets.yaml;
      key = "gitlab_runner_ai_skills_token";
    };

    templates."gitlab-runner-ai-skills-env".content = ''
      CI_SERVER_URL="https://gitlab.com";
      CI_SERVER_TOKEN="${config.sops.placeholder.gitlab_runner_ai_skills_token}"
    '';

    # Secret containing Docker Hub authentication details (optional, but prevents rate limits)
    secrets.docker_hub_auth = {
      sopsFile = ./secrets.yaml;
      key = "docker_hub_auth";
      owner = "gitlab-runner";
      group = "gitlab-runner";
    };
  };
  users.users.gitlab-runner = {
    isSystemUser = true;
    group = "gitlab-runner";
    description = "Service account for gitlab-runner";
    # Prevents interactive login
    shell = pkgs.shadow;
    # If the serv ftice needs a home directory for config/state
    createHome = true;

    extraGroups = [ "docker" ];
    home = "/var/lib/gitlab-runner";
  };
  users.groups.gitlab-runner = { };

  # Enable Docker (required for the Docker executor)
  virtualisation.docker.enable = true;

  environment.systemPackages = with pkgs; [
    buildkit # BuildKit for advanced Docker builds (DOCKER_BUILDKIT=1)
    docker-buildx # Docker CLI plugin for BuildKit (docker buildx)

    # The shell executor runs jobs through a login shell, which resets PATH
    # to /run/current-system/sw/bin. These must therefore be in the system
    # profile, not only in services.gitlab-runner.extraPackages.
    curl
    git
    jq
    nix
    openssh
  ];

  # The shell executor sets client-side Nix config (the flake's nixConfig
  # and NIX_CONFIG). Without trusted status, Nix ignores restricted settings
  # such as extra-platforms and prints "not a trusted user" warnings.
  nix.settings.trusted-users = lib.mkAfter [ "gitlab-runner" ];

  # rpi4-a is aarch64: the CI shell runner cross-builds its closure locally on
  # this x86_64 host, so binfmt/QEMU has to be available here.
  boot.binfmt.emulatedSystems = [ "aarch64-linux" "armv7l-linux" ];

  # The GitLab Runner service file changes on every nixpkgs bump (ExecStart
  # points into the new nixpkgs). Without this, deploying envy17 from a job
  # running on envy17 would stop/restart the runner underneath the job and
  # kill the pipeline mid-activation (seen 2026-11-17, pipeline #26: the
  # switch restarted the runner during the envy17 deploy, the job died as
  # runner_system_failure and envy17 was left half-activated with docker,
  # containerd, gitlab-runner and hermes-agent all stopped).
  #
  # reloadIfChanged must stay false: the nixpkgs gitlab-runner module sets
  # reloadIfChanged=true (re-render config via ExecReload), and the unit
  # renderer in nixos/lib/systemd-lib.nix emits X-ReloadIfChanged=true and
  # X-RestartIfChanged=false mutually exclusive (if/else), so the plain
  # restartIfChanged=false never reaches the unit file. With reload flag on,
  # switch-to-configuration takes the reload/restart path instead of the
  # skip path, and the runner gets touched during the deploy. mkForce wins
  # over the module's plain true; X-StopOnRemoval is unaffected.
  #
  # A unit change therefore requires a manual `systemctl restart gitlab-runner`
  # (or a reboot) to take effect.
  systemd.services.gitlab-runner = {
    reloadIfChanged = lib.mkForce false;
    restartIfChanged = false;
    stopIfChanged = false;
  };

  # The switch that deploys envy17 stops gitlab-runner under the job that runs
  # it, and systemd does not restart a unit it was told to stop, so Restart=
  # cannot help (issue #3). Put it back from a timer instead: touch
  # /run/gitlab-runner-hold to stop the watchdog from fighting a manual stop.
  systemd.services.gitlab-runner-recover = {
    description = "Start the GitLab Runner when it was left stopped";
    path = with pkgs; [ procps systemd ];
    serviceConfig.Type = "oneshot";
    script = ''
      if [ -e /run/gitlab-runner-hold ]; then
        echo "hold file present, not touching gitlab-runner"
        exit 0
      fi
      if systemctl is-active --quiet gitlab-runner.service; then
        exit 0
      fi
      if pgrep -f switch-to-configuration > /dev/null; then
        echo "activation in progress, leaving gitlab-runner alone"
        exit 0
      fi
      echo "gitlab-runner.service is not active, starting it"
      systemctl reset-failed gitlab-runner.service || true
      systemctl start gitlab-runner.service
    '';
  };

  systemd.timers.gitlab-runner-recover = {
    wantedBy = [ "timers.target" ];
    timerConfig.OnCalendar = "*-*-* *:0/2:00";
  };

  # Configure the GitLab Runner service
  services.gitlab-runner = {
    enable = true;

    # Five runner services: local-builder (1), nixos-deploy (2),
    # homelab-group (1), factory (1) and ai-skills (1). Keep the global limit
    # at their sum so no runner starves on long-polling.
    settings.concurrent = 6;

    # Packages placed on the PATH of shell-executor jobs. The module already
    # provides bash/coreutils; Nix, Git and SSH are needed by the
    # nixos-configuration pipeline. The deploy tool (panix) is not packaged
    # here — jobs run it through `nix run github:mihakrumpestar/panix/e1988d5`
    # (pinned by the PANIX variable in .gitlab-ci.yml).
    extraPackages = with pkgs; [
      curl
      git
      nix
      openssh
    ];

    services = {
      # You can name this anything (e.g., "my-local-runner")
      local-builder = {
        # Get your token from GitLab: Settings > CI/CD > Runners > New project runner
        #authenticationTokenConfigFile = "${config.sops.secrets.gitlab_runner_token.path}";
        #registrationConfigFile = config.sops.templates."gitlab-runner-env".path;
        authenticationTokenConfigFile = config.sops.templates."gitlab-runner-env".path;

        executor = "docker";
        dockerImage = "golang:1.25-bookworm"; # Default image if not specified in YAML

        # Tags are configured in GitLab when the runner is created; tagList
        # with an authentication token has no effect and only warns.

        # Optional: speed up builds by allowing the runner to use host's CPU cores
        registrationFlags = [
          "--docker-network-mode=host"
        ];
        # Keep docker jobs from consuming both runner slots.
        requestConcurrency = 1;

        # 1. Fallback to local image cache if upstream registry throws 50x / rate limit
        dockerPullPolicy = "if-not-present";
        # Bind host Docker socket into the CI job containers
        dockerVolumes = [
          "/var/run/docker.sock:/var/run/docker.sock"
        ];

        # Override DOCKER_HOST to prevent jobs from trying to tcp://docker:2375
        environmentVariables = {
          DOCKER_HOST = "unix:///var/run/docker.sock";
        };
      };

      # Shell executor for the nixos-configuration flake update + Panix
      # deploy pipeline. Runs directly on this host, so it shares the local
      # Nix store (incremental builds, no per-job closure downloads) and can
      # reach the other homelab hosts over SSH.
      nixos-deploy = {
        authenticationTokenConfigFile = config.sops.templates."gitlab-runner-nixos-env".path;
        executor = "shell";
        # Allow build:x86 and build:rpi4 to run in parallel.
        requestConcurrency = 2;
      };

      # Group runner for wyssmann/projects (tag: homelab in GitLab). Serves
      # agentdotconf, eventgenie and the other group projects. Docker
      # executor so jobs can use their own image; tags come from the runner
      # record in GitLab, not from this file.
      homelab-group = {
        authenticationTokenConfigFile = config.sops.templates."gitlab-runner-group-env".path;
        executor = "docker";
        dockerImage = "golang:1.26-bookworm";
        requestConcurrency = 1;
        dockerPullPolicy = "if-not-present";
        dockerVolumes = [
          "/var/run/docker.sock:/var/run/docker.sock"
        ];
        environmentVariables = {
          DOCKER_HOST = "unix:///var/run/docker.sock";
        };
        registrationFlags = [
          "--docker-network-mode=host"
        ];
      };

      # Project runner for papanito/ai-skills (tag: homelab). Docker executor
      # so the skills audit runs in node:22-bookworm; host networking reaches
      # the npm registry without mounting the Docker socket.
      ai-skills = {
        authenticationTokenConfigFile = config.sops.templates."gitlab-runner-ai-skills-env".path;
        executor = "docker";
        dockerImage = "node:22-bookworm";
        requestConcurrency = 1;
        dockerPullPolicy = "if-not-present";
        registrationFlags = [
          "--docker-network-mode=host"
        ];
      };

      # Sandboxed runner for wyssmann/software-factory. No docker socket, no
      # host networking: jobs join the dedicated `factory` bridge and leave it
      # only through the SNI allowlist (factory-sandbox.nix). Tags live on the
      # GitLab runner record (factory), not here.
      factory = {
        authenticationTokenConfigFile = config.sops.templates."gitlab-runner-factory-env".path;
        executor = "docker";
        dockerImage = "registry.gitlab.com/wyssmann/software-factory/runner:latest";
        requestConcurrency = 1;
        dockerPullPolicy = "if-not-present";
        registrationFlags = [
          "--docker-network-mode=factory"
          "--docker-memory=6g"
          "--docker-memory-swap=6g"
          "--docker-memory-reservation=2g"
          "--docker-cpus=3"
        ];
      };
    };
  };

}
