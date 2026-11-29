{
  nixConfig = {
    extra-substituters = [
      "https://nix-community.cachix.org"
      "https://nixos-raspberrypi.cachix.org"
      "https://wyssmann-homelab.cachix.org"
    ];
    extra-trusted-public-keys = [
      "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
      "nixos-raspberrypi.cachix.org-1:4iMO9LXa8BqhU+Rpg6LQKiGa2lsNh/j2oiYLNOQ5sPI="
      "wyssmann-homelab.cachix.org-1:EPvdyLW5lbcqAxYQye58k/7KY1zX8dBIq9PgkaGwhJk="
    ];
    extra-platforms = [ "aarch64-linux" "armv7l-linux" ];
    builders-use-substitutes = true;
  };

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixos-unstable";
    disko.url = "github:nix-community/disko";
    terranix.url = "github:terranix/terranix";
    dms = {
      url = "github:AvengeMedia/DankMaterialShell/stable";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # The nixos-raspberrypi binary cache is built against the nixpkgs rev in
    # that flake's own flake.lock and carries ONLY the current default
    # kernel version — keep this rev equal to that lock's nixpkgs and bump
    # both pins together whenever the RPi input is refreshed.
    # nixos-raspberrypi 7920be4944… locks nixpkgs 3457b69ac4ab…
    nixpkgs-rpi.url = "github:NixOS/nixpkgs/3457b69ac4aba6d9ea9a743370af160fb502db29";

    nixos-raspberrypi = {
      # Pin the flake rev so `nix flake update` cannot move the kernel away
      # from the version the binary cache serves. Bump this rev and
      # nixpkgs-rpi together when refreshing the RPi input.
      url = "github:nvmd/nixos-raspberrypi/7920be4944456464b22fb8ce6c387a346b3047e5";
      inputs.nixpkgs.follows = "nixpkgs-rpi";
    };

    hermes-agent = {
      url = "github:NousResearch/hermes-agent";
      # Pin nixpkgs to the rev hermes-agent's own flake.lock commits
      # (nixos-unstable@02c087f3). Resolving the moving nixos-unstable
      # branch instead produced a Nov-13 tip that cannot build the hermes
      # closure from source: fetch-pnpm-deps calls pnpm.override on the
      # pm-pinned pnpm attrset (eval failure), and patchelf's
      # executable-header-load-overlap security patch does not apply to
      # the 0.15.2 tarball (4/6 hunks fail).
      # Do NOT simply set follows to the fleet nixpkgs either: the same
      # fetch-pnpm-deps branch breaks eval there too.
      inputs.nixpkgs.url = "github:NixOS/nixpkgs/02c087f3fe673c9e317f206a627cb6b910336dbe";
    };

    # Boot animation: live systemd job tree on the console. Only imported for
    # non-RPi hosts; the RPi profile keeps its own kernel/console setup.
    bootvine = {
      url = "git+https://codeberg.org/wvhulle/bootvine";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    home-manager = {
      url = "github:nix-community/home-manager/release-26.05";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Add the generator input
    nixos-generators = {
      url = "github:nix-community/nixos-generators";
      inputs.nixpkgs.follows = "nixpkgs"; # Forces generator to reuse YOUR nixpkgs version
    };

    # Fan/EC control for TUXEDO Uniwill boards via /dev/tuxedo_io (clawfinger only).
    # Pinned to the rev that carries the model-gating registry: the daemon refuses
    # fan writes on a board it does not know, so this rev and the registry patch in
    # hosts/clawfinger/tuxedo-control must move together.
    tuxedo-control = {
      url = "github:AndrewDemsDS/tuxedo-control/52ccd3ee1b187b42343135aa6aceedb977329f0b";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { self, nixpkgs, nixpkgs-unstable, disko, sops-nix, nixos-raspberrypi, nixos-generators, terranix, ... }@inputs:
    let
      supportedSystems = [ "x86_64-linux" "aarch64-linux" ];
      forAllSystems = nixpkgs.lib.genAttrs supportedSystems;
      pkgs-unstable = nixpkgs-unstable.legacyPackages."x86_64-linux";
      nixosVersion = "26.05";

      # Instantiate pkgs for use in CLI (nix build .#hello)
      nixpkgsFor = forAllSystems (system: import nixpkgs {
        inherit system;
        # yt-dlp defaults to deno as its JavaScript runtime, and deno pulls rusty-v8, which
        # fails to build from source (gn assertion) and has no substitute at the current
        # channel head — it takes parabolic and mpv-with-scripts down with it. nodejs is a
        # supported runtime and is cached. Global so every consumer picks it up; drop it
        # once deno substitutes again at the pinned channel.
        overlays = [
          (final: prev: {
            yt-dlp = prev.yt-dlp.override { jsRuntime = prev.nodejs; };
          })
        ];
        config = {
          allowUnfree = true;
          permittedInsecurePackages = [
            "electron-39.8.10"
            # glances hard-depends on python-jose, which the current nixpkgs
            # flags with CVE-2026-120459. Pinned to unblock the toplevel build
            # (glances is a system monitor in profiles/pc/default.nix); drop
            # glances or bump the name when nixpkgs fixes/renames it.
            "python3.13-python-jose-3.5.0"
            # collabora-desktop (profiles/pc/office.nix) is built against
            # libreoffice 25.04.9.2, which nixpkgs flags (CVE-2026-104692,
            # 26.2 EOL note). The 2026-11-21 CI flake-lock update surfaced
            # it; permit until collabora-desktop moves to a non-flagged
            # libreoffice in nixpkgs.
            "libreoffice-25.04.9.2-2"
          ];
        };
      });

      # --- HOST DECLARATIONS ---
      # Deployment-neutral metadata only: `type` picks the module set
      # (pc/server/rpi), `targetIP`/`interface` feed
      # common/networking/static-ip.nix (hosts without a targetIP stay on
      # DHCP). Remote deploys are NOT wired here — panix (panix.yml) deploys
      # the plain installables `nixosConfigurations.<name>`; clawfinger is
      # rebuilt locally with nixos-rebuild.
      hosts = {
        clawfinger = { type = "pc"; };
        envy = { type = "server"; targetIP = "10.0.0.10"; interface = "enp0s20f0u5"; prefixLength = 16; };
        envy17 = { type = "server"; targetIP = "10.0.0.12"; interface = "enp2s0f1"; prefixLength = 16; };
        lenovo = { type = "server"; targetIP = "10.0.0.61"; interface = "enp1s0"; prefixLength = 24; };
        rpi4-a = { type = "rpi"; system = "aarch64-linux"; targetIP = "10.0.0.11"; interface = "end0"; prefixLength = 24; };
      };

      # --- HOST FACTORY ---
      mkHost = name: meta:
        let
          system = meta.system or "x86_64-linux";
          rpiVersion = meta.rpiVersion or "4";
          isRpi = meta.type == "rpi";
          lib = nixpkgs.lib;

          # Define modules common to all, but keep RPi-specific
          # declarations out of the global scope.
          moduleList = [
            ./hosts/${name}
            ./common
            ./modules
            sops-nix.nixosModules.sops
            disko.nixosModules.disko
            # bootvine needs a systemd initrd and a virtual terminal; keep it
            # off the RPi hosts, which boot through the RPi-specific shim.
            (lib.optionalAttrs (!isRpi) {
              imports = [
                ./common/bootvine.nix
                inputs.bootvine.nixosModules.default
              ];
            })
            inputs.home-manager.nixosModules.home-manager
            # Set the target platform via the modern option. The legacy `system`
            # arg passed to nixosSystem below is renamed to
            # stdenv.hostPlatform.system and warns on every eval.
            { nixpkgs.hostPlatform = system; }
            ({ ... }: {
              imports =
                lib.optionals (meta.type == "pc") [
                    ./profiles/pc
                    inputs.dms.nixosModules.dank-material-shell
                  ]
                ++ lib.optionals (meta.type == "server") [
                    ./profiles/servers
                  ]
                ++ lib.optionals (meta.type == "cloud") [
                    (nixpkgs + "/nixos/modules/profiles/qemu-guest.nix")
                  ]
                ++ lib.optionals isRpi [
                  rpiShim
                ];
            })
          ];

          # RPi-Specific Shim Module
          # This only exists during RPi evaluation to prevent the 'rename.nix' conflict.
          rpiShim = { lib, ... }: {
            disabledModules = [
              "system/boot/loader/raspberrypi/raspberrypi.nix"
              "misc/rename.nix"
            ];
            imports =[
              nixos-raspberrypi.nixosModules."raspberry-pi-${toString rpiVersion}".base
              nixos-raspberrypi.nixosModules."raspberry-pi-${toString rpiVersion}".bluetooth
              ./profiles/rpi
              ./profiles/servers
            ];
          };

      specialArgs = {
            inherit self inputs name isRpi nixosVersion rpiVersion pkgs-unstable;
            type = meta.type;
            # Pass the host database to all modules
            hosts = self.hosts;
            home-manager = inputs.home-manager;
          }
          // lib.optionalAttrs isRpi {
            inherit nixos-raspberrypi;
          };
        in
          if isRpi then
            nixos-raspberrypi.lib.nixosSystem {
              # nixosSystem (not nixosInstaller) -- the installer variant adds
              # sd-image + raspberrypi-installer modules, which pull in the
              # image-builder closure (parted, dosfstools, etc). That's only
              # needed for the initial SD-card image, not regular deploys.
              inherit specialArgs;
              # Use the main nixpkgs for the RPi userland; this avoids the
              # broken nss-cacert 3.131.1 pulled in by the RPi package set.
              # The kernel packages still come from the pinned
              # nixos-raspberrypi input, which hits its binary cache.
              nixpkgs = nixpkgs;
              pkgs = nixpkgsFor.${system};
              modules = moduleList;
            }
          else
            nixpkgs.lib.nixosSystem {
              inherit specialArgs;
              pkgs = nixpkgsFor.${system};
              modules = moduleList;
            };

    in
    {
      # Host metadata (type, static-IP config); see the comment above.
      inherit hosts;

      # Plain NixOS configurations. Deployment tooling (panix) consumes these
      # installables directly — no hive/agent wiring lives in this flake.
      nixosConfigurations = builtins.mapAttrs mkHost self.hosts;

      # --- TERRANIX INJECTION ---
      # This generates the terraform JSON configuration
      packages = forAllSystems (system: {
        hcloud-infra = terranix.lib.terranixConfiguration {
          inherit system;
          modules = [ ./infra/hcloud.nix ]; # Path to your Hetzner resources
        };
        custom-iso = nixos-generators.nixosGenerate {
          inherit system;
          specialArgs = { inherit self nixosVersion; };
          format = "iso";
          modules = [
            sops-nix.nixosModules.sops
            inputs.home-manager.nixosModules.home-manager
            ./profiles/servers/users
            ({ pkgs, lib, ... }: {
              system.stateVersion = nixosVersion;

              networking = {
                useDHCP = false;
                defaultGateway = "10.0.0.1";
                nameservers = [ "10.0.0.10" ];
                firewall.allowedTCPPorts = [ 22 ];
              };

              # --- FIX: RUNTIME INTERFACE DETECTION & IP ASSIGNMENT ---
              # This script runs ON THE LAPTOP right after the network card drivers load.
              systemd.services.iso-static-ip = {
                description = "Dynamically assign static IP to the physical Ethernet card";
                wantedBy = [ "network-pre.target" ];
                before = [ "network.target" ];
                serviceConfig = {
                  Type = "oneshot";
                  RemainAfterExit = true;
                };
                script = ''
                  # 1. Find the first physical ethernet interface name at boot runtime
                  IFACE=$(${pkgs.iproute2}/bin/ip -o link show | ${pkgs.gawk}/bin/awk -F': ' '$2 ~ /^e/ {print $2; exit}')

                  if [ -n "$IFACE" ]; then
                    echo "Found Ethernet interface: $IFACE. Assigning 10.0.0.250/24..."
                    ${pkgs.iproute2}/bin/ip addr add 10.0.0.250/24 dev "$IFACE"
                    ${pkgs.iproute2}/bin/ip link set dev "$IFACE" up
                    # --- FIX: Manually inject default route table parameters onto the interface ---
                    echo "Injecting default gateway routing rules through 10.0.0.1..."
                    ${pkgs.iproute2}/bin/ip route add default via 10.0.0.1 dev "$IFACE" proto static || true
                  else
                    echo "No physical Ethernet interface starting with 'e' was found."
                  fi
                '';
              };
              services.openssh.enable = true;

              # --- FIX: Break the mutableUsers lockdown for the live ISO session ---
              users.mutableUsers = lib.mkForce true;

              # Neutralize SOPS file runtime evaluation barriers for the ephemeral ISO run
              sops.secrets.default_password = {};
              sops.validateSopsFiles = false;

              # Force plain-text fallback credentials specifically on the physical notebook TTY console
              users.users.nixos = {
                hashedPasswordFile = lib.mkForce null;
                initialPassword = "nixos";
              };
              users.users.root = {
                hashedPasswordFile = lib.mkForce null;
                initialPassword = "nixos";
              };

              # Bypasses local sudo permission prompt blocks on the live environment console
              security.sudo.wheelNeedsPassword = lib.mkForce false;
            })
          ];
        };
      });

      devShells = forAllSystems (system: {
        default = import ./shells/default.nix {
          inherit system;
          nixpkgsFor = nixpkgsFor;
        };
      });
    };
}
