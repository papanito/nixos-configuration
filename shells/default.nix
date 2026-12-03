{
  system,
  nixpkgsFor,
  ...
}: # Match the arguments passed from flake.nix

let
  pkgs = nixpkgsFor.${system};

  # sudo binary is absent on run0-only hosts; fall back automatically.
  elevDetect = ''
    if [ -z "''${ELEVATOR:-}" ]; then
      if command -v sudo >/dev/null 2>&1; then
        ELEVATOR=sudo
      else
        ELEVATOR=run0
      fi
    fi
  '';

  nixsync = pkgs.writeShellScriptBin "nixsync" ''
    set -eu
    ${elevDetect}
    # Resolve the config working dir (git root when run inside a checkout,
    # else the legacy path).
    if ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" && [ -n "$ROOT" ]; then
      SRC="$ROOT"
    else
      SRC="$HOME/Projects/papanito/nixos-configuration"
    fi
    DEST=/etc/nixos
    # sync config from working dir
    $ELEVATOR rsync -rv "$SRC/" --update --delete --exclude result "$DEST"
  '';

  # panix (github:mihakrumpestar/panix) replaces colmena for remote deploys.
  # nixpkgs does not package panix, so the devShell wraps a `nix run` pinned to
  # the same commit as .gitlab-ci.yml (variable `PANIX`) — bump both together.
  panix = pkgs.writeShellScriptBin "panix" ''
    exec ${pkgs.nix}/bin/nix run github:mihakrumpestar/panix/e1988d5 -- "$@"
  '';

  # Rebuild nixos with my config
  nixreb = pkgs.writeShellScriptBin "nixreb" ''
    set -u
    HOSTNAME=""
    UPGRADE=""
    IMPURE=""
    VERBOSE=""
    REMOTE=""
    SWITCH="switch"
    while getopts "uvish:r:" opt; do
      case $opt in
        u) UPGRADE="--upgrade" ;;
        i)
          IMPURE="--impure"
          export NIXPKGS_ALLOW_INSECURE=1
          ;;
        s) SWITCH="switch" ;;
        v) VERBOSE="--show-trace" ;;
        h) HOSTNAME=$OPTARG ;;
        r) REMOTE="--target-host $OPTARG" ;;
      esac
    done
    shift $((OPTIND - 1))
    ${elevDetect}
    nixsync
    # Source locale for us otherwise perl has issues
    if [ -f "$HOME/.env-us.locale" ]; then
      . "$HOME/.env-us.locale"
    fi

    # Build the target closure first (no activation). A requireFile source that
    # is not in the binary cache (e.g. displaylink's EULA-gated zip after a
    # version bump) fails there, and its log carries the upstream hint
    # `nix-prefetch-url --name <file> <url>`; import it and retry instead of
    # dying in the middle of the switch.
    prefetch_missing_sources() {
      _pairs="$(mktemp /tmp/nixreb-sources.XXXXXX)"
      grep -oE 'nix-prefetch-url +--name +[^[:space:]]+ +https?://[^[:space:]]+' "$1" \
        | sed -E 's/^nix-prefetch-url +--name +//' | sort -u > "$_pairs"
      if [ ! -s "$_pairs" ]; then
        rm -f "$_pairs"
        return 1
      fi
      _imported=0
      while read -r _file _url; do
        echo "nixreb: the closure needs a source that is not in the cache:"
        echo "          file: $_file"
        echo "          from: $_url"
        echo "        (fetching it means accepting the licence behind that URL)"
        printf '        Fetch it now? [y/N] '
        _answer=""
        read -r _answer </dev/tty || true
        case "$_answer" in
          y | Y | yes | YES) ;;
          *)
            echo "nixreb: skipped $_file"
            continue
            ;;
        esac
        if nix-prefetch-url --name "$_file" "$_url"; then
          _imported=1
        else
          echo "nixreb: download failed; fetch it in a browser, then run:" >&2
          echo "        nix-prefetch-url file://\$PWD/$_file" >&2
        fi
      done < "$_pairs"
      rm -f "$_pairs"
      [ "$_imported" = 1 ]
    }

    if [ -f /etc/nixos/flake.nix ]; then
      # Preflight against the working tree, not /etc/nixos: the rsynced copy is
      # root-owned, and a user-side flake eval of it dies on git's dubious
      # ownership check. The tracked content is identical, so the build lands
      # on the same store paths the switch will reuse.
      _src=""
      if _root="$(git rev-parse --show-toplevel 2>/dev/null)" && [ -n "$_root" ]; then
        _src="$_root"
      elif [ -f "$HOME/Projects/papanito/nixos-configuration/flake.nix" ]; then
        _src="$HOME/Projects/papanito/nixos-configuration"
      fi
      if [ -n "$_src" ]; then
        _log="$(mktemp /tmp/nixreb-build.XXXXXX)"
        _attr="$_src#nixosConfigurations.''${HOSTNAME:-$(hostname)}.config.system.build.toplevel"
        _tries=0
        while :; do
          if nix build --no-link "$_attr" $IMPURE $VERBOSE >"$_log" 2>&1; then
            break
          fi
          if [ "$_tries" -ge 2 ] || ! prefetch_missing_sources "$_log"; then
            echo "nixreb: the target configuration does not build:" >&2
            tail -n 40 "$_log" >&2
            echo "nixreb: full log kept at $_log" >&2
            exit 1
          fi
          _tries=$((_tries + 1))
          echo "nixreb: retrying the build with the imported source(s)"
        done
        rm -f "$_log"
      fi
      exec $ELEVATOR nixos-rebuild "$SWITCH" --flake "/etc/nixos#$HOSTNAME" $UPGRADE $REMOTE $IMPURE $VERBOSE
    else
      exec $ELEVATOR nixos-rebuild "$SWITCH" $UPGRADE $IMPURE $VERBOSE
    fi
  '';
in
pkgs.mkShell {
  # Tools available in the environment
  nativeBuildInputs = [
    nixreb
    nixsync
    panix
    pkgs.terraform
    pkgs.hcloud
    pkgs.zsh
    pkgs.terranix
  ];
  shellHook = ''
    echo "NixOS Cloud Expert Shell Loaded"
    # Interactive use drops into the user's zsh (zinit etc.); scripted use is
    # unaffected: `nix develop --command X` runs X directly without the hook.
    if [[ $- == *i* ]]; then
      exec zsh
    fi
    # bash-only fallbacks (surfaced only when the zsh handover is skipped)
    alias fu="nix flake update && git add flake.lock && git commit -m'Update flake'"
    alias deploy-hetzner='
      set -e
      export OUT_FILE=infra.tf.json
      echo "--- 1. Generating Infrastructure Code ---"
      nix build .#hcloud-infra --out-link $OUT_FILE

      echo "--- 2. Synchronizing Cloud State (TF Cloud) ---"
      terraform apply

      echo "--- 3. Deploying NixOS via Panix ---"
      nix run github:mihakrumpestar/panix/e1988d5 -- deploy -t x86,rpi4
    '
  '';
}
