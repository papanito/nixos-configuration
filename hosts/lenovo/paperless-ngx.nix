{ config, lib, pkgs, pkgs-unstable, ... }:

{
  users.users.paperless = {
    isSystemUser = true;
    group = "paperless";
    description = "Service account for non-privileged tasks";
    # Prevents interactive login
    shell = pkgs.shadow;
    # If the service needs a home directory for config/state
    createHome = true;
    home = "/var/lib/paperless";
  };

  # Corresponding group
  users.groups.paperless = {};
  users.users.nixos = {
    extraGroups = [
      "wheel"
      "networkmanager"
      "video"
      "paperless"
    ];
  };
  services.paperless = {
    enable = true;
    address = "0.0.0.0";
    port = 58080;
    consumptionDirIsPublic = true;
    user = "paperless";
    domain = "paperless.home";

    # paperless-ngx 3.x from nixpkgs-unstable for the native AI features
    # (PAPERLESS_AI_*, only available since v3.0). The 26.11 module drives this
    # package fine. Migrations to 3.x are one-way (must come from exactly
    # 2.20.15); every version bump of this package is a document-database
    # migration, so back up /var/lib/paperless/data before the deploy.
    #
    # Title suggestions are steered by a prompt patch. Upstream's
    # src/paperless_ai/prompts/classification.j2 asks only for "a short
    # descriptive title" and offers no setting for extra instructions
    # (PAPERLESS_AI_LLM_EXTRA_PARAMS only forwards decode params), so the
    # archive collected file-name-shaped titles ("cloudflare-invoice-…",
    # "PDF-Doc_22.10.2026", "2106716559_statement_…") that the RAG context then
    # fed back to the model. The patch adds the house rule
    # "<Dokumenttyp> <Kennung>". postPatch keeps it off src, so the cached
    # passthru.frontend build is reused; tests are skipped because only prompt
    # text changes.
    #
    # 0002 accepts null in the four *_ids arrays: the model sometimes reconciles
    # its own suggestions against the candidate list as [null, null], upstream
    # types them list[int], and pydantic then rejects the whole answer, which
    # views.py reports as a misleading 400 "Invalid AI configuration". The
    # consuming zip already skips ids that are not in the allowlist.
    package = pkgs-unstable.paperless-ngx.overrideAttrs (old: {
      doCheck = false;
      postPatch = (old.postPatch or "") + ''
        patch -p1 < ${./paperless-ai/0001-title-convention.patch}
        patch -p1 < ${./paperless-ai/0002-tolerant-candidate-ids.patch}
      '';
    });

    # Secrets for paperless come from the per-host sops file. paperless-ngx 3.x
    # hard-requires PAPERLESS_SECRET_KEY for EVERY entrypoint (web pre-start
    # migrations, celery beat, consumer). The 26.11 module loads this
    # environmentFile into every unit, so one key covers all of them; the
    # generated key file stays empty because the variable is already set.
    environmentFile = config.sops.templates."paperless-keys.env".path;

    settings = {
      PAPERLESS_OCR_LANGUAGE = "deu+eng";
      PAPERLESS_TIME_ZONE = "Europe/Zurich";
      # Clients reach paperless by LAN address, Tailscale MagicDNS name and
      # `domain`. The module sets PAPERLESS_URL from `domain`, and paperless
      # then derives ALLOWED_HOSTS from that hostname plus localhost only —
      # every other Host header is rejected with 400 (the mobile app's
      # lenovo.tail6fda3.ts.net:58080 was refused that way).
      PAPERLESS_ALLOWED_HOSTS = "10.0.0.61,100.74.28.115,lenovo.tail6fda3.ts.net,paperless.home";
      # Same access paths, for browser sessions posting through the Tailscale
      # name (the module only adds the PAPERLESS_URL origin).
      PAPERLESS_CSRF_TRUSTED_ORIGINS = "http://10.0.0.61:58080,http://lenovo.tail6fda3.ts.net:58080,https://paperless.home";
      PAPERLESS_CORS_ALLOWED_HOSTS = "https://paperless.home";
      # v3 deprecated single-brace placeholders; the admin UI now shows the
      # same warning. Only affects newly consumed documents.
      PAPERLESS_FILENAME_FORMAT = "{{ document_type }}/{{ correspondent }}/{{ created_year }}/{{ correspondent }}_{{ created_year }}{{ created_month }}{{ created_day }}_{{ title }}";
      PAPERLESS_CONSUMER_RECURSIVE =  true;
      PAPERLESS_CONSUMER_SUBDIRS_AS_TAGS = true;
      # UMASK 0027 allows the group to read/list, but keeps 'others' blocked.
      PAPERLESS_UMASK = "0027";

      # paperless-ngx 3.x dropped NLTK; the module no longer derives
      # PAPERLESS_NLTK_DIR from the package, and the setting keeps it off.
      PAPERLESS_ENABLE_NLTK = false;

      # --- Native AI (paperless-ngx 3.x), LLM at OpenRouter ---
      # openai-like backend → OpenAI-compatible API of OpenRouter, aggregating
      # free models from multiple providers. Free tier: 50 requests/day (rises to
      # 1,000 after $10 one-time credit, no credit card required for basic use).
      # Documents are sent to openrouter.ai during suggestions and chat.
      # The API key is injected via the sops template (environmentFile above).
      # Get a free key at: https://openrouter.ai/keys
      # Models ending in ":free" cost zero tokens; with free-model training
      # disabled in OpenRouter privacy settings, recursive/flint-v1.1:free is
      # used (passes the policy without hitting shared Google AI Studio 429s).
      PAPERLESS_AI_ENABLED = true;
      PAPERLESS_AI_LLM_BACKEND = "openai-like";
      PAPERLESS_AI_LLM_ENDPOINT = "https://openrouter.ai/api/v1";
      PAPERLESS_AI_LLM_MODEL = "recursive/flint-v1.1:free";
      PAPERLESS_AI_LLM_OUTPUT_LANGUAGE = "German";
      # Sampling off: at the default 0.1 the model occasionally emitted null
      # candidate IDs (see the 0002 patch on the package), and suggestion runs
      # should be reproducible for the same document.
      PAPERLESS_AI_LLM_EXTRA_PARAMS = ''{"temperature": 0}'';

      # Chat/RAG needs an embedding backend; OpenRouter's free tier is LLM-only
      # here, so embeddings run locally. Default MiniLM is English-focused;
      # the multilingual model matches the German archive.
      # First use downloads the model from huggingface.co into
      # /var/lib/paperless/.cache/huggingface.
      PAPERLESS_AI_LLM_EMBEDDING_BACKEND = "huggingface";
      PAPERLESS_AI_LLM_EMBEDDING_MODEL = "sentence-transformers/paraphrase-multilingual-MiniLM-L12-v2";
    };
  };
  systemd.services = {
    paperless-scheduler.after = ["var-lib-paperless.mount"];
    paperless-consumer.after = ["var-lib-paperless.mount"];
    paperless-web.after = ["var-lib-paperless.mount"];

    # TIKTOKEN_CACHE_DIR comes from the module: with PAPERLESS_AI_ENABLED it
    # points every unit at package.tiktokenCacheDir, so llama-index does not
    # fetch the tokenizer into the read-only store.
  } // lib.mkMerge [
    (lib.genAttrs
      [ "paperless-web" "paperless-scheduler" "paperless-task-queue" "paperless-consumer" "redis-paperless" ]
      # common/kernel.nix sets user.max_user_namespaces=0, so systemd cannot
      # create the namespace PrivateUsers=yes asks for: every unit dies at step
      # USER (status 217) and the deploy aborts with exit 4. Keep the namespaces
      # off and the rest of the unit hardening intact.
      (_: { serviceConfig.PrivateUsers = lib.mkForce false; }))

    # torch (the huggingface embedding backend) needs a writable-and-executable
    # mapping for its kernels. With MemoryDenyWriteExecute the mapping is
    # refused and llama-index surfaces it as "could not create a primitive",
    # so update_document_in_llm_index fails for every document.
    (lib.genAttrs
      [ "paperless-task-queue" "paperless-web" ]
      (_: { serviceConfig.MemoryDenyWriteExecute = lib.mkForce false; }))
  ];

  networking.firewall.allowedTCPPorts = [ 58080 ];

  # API key for the paperless AI features (OpenRouter, openai-like backend).
  # Per-host sops file (rule for hosts/lenovo/* in .sops.yaml, encrypted to
  # both admins + server_lenovo). Edit with: sops hosts/lenovo/secrets.yaml
  sops.secrets.paperless_ai_api_key = {
    sopsFile = ./secrets.yaml;
  };
  # paperless-ngx 3.x requires a real PAPERLESS_SECRET_KEY in every
  # entrypoint; keep web and celery/consumer on one value (mixed keys break
  # signed payloads between them).
  sops.secrets.paperless_secret_key = {
    sopsFile = ./secrets.yaml;
  };
  sops.templates."paperless-keys.env" = {
    content = ''
      PAPERLESS_AI_LLM_API_KEY=${config.sops.placeholder.paperless_ai_api_key}
      PAPERLESS_SECRET_KEY=${config.sops.placeholder.paperless_secret_key}
    '';
    owner = "paperless";
    group = "paperless";
    mode = "0400";
  };
  systemd.tmpfiles.rules = [
    # Type | Path | Mode | User | Group | Age | Argument
    "d /var/lib/paperless 0750 paperless paperless -"
    "d /var/lib/paperless/media/documents 0750 paperless paperless -"
    "Z /var/lib/paperless - paperless paperless -"
  ];
}
