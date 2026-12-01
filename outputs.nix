inputs:
inputs.flake-parts.lib.mkFlake { inherit inputs; } (
  {
    withSystem,
    flake-parts-lib,
    lib,
    config,
    ...
  }:
  {
    systems = import inputs.systems.outPath;

    imports = [
      inputs.flake-file.flakeModules.default
    ];

    flake-file = {
      nixConfig = {
        commit-lockfile-summary = "chore(flake): update `flake.lock`";
        extra-experimental-features = [
          "pipe-operators"
        ];
      };

      inputs = {
        systems = {
          url = "github:nix-systems/default";
        };

        nixpkgs = {
          url = "github:nixos/nixpkgs/nixos-unstable";
        };

        flake-file = {
          url = "github:denful/flake-file";
        };

        flake-parts = {
          url = "github:hercules-ci/flake-parts";
          inputs.nixpkgs-lib.follows = "nixpkgs";
        };
      };
    };

    debug = true;

    perSystem =
      {
        pkgs,
        system,
        inputs',
        self',
        ...
      }:
      let
        # The lock file selects the exact compiler used for every build.
        zig =
          assert pkgs.zig.version == "0.17.1";
          pkgs.zig;
        source = lib.fileset.toSource {
          root = ./.;
          fileset = lib.fileset.unions [
            ./build.zig
            ./build.zig.zon
            ./src
            ./scripts
            ./assets
            ./README.md
            ./THIRD_PARTY.md
          ];
        };
        package = pkgs.stdenvNoCC.mkDerivation {
          pname = "pbjb";
          version = "0.1.0";
          src = source;
          nativeBuildInputs = [ zig ];
          strictDeps = true;
          dontConfigure = true;
          dontStrip = true;
          buildPhase = ''
            runHook preBuild
            export ZIG_GLOBAL_CACHE_DIR="$TMPDIR/zig-global"
            export ZIG_LOCAL_CACHE_DIR="$TMPDIR/zig-local"
            zig build -Doptimize=safe --prefix "$out"
            runHook postBuild
          '';
          doCheck = true;
          checkPhase = ''
            runHook preCheck
            zig build test fmt
            runHook postCheck
          '';
          installPhase = ''
            runHook preInstall
            mkdir -p "$out/share/doc/pbjb"
            cp README.md THIRD_PARTY.md "$out/share/doc/pbjb/"
            runHook postInstall
          '';
          meta = {
            description = "Zig utilities and offline installers for pbjb";
            platforms = lib.platforms.linux;
            # The upstream project has no top-level license declaration.
          };
        };
        armPackage = package.overrideAttrs (_: {
          pname = "pbjb-armv7";
          dontPatchELF = true;
          buildPhase = ''
            runHook preBuild
            export ZIG_GLOBAL_CACHE_DIR="$TMPDIR/zig-global"
            export ZIG_LOCAL_CACHE_DIR="$TMPDIR/zig-local"
            zig build arm --prefix "$out"
            runHook postBuild
          '';
        });
      in
      {
        devShells.default = pkgs.mkShell {
          packages = [
            zig
            pkgs.jujutsu
            pkgs.binutils
          ];
        };
        packages = lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
          default = package;
          armv7 = armPackage;
        };
        checks = lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
          host = package;
          armv7 = armPackage;
        };
      };

    flake = {
      # ...
    };
  }
)
