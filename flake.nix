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
      };

      perSystem =
        {
          config,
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

          checks = {
            # Curated list of cross-compiled packages.
            inherit (pkgs.pkgsCross.riscv64)
              # Basic utilities
              coreutils
              findutils
              perl

              # Minimal needed stuff
              nftables
              iproute2
              wireguard-tools
              curl
              openssl
              python3
              tcpdump
              ethtool
              nmap
              tmux
              ssh-to-age
              rage

              # Some transitive stuff
              fish
              nushell
              git
              vim-full
              git-lfs
              coredns

              # singbox-dependencies
              sing-box
              age-plugin-fido2-hmac

              # Network diagnostics used on Gwaihir.
              speedtest-rs
              speedtest-cli

              # nixpkgs checks the nftables ruleset in a userspace kernel, so
              # every riscv64 host builds LKL at activation time.
              lkl
              lklWithFirewall
              ;
            amneziawg = pkgs.linuxPackages_latest.amneziawg;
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
