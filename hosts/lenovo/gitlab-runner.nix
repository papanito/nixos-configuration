{ config, pkgs, lib, ... }:

{
  sops = {
    secrets.gitlab_runner_token = {
      sopsFile = ../../profiles/servers/secrets.yaml;
      # GitLab runner runs as the "gitlab-runner" user
      #owner = "gitlab-runner";
      key = "gitlab_runner_token";
      owner = "gitlab-runner";
      # Ensure the file is NOT executable so the shell won't try to run it
      mode = "0400";
    };

    # Project runner (papanito/nixos-configuration, tag deploy-envy17) that
    # deploys envy17 from here: activating envy17 stops its own runner, so that
    # job must not run on envy17 (issue #3).
    secrets.gitlab_runner_deploy_token = {
      sopsFile = ./secrets.yaml;
      key = "gitlab_runner_deploy_token";
      owner = "gitlab-runner";
      mode = "0400";
    };

    templates."gitlab-runner-env".content = ''
      CI_SERVER_URL="https://gitlab.com";
      CI_SERVER_TOKEN="${config.sops.placeholder.gitlab_runner_token}"
    '';

    templates."gitlab-runner-deploy-env".content = ''
      CI_SERVER_URL="https://gitlab.com";
      CI_SERVER_TOKEN="${config.sops.placeholder.gitlab_runner_deploy_token}"
    '';
  };

  users.users.gitlab-runner = {
    isSystemUser = true;
    group = "gitlab-runner";
    description = "Service account for gitlab-runner";
    # Prevents interactive login
    shell = pkgs.shadow;
    # If the serv ftice needs a home directory for config/state
    createHome = true;

    home = "/var/lib/gitlab-runner";
  };
  users.groups.gitlab-runner = { };

  # Enable Docker (required for the Docker executor)
  virtualisation.docker.enable = true;

  # Shell jobs run through a login shell, so their PATH comes from the system
  # profile — not from the runner daemon's PATH (`extraPackages`). git, nix and
  # ssh must therefore be installed system-wide, as on envy17.
  environment.systemPackages = with pkgs; [
    curl
    git
    jq
    nix
    openssh
  ];

  # Configure the GitLab Runner service
  services.gitlab-runner = {
    enable = true;

    # local-builder (docker) plus the envy17 deploy runner (shell).
    settings.concurrent = 2;

    services = {
      # You can name this anything (e.g., "my-local-runner")
      local-builder = {
        # Get your token from GitLab: Settings > CI/CD > Runners > New project runner
        authenticationTokenConfigFile = config.sops.templates."gitlab-runner-env".path;

        executor = "docker";
        dockerImage = "golang:1.25-bookworm"; # Default image if not specified in YAML

        # Tags live on the runner record in GitLab; `tagList` is ignored
        # when an authentication token is used (the module warns about it).

        # Optional: speed up builds by allowing the runner to use host's CPU cores
        registrationFlags = [
          "--docker-network-mode=host"
        ];
        requestConcurrency = 2;

        # Fallback to local image cache if upstream registry throws 50x / rate limit
        dockerPullPolicy = "if-not-present";
      };

      deploy-envy17 = {
        authenticationTokenConfigFile = config.sops.templates."gitlab-runner-deploy-env".path;
        executor = "shell";
        requestConcurrency = 1;
      };
    };
  };

  # The flake's nixConfig and the pipeline's NIX_CONFIG set restricted options
  # (extra-platforms, accept-flake-config); without trust nix ignores them.
  nix.settings.trusted-users = lib.mkAfter [ "gitlab-runner" ];

}
