{
  description = "Raspberry Pi Flake Drop-in Replacement with Custom Kernel and Packages";

  nixConfig = {
    extra-substituters = [
      "https://notabug.cachix.org"
    ];
    extra-trusted-substituters = [
      "https://notabug.cachix.org"
    ];
    extra-trusted-public-keys = [
      "notabug.cachix.org-1:iLePK0RgxY/axZfhjJQJw9VXLg2myZODqkSUUi4jEEE="
    ];
  };

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    nixos-raspberrypi = {
      url = "github:nvmd/nixos-raspberrypi";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    treefmt-nix = {
      url = "github:numtide/treefmt-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    cf = {
      url = "github:notabug-app/cf";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    void = {
      url = "github:notabug-app/void";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    firn = {
      url = "github:notabug-app/firn";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      nixos-raspberrypi,
      ...
    }@inputs:
    let
      systems = [
        "aarch64-linux"
        "x86_64-linux"
      ];
      forAllSystems = nixpkgs.lib.genAttrs systems;
      versions = builtins.fromJSON (builtins.readFile ./versions.json);
      customOverlay =
        final: prev:
        (import ./pkgs {
          inherit
            final
            prev
            inputs
            versions
            ;
        })
        // (
          if prev.stdenv.hostPlatform.system == "aarch64-linux" then
            (import ./linux.nix {
              inherit
                final
                prev
                inputs
                versions
                ;
            })
          else
            { }
        );
    in
    {
      overlays.default = customOverlay;

      devShells = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          completions = pkgs.callPackage ./devshells/completions.nix { };
        in
        {
          default = pkgs.mkShellNoCC {
            packages = [
              (pkgs.callPackage ./devshells/update-vaultwarden.nix { })
              (pkgs.callPackage ./devshells/update-helium.nix { })
              (pkgs.callPackage ./devshells/update-rustingstrata.nix { })
              (pkgs.callPackage ./devshells/update-kernel.nix { })
              (pkgs.callPackage ./devshells/update-flake.nix { })
              completions
            ];
            # Load the generated completions for interactive shells only;
            # non-interactive invocations (`nix develop --command ...`) skip
            # them. XDG_DATA_DIRS is exported unconditionally so that any
            # shell or subprocess started under this environment (fish, via
            # direnv activation, `nix develop --command fish`, ...) can find
            # the vendor completions automatically.
            shellHook = ''
              export UPDATE_COMPLETIONS_DIR="${completions}"
              export XDG_DATA_DIRS="${completions}/share:''${XDG_DATA_DIRS:-}"
              if [[ $- == *i* ]]; then
                if [ -n "''${BASH_VERSION:-}" ]; then
                  for comp_file in "$UPDATE_COMPLETIONS_DIR"/share/bash-completion/completions/*; do
                    [ -f "$comp_file" ] || continue
                    source "$comp_file"
                  done
                elif [ -n "''${FISH_VERSION:-}" ]; then
                  for comp_file in "$UPDATE_COMPLETIONS_DIR"/share/fish/vendor_completions.d/*; do
                    [ -f "$comp_file" ] || continue
                    source "$comp_file"
                  done
                fi
              fi
            '';
          };
        }
      );

      packages = forAllSystems (
        system:
        let
          pkgs = self.legacyPackages.${system};
        in
        {
          inherit (pkgs) firn;
        }
        // pkgs.lib.optionalAttrs (system == "x86_64-linux") {
          inherit (pkgs)
            helium
            rustingstrata
            ;
        }
        // pkgs.lib.optionalAttrs (system == "aarch64-linux") {
          inherit (pkgs)
            kernel-rpi4
            cpupower-rpi4
            kernel-rpi5
            cpupower-rpi5
            libraspberrypi
            raspberrypi-utils
            cf
            void
            vaultwarden
            vaultwarden-vault
            ;
        }
      );

      legacyPackages = forAllSystems (
        system:
        import nixpkgs {
          inherit system;
          overlays = [ customOverlay ];
          config.allowUnfree = true;
        }
      );

      nixosModules = {
        aarch64-linux =
          {
            pkgs,
            lib,
            config,
            ...
          }:
          let
            # variant has no default and is mandatory: leaving it unset fails
            # in nixos-raspberrypi's own bootloader option. The assertion
            # catches the cases that do evaluate, e.g. a Pi 3 variant.
            supportedVariants = [
              "4"
              "5"
            ];
          in
          {
            imports = [
              nixos-raspberrypi.nixosModules.default
              inputs.cf.nixosModules.default
              inputs.void.nixosModules.default
              inputs.firn.nixosModules.default
            ];

            nixpkgs.overlays = [
              nixos-raspberrypi.overlays.bootloader
              nixos-raspberrypi.overlays.vendor-kernel
              nixos-raspberrypi.overlays.vendor-firmware
              nixos-raspberrypi.overlays.kernel-and-firmware
              nixos-raspberrypi.overlays.vendor-pkgs
              # Applied last so custom definitions win any overlap with the
              # upstream Raspberry Pi overlays.
              customOverlay
            ];

            boot.kernelPackages = lib.mkMerge [
              (lib.mkIf (config.boot.loader.raspberry-pi.variant == "4") (lib.mkForce pkgs.linuxPackages_rpi4))
              (lib.mkIf (config.boot.loader.raspberry-pi.variant == "5") (lib.mkForce pkgs.linuxPackages_rpi5))
            ];

            assertions = [
              {
                assertion = builtins.elem config.boot.loader.raspberry-pi.variant supportedVariants;
                message = "Set boot.loader.raspberry-pi.variant to one of ${lib.concatStringsSep " or " supportedVariants} (Pi 4 or Pi 5); this flake only ships kernels for those.";
              }
            ];
          };

        # cf and void are Raspberry Pi only; their packages are not built for
        # x86_64, so this module imports firn alone.
        x86_64-linux =
          { ... }:
          {
            imports = [ inputs.firn.nixosModules.default ];
            nixpkgs.overlays = [ customOverlay ];
          };
      };

      formatter = forAllSystems (
        system:
        (inputs.treefmt-nix.lib.evalModule self.legacyPackages.${system} {
          projectRootFile = "flake.nix";
          programs.nixfmt.enable = true;
          programs.yamlfmt.enable = true;
        }).config.build.wrapper
      );
    };
}
