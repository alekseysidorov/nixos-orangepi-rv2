{
  description = "NixOS installer for Orange Pi RV2";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-26.11";
    flake-parts.url = "github:hercules-ci/flake-parts";

    nix-devtools = {
      url = "github:alekseysidorov/nix-devtools";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-parts.follows = "flake-parts";
      inputs.treefmt-nix.follows = "treefmt-nix";
    };
    treefmt-nix = {
      url = "github:numtide/treefmt-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  # Nix configuration is passed via CLI arguments
  # to avoid security and trust issues
  outputs =
    {
      self,
      flake-parts,
      ...
    }@inputs:
    let
      localOverlay = import ./pkgs;
    in
    flake-parts.lib.mkFlake { inherit inputs; } {
      # Declared systems that your flake supports. These will be enumerated in perSystem
      systems = [
        "aarch64-darwin"
        "aarch64-linux"
        "x86_64-linux"
        "riscv64-linux"
      ];
      imports = [
        inputs.treefmt-nix.flakeModule
        inputs.nix-devtools.flakeModule
      ];

      flake = {
        overlays.default = localOverlay;

        # The riscv64 toolchain priming set, visible to Hydra and
        # `nix-eval-jobs`. It is the same derivation the check builds, so
        # nothing is duplicated. It stays flat on purpose:
        # `recurseForDerivations` is a Boolean that `nix flake check` refuses
        # inside `hydraJobs`, and an unrecursed attrset would hide a nested
        # job from Hydra instead.
        hydraJobs = {
          inherit (self.checks.riscv64-linux) host overlay toolchain;
        };
      };

      perSystem =
        {
          config,
          lib,
          system,
          ...
        }:
        let
          pkgs = import inputs.nixpkgs {
            inherit system;
            overlays = [
              localOverlay
              inputs.nix-devtools.overlays.default
            ];
          };

        in
        {
          # Use the common overlay in all per-system modules.
          _module.args.pkgs = pkgs;

          # Expose build artifacts and project commands through `nix build` / `nix run`.
          packages = {
            sd-image-installer =
              (pkgs.pkgsCross.riscv64.nixos {
                imports = [
                  ./sd-image-installer.nix
                ];
              }).config.system.build.sdImage;

            flash-sd-image = pkgs.mkFlashCommand { sdImage = config.packages.sd-image-installer; };
          };

          # Share formatting rules between `nix fmt` and CI.
          treefmt = {
            projectRootFile = "flake.nix";
            programs = {
              nixfmt = {
                enable = true;
                package = pkgs.nixfmt-rs;
              };
              taplo.enable = true;
            };
          };

          # Only the roots that cost hours on a riscv64 host are listed: each one
          # drags a toolchain behind it, and a native deployment can substitute
          # them only when they were built for riscv64 natively. Everything else
          # in the closure costs minutes and is not worth priming on purpose.
          checks =
            let
              # The riscv64 package set: cross on other systems, native when the
              # flake is evaluated on riscv64 itself.
              riscv64 = pkgs.pkgsCross.riscv64;

              toolchain = {
                gcc = riscv64.gcc;
                gfortran = riscv64.gfortran;

                # Three LLVM toolchains; each clang wrapper carries its own LLVM.
                clang20 = riscv64.llvmPackages_20.clang;
                clang21 = riscv64.llvmPackages_21.clang;
                clang23 = riscv64.llvmPackages_23.clang;

                rustc = riscv64.rustc;
                nix = riscv64.nixVersions.nix_2_35;

                # nftables checks its ruleset in a userspace kernel, so every
                # riscv64 host builds LKL at activation time.
                lkl = riscv64.lkl;
              }
              # GHC >= 9.6 cannot be cross-compiled, so the Haskell stack joins
              # only when this evaluates natively on riscv64.
              // lib.optionalAttrs (system == "riscv64-linux") {
                ghc = riscv64.ghc;
                pandoc = riscv64.pandoc;
              };

              # Packages the router deployment pulls in, so a revision bump
              # surfaces here before it breaks that host. Site-local packages
              # (coredns-nftsync, domain-policy-lists) are not covered: they are
              # defined outside nixpkgs.
              host = {
                coreutils = riscv64.coreutils;
                iproute2 = riscv64.iproute2;
                nftables = riscv64.nftables;
                systemd = riscv64.systemd;
                jq = riscv64.jq;
                gnugrep = riscv64.gnugrep;
                gnused = riscv64.gnused;
                curl = riscv64.curl;
                python3 = riscv64.python3;
                nushell = riscv64.nushell;
                sing-box = riscv64.sing-box;
                amneziawg-tools = riscv64.amneziawg-tools;
                age-plugin-fido2-hmac = riscv64.age-plugin-fido2-hmac;
                ubootTools = riscv64.ubootTools;

                # Shells, editor and network tooling the router ships.
                fish = riscv64.fish;
                git = riscv64.git;
                vim-full = riscv64.vim-full;
                tmux = riscv64.tmux;
                wireguard-tools = riscv64.wireguard-tools;
                coredns = riscv64.coredns;
                caddy = riscv64.caddy;
                ssh-to-age = riscv64.ssh-to-age;
                rage = riscv64.rage;

                # Shell integration the host uses.
                direnv = riscv64.direnv;
                nix-direnv = riscv64.nix-direnv;

                # bcachefs-tools generates its bindings with rust-bindgen,
                # which pulls clang 21 and LLVM 21 into the closure.
                bcachefs-tools = riscv64.bcachefs-tools;

                # The kernel the router boots and the AmneziaWG module built
                # against it: a revision bump can break either, and the module
                # only builds when the kernel headers and config still match.
                kernel = riscv64.linuxPackages_latest.kernel;
                amneziawg = riscv64.linuxPackages_latest.amneziawg;
              }
              # eza generates its man pages with pandoc, which drags both GHC
              # builds and LLVM 20 behind it, so it only builds natively.
              // lib.optionalAttrs (system == "riscv64-linux") {
                eza = riscv64.eza;
              };

              # Every attribute this repository's overlay rewrites, discovered by
              # applying it to the riscv64 package set: a new override in
              # pkgs/default.nix lands here without touching this file. Values
              # that are not derivations (mkFlashCommand takes the image) are
              # filtered out, and a broken override surfaces in the check
              # instead of an image build.
              overlaid = lib.filterAttrs (_: value: lib.isDerivation value) (localOverlay riscv64 riscv64);
            in
            {
              toolchain = pkgs.linkFarm "riscv64-toolchain" (
                lib.mapAttrsToList (name: path: { inherit name path; }) toolchain
              );
              host = pkgs.linkFarm "riscv64-host" (lib.mapAttrsToList (name: path: { inherit name path; }) host);
              overlay = pkgs.linkFarm "riscv64-overlay" (
                lib.mapAttrsToList (name: path: { inherit name path; }) overlaid
              );
            };

          # Install explicitly with `nix run .#install-git-hooks`.
          gitHooks = {
            pre-commit = pkgs.writeNushellScript "pre-commit" ''
              print "⚡️ Running pre-commit checks..."
              nix build .#checks.${system}.treefmt -L
            '';
            pre-push = pkgs.writeNushellScript "pre-push" ''
              print "⚡️ Running pre-push checks..."
              nix flake check -L
            '';
          };
        };
    };
}
