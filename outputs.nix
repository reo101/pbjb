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

          # Former git submodule. Nix fetches and builds this exact revision.
          linux-pine64 = {
            url = "github:ezdiy/linux-pine64/466858fe6618d99bef5793da81a4742605448efd";
            flake = false;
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

        cross = pkgs.pkgsCross.armv7l-hf-multiplatform;
        crossStatic = cross.pkgsStatic;

          # Upstream Dropbear from nixpkgs with a minimal PocketBook patch for
          # -H (forced home directory), -Y (master password), and relaxed
          # authorized_keys permissions on FAT-backed /mnt/ext1/.ssh.
          mkDropbear =
            targetPkgs:
            targetPkgs.stdenv.mkDerivation {
              pname = "pbjb-dropbear";
              version = pkgs.dropbear.version;
              src = pkgs.dropbear.src;
              patches = [ ./dropbear-patches/pocketbook.patch ];
              configureFlags = [
                "--disable-syslog"
                "--disable-shadow"
                "--disable-lastlog"
                "--disable-utmp"
                "--disable-utmpx"
                "--disable-wtmp"
                "--disable-wtmpx"
                "--disable-loginfunc"
                "--disable-pututline"
                "--disable-pututxline"
                "--disable-zlib"
                "--enable-bundled-libtom"
                "--enable-static"
              ];
              CFLAGS = "-ffunction-sections -fdata-sections";
              LDFLAGS = "-static -Wl,--gc-sections";
              postConfigure = ''
                cat > localoptions.h <<'EOF'
                #define PUBKEY_RELAXED_PERMS 1
                #define SFTPSERVER_PATH "/mnt/secure/bin/sftp-server"
                #define DROPBEAR_PATH_SSH_PROGRAM "/mnt/secure/bin/ssh"
                #define DROPBEAR_REEXEC 0
                EOF
              '';
              makeFlags = [
                "MULTI=1"
                "STATIC=1"
              ];
              preBuild = ''
                makeFlagsArray+=(PROGRAMS="dropbear dbclient scp")
              '';
              enableParallelBuilding = true;
              installPhase = ''
                install -Dm755 dropbearmulti $out/bin/dropbear
                install -Dm644 LICENSE $out/share/licenses/dropbear/LICENSE
              '';
              meta = {
                description = "Dropbear SSH server with PocketBook patches and Ed25519 support";
                platforms = lib.platforms.linux;
              };
            };

          dropbear = mkDropbear crossStatic;
          dropbearHost = mkDropbear pkgs.pkgsStatic;

        # Legacy MPFR 3.1.6 provides libmpfr.so.4 required by kernel.org GCC 4.9.4.
        mpfr3 = pkgs.stdenv.mkDerivation {
          pname = "mpfr";
          version = "3.1.6";
          src = pkgs.fetchurl {
            url = "https://ftp.gnu.org/gnu/mpfr/mpfr-3.1.6.tar.xz";
            hash = "sha256-emKsGgRAhhT8zcUG5IRLEM8K0sKxZ3CX+PNdOhNEqVA=";
          };
          buildInputs = [ pkgs.gmp ];
          enableParallelBuilding = true;
        };

        # GCC 4.9.4 from kernel.org crosstool matches the 2015 Linux 3.10.65
        # Kbuild expectations and avoids modern GCC/Kbuild incompatibilities.
        kernelToolchain = pkgs.stdenv.mkDerivation {
          pname = "gcc-arm-linux-gnueabi";
          version = "4.9.4";
          src = pkgs.fetchurl {
            url = "https://mirrors.edge.kernel.org/pub/tools/crosstool/files/bin/x86_64/4.9.4/x86_64-gcc-4.9.4-nolibc-arm-linux-gnueabi.tar.xz";
            hash = "sha256-30u6+4CPbVXby5g5BBk6VKkIJRU6NV50cX//mjAWFjA=";
          };
          nativeBuildInputs = [ pkgs.autoPatchelfHook ];
          buildInputs = [
            pkgs.stdenv.cc.cc.lib
            pkgs.zlib
            pkgs.gmp
            mpfr3
            pkgs.libmpc
          ];
          dontConfigure = true;
          dontBuild = true;
          dontStrip = true;
          installPhase = ''
            runHook preInstall
            mkdir -p $out
            cp -a arm-linux-gnueabi/. $out/
            rm -rf $out/share
            runHook postInstall
          '';
        };

        # Build the pinned 3.10.65 kernel modules and sort them by dependency
        # depth, matching sortmods.sh and the old svc/etc/mod layout.
        linuxModules = pkgs.stdenv.mkDerivation {
          pname = "pbjb-linux-modules";
          version = "3.10.65";
          src = inputs.linux-pine64;
          nativeBuildInputs = with pkgs; [
            bc
            flex
            bison
            perl
            openssl
            gzip
            binutils
            kernelToolchain
          ];
          dontConfigure = true;
          buildPhase = ''
            runHook preBuild
            make ARCH=arm CROSS_COMPILE=arm-linux-gnueabi- LOCALVERSION=+ HOSTCFLAGS="-fcommon" -j$NIX_BUILD_CORES modules
            runHook postBuild
          '';
          installPhase = ''
            runHook preInstall
            bash sortmods.sh
            mkdir -p $out
            cp -R mod/. $out/
            runHook postInstall
          '';
          enableParallelBuilding = true;
          dontStrip = true;
          dontPatchELF = true;
          meta = {
            description = "Linux 3.10.65 PocketBook modules sorted by dependency depth";
            platforms = [ "x86_64-linux" ];
          };
        };

        # Complete service tree combining preserved svc/ assets with Nix-built
        # Dropbear and Linux 3.10.65+ modules.
        services = pkgs.runCommand "pbjb-services" { } ''
          mkdir -p $out
          cp -a ${./svc}/. $out/
          chmod -R u+w $out
          install -Dm755 ${dropbear}/bin/dropbear $out/bin/dropbear
          mkdir -p $out/etc/mod/3.10.65+
          cp -a ${linuxModules}/. $out/etc/mod/3.10.65+/
        '';

        bundle = pkgs.runCommand "pbjb-bundle" { } ''
          mkdir -p $out/services $out/jailbreak
          cp -a ${services}/. $out/services/
          chmod -R u+w $out/services
          install -Dm755 ${armPackage}/armv7/bin/ntlmhash $out/services/bin/ntlmhash
          install -Dm755 ${armPackage}/armv7/bin/su $out/jailbreak/su
          install -Dm755 ${armPackage}/armv7/bin/jailbreak $out/jailbreak/jailbreak
          install -Dm755 ${armPackage}/armv7/bin/jailbreak-installer $out/jailbreak-installer
          install -Dm755 ${armPackage}/armv7/bin/services-installer $out/services-installer
        '';
      in
      {
        devShells.default = pkgs.mkShell {
          packages = [
            zig
            pkgs.jujutsu
            pkgs.binutils
          ];
        };
        packages =
          lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
            default = package;
            armv7 = armPackage;
            dropbear = dropbear;
          }
          // lib.optionalAttrs (pkgs.stdenv.hostPlatform.system == "x86_64-linux") {
            linux-modules = linuxModules;
            services = services;
            bundle = bundle;
          };
        checks =
          lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
            host = package;
            armv7 = armPackage;
            dropbear =
              pkgs.runCommand "check-dropbear"
                {
                  nativeBuildInputs = [ pkgs.binutils ];
                }
                ''
                  readelf -h ${dropbear}/bin/dropbear | grep -q 'Machine:.*ARM'
                  ! readelf -l ${dropbear}/bin/dropbear | grep -q INTERP
                  ! readelf -d ${dropbear}/bin/dropbear | grep -q NEEDED
                  ${dropbearHost}/bin/dropbear -Q sig | grep -qx 'ssh-ed25519'
                  ${dropbearHost}/bin/dropbear -h 2>&1 | grep -q -- '-H homepath'
                  ${dropbearHost}/bin/dropbear -h 2>&1 | grep -q -- '-Y password'
                  touch $out
                '';
          }
          // lib.optionalAttrs (pkgs.stdenv.hostPlatform.system == "x86_64-linux") {
            linux-modules =
              pkgs.runCommand "check-linux-modules"
                {
                  nativeBuildInputs = [ pkgs.gzip ];
                }
                ''
                  count=$(find ${linuxModules} -name '*.ko.gz' | wc -l)
                  test "$count" -eq 77
                  gzip -dc ${linuxModules}/1/fuse.ko.gz | tr '\0' '\n' | grep -q 'vermagic=3.10.65+ SMP mod_unload ARMv7 p2v8 '
                  touch $out
                '';
            bundle = bundle;
          };
      };

    flake = {
      # ...
    };
  }
)
