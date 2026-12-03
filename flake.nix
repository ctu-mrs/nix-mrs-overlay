{
  inputs = {
    nix-ros-overlay.url = "github:lopsided98/nix-ros-overlay/master";
    nixpkgs.follows = "nix-ros-overlay/nixpkgs";
  };

  outputs = inputs:
    let
      supportedSystems = [
        "x86_64-linux"    # Standard PCs / Servers
        "aarch64-linux"   # Nvidia Jetsons / Raspberry Pi
      ];

      # Load the dynamic overlay once (it is architecture-agnostic)
      mrsOverlay = import ./overlay.nix;

    in {
      # Expose the overlay for others to consume
      overlays.default = mrsOverlay;

      # 1. Iterate over every system to generate specific PACKAGES
      packages = inputs.nixpkgs.lib.genAttrs supportedSystems (system:
        let
          # Instantiate nixpkgs for THIS specific system
          pkgs = import inputs.nixpkgs {
            inherit system;

            overlays = [
              inputs.nix-ros-overlay.overlays.default
              mrsOverlay
            ];
          };

          # One variant = the package set from one deps file (see overlay.nix)
          mkVariant = depsFile: pkgSet:
            let
              rawDepsMap = builtins.fromJSON (builtins.readFile depsFile);
              depsKeys = builtins.attrNames (builtins.removeAttrs rawDepsMap [ "_comment" ]);
            in
              # Safely pluck ONLY specific packages from the protected namespace
              pkgs.lib.genAttrs depsKeys (name: pkgSet.${name});

          stablePackages = mkVariant ./deps-stable.json pkgs.mrsCustomPkgsStable;
          unstablePackages = mkVariant ./deps-unstable.json pkgs.mrsCustomPkgsUnstable;

          # Create the bundle derivation for this system
          mkBundle = suffix: packages: pkgs.symlinkJoin {
            name = "mrs-nix-overlay${suffix}-${system}";
            paths = builtins.attrValues packages;
          };

        in {
          # Tell Nix what to do when someone just types `nix build`
          default = mkBundle "" stablePackages;

          # Keep `all` / `all-unstable` as explicit targets for CI or scripts
          all = mkBundle "" stablePackages;
          all-unstable = mkBundle "-unstable" unstablePackages;

        }
        # Individual packages: stable as `<pkg>`, unstable as `<pkg>-unstable`
        // stablePackages
        // pkgs.lib.mapAttrs' (name: pkg: pkgs.lib.nameValuePair "${name}-unstable" pkg) unstablePackages
      );

      # 2. Iterate over every system to generate specific DEV SHELLS
      devShells = inputs.nixpkgs.lib.genAttrs supportedSystems (system:
        let
          pkgs = import inputs.nixpkgs {
            inherit system;

            overlays = [
              inputs.nix-ros-overlay.overlays.default
              mrsOverlay
            ];
          };
        in {
          # This links your cross-platform flake back to your devenv.nix
          default = import ./devenv.nix { inherit pkgs system inputs; };
        }
      );
    };

    nixConfig = {
      extra-substituters = [
        "https://ros.cachix.org"
        "https://ctu-mrs.cachix.org"
        # nix-ros-overlay master builds (run by its maintainer at CIIRC CTU)
        "https://attic.iid.ciirc.cvut.cz/ros"
      ];

      extra-trusted-public-keys = [
        "ros.cachix.org-1:dSyZxI8geDCJrwgvjRqjWSbgEX/PuEf747CSPe9HnHM="
        "ctu-mrs.cachix.org-1:dnw2ixFgGHfTb4bE1MWQTetAUJe9zqKUOBlrTjDuDMI="
        "ros:JR95vUYsShSqfA1VTYoFt1Nz6uXasm5QrcOsGry9f6Q="
      ];
    };
}
