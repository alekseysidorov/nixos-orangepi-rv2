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
          inherit (self.checks.riscv64-linux)
            base
            host
            long
            overlay
            toolchain
            ;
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
          riscv64 = pkgs.pkgsCross.riscv64;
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

            # Known failures on native riscv64, kept out of the green priming
            # checks so they stay usable while the packages are fixed one by one.
            # Move an entry back to its owning check once it builds.
            broken = pkgs.linkFarm "riscv64-broken" (
              lib.mapAttrsToList (name: path: { inherit name path; }) {
                # Stock checkPhase fails on riscv64: every js-native-api test
                # addon fails to build (upstream nixpkgs#374456, no stock fix on
                # this pin). Do not disable doCheck instead: that changes the drv
                # hash and breaks substitution for consumers.
                nodejs = riscv64.nodejs;
                # nixpkgs riscv64 postPatch expects the pre-rquickjs-sys-0.12.2
                # build.rs line and fails with --replace-fail; introduced by the
                # tree-sitter 0.26.11 -> 0.27.1 update (nixpkgs 681ab73d41df).
                tree-sitter = riscv64.tree-sitter;
              }
            );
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

          # Priming sets for native riscv64 deployments: `toolchain` and
          # `host` are the deployment's own roots, `long` the expensive generic
          # packages, and `base` the default-Debian tooling layer. Roots are
          # substitutable only when built for riscv64, so each set is worth
          # building once on a native host.
          checks =
            let
              isNativeBuild = riscv64.stdenv.buildPlatform == riscv64.stdenv.hostPlatform;

              toolchain = {
                gcc = riscv64.gcc;
                gfortran = riscv64.gfortran;
                # LLVM toolchains; each clang wrapper carries its own LLVM.
                # clang-20 backs the GHC LLVM backend, clang-21 the systemd BPF
                # build, and clang-23 keeps the third LLVM toolchain cached.
                clang20 = riscv64.llvmPackages_20.clang;
                clang21 = riscv64.llvmPackages_21.clang;
                clang23 = riscv64.llvmPackages_23.clang;
              }
              # Packages that only make sense built on a native riscv64 host.
              // lib.optionalAttrs isNativeBuild {
                rustc = riscv64.rustc;
                # GHC >= 9.6 cannot be cross-compiled; keep both versions the
                # native closure pulls in (9.12 default and its 9.10 bootstrap).
                ghc910 = riscv64.haskell.compiler.ghc910;
                ghc912 = riscv64.haskell.compiler.ghc912;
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

                # The kernel the router boots and the AmneziaWG module built
                # against it: a revision bump can break either, and the module
                # only builds when the kernel headers and config still match.
                kernel = riscv64.linuxPackages_latest.kernel;
                amneziawg = riscv64.linuxPackages_latest.amneziawg;
              };

              # Expensive generic builds: hours each on a riscv64 host and
              # useful on any machine, so worth priming on purpose.
              long = {
                # networking.nftables.checkRuleset (default true) validates the
                # ruleset inside an LKL userspace kernel, so every riscv64 host
                # needs the firewall-enabled LKL variant, not plain lkl.
                lkl = riscv64.lklWithFirewall;
                # The codec stack (x264, x265, dav1d, ...) sums to hours.
                ffmpeg = riscv64.ffmpeg;
                valgrind = riscv64.valgrind;
              };

              # The default-Debian layer: standard admin, diagnostic and shell
              # tooling. Each package is cheap next to the sets above, but
              # priming them once lets every riscv64 host substitute instead
              # of build.
              base = {
                less = riscv64.less;
                nano = riscv64.nano;
                man-db = riscv64.man-db;
                wget = riscv64.wget;
                tree = riscv64.tree;
                screen = riscv64.screen;

                procps = riscv64.procps;
                psmisc = riscv64.psmisc;
                htop = riscv64.htop;
                btop = riscv64.btop;
                sysstat = riscv64.sysstat;
                strace = riscv64.strace;
                lsof = riscv64.lsof;

                bind = riscv64.bind;
                mtr = riscv64.mtr;
                traceroute = riscv64.traceroute;
                iperf3 = riscv64.iperf3;
                tcpdump = riscv64.tcpdump;
                ethtool = riscv64.ethtool;
                pciutils = riscv64.pciutils;
                usbutils = riscv64.usbutils;
                smartmontools = riscv64.smartmontools;
                nvme-cli = riscv64.nvme-cli;

                ninja = riscv64.ninja;
                cmake = riscv64.cmake;
                pkg-config = riscv64.pkg-config;
                gnumake = riscv64.gnumake;
                patchelf = riscv64.patchelf;

                gnupg = riscv64.gnupg;
                rclone = riscv64.rclone;
                sqlite = riscv64.sqlite;

                # Modern CLI replacements: beyond the Debian default, but
                # cheap now that rustc is primed by the toolchain set.
                ripgrep = riscv64.ripgrep;
                fd = riscv64.fd;
                bat = riscv64.bat;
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
              long = pkgs.linkFarm "riscv64-long" (lib.mapAttrsToList (name: path: { inherit name path; }) long);
              base = pkgs.linkFarm "riscv64-base" (lib.mapAttrsToList (name: path: { inherit name path; }) base);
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
