# This file defines an overlay for NixOS
# When imported, it extends nixpkgs with the packages from this repository
final: prev:
let
  isCrossBuild = prev.stdenv.buildPlatform != prev.stdenv.hostPlatform;
  isRiscv64 = prev.stdenv.hostPlatform.isRiscV64;
in
{
  mkFlashCommand = final.callPackage ./mk-flash-command.nix { };

  # The Orange Pi image only needs sing-box's VLESS/Reality functionality.
  # Naive outbound pulls Chromium/Cronet into the riscv64 closure and is not
  # currently cross-compilable, while the router deployment uses the same
  # reduced package.
  sing-box = prev.sing-box.override {
    withNaiveOutbound = false;
  };
}
# Cross-only: generators run host tooling while producing target code.
// prev.lib.optionalAttrs isCrossBuild {
  # Go generators such as CoreDNS's need the build-platform compiler for
  # runtime/cgo during cross compilation.
  coredns = prev.coredns.overrideAttrs (old: {
    nativeBuildInputs = old.nativeBuildInputs ++ [ final.buildPackages.stdenv.cc ];
    preBuild = (old.preBuild or "") + ''
      export PATH=${final.buildPackages.stdenv.cc}/bin:$PATH
    '';
  });
  # Go generators such as git-lfs's need the build-platform compiler for
  # runtime/cgo during cross compilation.
  git-lfs = prev.git-lfs.overrideAttrs (old: {
    nativeBuildInputs = old.nativeBuildInputs ++ [ final.buildPackages.stdenv.cc ];
    preBuild = (old.preBuild or "") + ''
      export PATH=${final.buildPackages.stdenv.cc}/bin:$PATH
    '';
  });
  # Temporary fix: xtask (used for doc generation) is built for the build platform
  # but pkg-config returns the target's pcre2 during cross-compilation, causing
  # linker errors. Disable docs when cross-compiling.
  fish = prev.fish.overrideAttrs (old: {
    cmakeFlags =
      old.cmakeFlags
      ++ final.lib.optionals (final.stdenv.hostPlatform != final.stdenv.buildPlatform) [
        (final.lib.cmakeBool "WITH_DOCS" false)
      ];
  });
}
# RISC-V target: applies to native riscv64 and to x86_64 -> riscv64 builds.
// prev.lib.optionalAttrs isRiscv64 {
  # Node 24.22.3 segfaults on riscv64 in Sparkplug baseline code because the
  # V8 backport dropped the JavaScript call target register (nodejs/node#67655).
  # Cherry-pick the upstream fix (nodejs/node#67430) until nixpkgs ships 24.23+.
  "nodejs-slim_24" = prev."nodejs-slim_24".overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ [ ./patches/node-v24-riscv64-sparkplug.patch ];
  });

  # nixpkgs still patches the rquickjs-sys < 0.12.2 bindgen cflags line, but
  # tree-sitter 0.27.1 vendors rquickjs-sys 0.12.2 whose build.rs no longer
  # contains it. Drop the stale substitution until nixpkgs removes it.
  tree-sitter = prev.tree-sitter.overrideAttrs (old: {
    postPatch =
      prev.lib.replaceStrings
        [
          ''
            substituteInPlace $cargoDepsCopy/source-*/rquickjs-sys-*/build.rs \
              --replace-fail \
                'let mut cflags = vec![format!("--target={}", target)];' \
                'let mut cflags = vec![format!("--target={}", target.replace("riscv64gc", "riscv64"))];'
          ''
        ]
        [ "" ]
        (old.postPatch or "");
  });
  # rsync's test harness passes 259 checks and fails only on `niceness`, which
  # observes the nice value of a peer process and does not work inside the build
  # sandbox (it failed identically on every attempt). rsync is a
  # transitive package here, never configured by us, so skip its suite instead
  # of leaving a build that always fails. Nixpkgs already disables checks for
  # cross builds, so this only changes native derivations.
  rsync = prev.rsync.overrideAttrs (_: {
    doCheck = false;
  });
}
