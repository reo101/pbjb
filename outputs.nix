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
              cat > localoptions.h <<'C'
              #define PUBKEY_RELAXED_PERMS 1
              #define SFTPSERVER_PATH "/mnt/secure/bin/sftp-server"
              #define DROPBEAR_PATH_SSH_PROGRAM "/mnt/secure/bin/ssh"
              #define DROPBEAR_REEXEC 0
              C
            '';
            makeFlags = [
              "MULTI=1"
              "STATIC=1"
            ];
              preBuild = ''
                makeFlagsArray+=(PROGRAMS="dropbear dbclient scp dropbearkey")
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

          # Static ARMv7 third-party service utilities built from nixpkgs sources.
          sftpServer = crossStatic.stdenv.mkDerivation {
            pname = "pbjb-sftp-server";
            version = pkgs.openssh.version;
            src = pkgs.openssh.src;
            buildInputs = [
              crossStatic.zlib
              crossStatic.openssl
            ];
            configureFlags = [
              "--without-pam"
              "--without-selinux"
              "--without-libedit"
              "--without-kerberos5"
              "--disable-strip"
              "--disable-utmp"
              "--disable-utmpx"
              "--disable-wtmp"
              "--disable-wtmpx"
              "--disable-lastlog"
            ];
            LDFLAGS = "-static";
            buildFlags = [ "sftp-server" ];
            enableParallelBuilding = true;
            installPhase = ''
              install -Dm755 sftp-server $out/bin/sftp-server
              install -Dm644 LICENCE $out/share/licenses/openssh/LICENCE
            '';
            meta = {
              description = "Static ARMv7 OpenSSH sftp-server for PocketBook";
              platforms = lib.platforms.linux;
            };
          };

          rsyncArm = crossStatic.rsync.overrideAttrs (old: {
            configureFlags = (old.configureFlags or [ ]) ++ [ "--disable-idn" ];
          });

          htopArm = crossStatic.htop;
          nanoArm = crossStatic.nano;

          lighttpdArm = crossStatic.lighttpd.overrideAttrs (old: {
            pname = "pbjb-lighttpd";
            buildInputs = [
              crossStatic.pcre2
              crossStatic.pcre2.dev
              crossStatic.zlib
              crossStatic.openssl
            ];
            configureFlags = [
              "--with-openssl"
              "--with-zlib"
              "--without-bzip2"
              "--enable-static"
              "--disable-shared"
              "LIGHTTPD_STATIC=yes"
            ];
            CPPFLAGS = "-DLIGHTTPD_STATIC";
            LDFLAGS = "-static";
            preConfigure = ''
              export PATH=$PATH:${crossStatic.pcre2.dev}/bin
              while IFS= read -r mod; do
                [ -n "$mod" ] && printf 'PLUGIN_INIT(%s)\n' "$mod"
              done < ${./assets/lighttpd-modules.txt} > src/plugin-static.h
            '';
            buildPhase = ''
              runHook preBuild
              make -C src parsers versionstamp
              make -C src -j$NIX_BUILD_CORES lighttpd
              runHook postBuild
            '';
            doCheck = false;
            installPhase = ''
              runHook preInstall
              install -Dm755 src/lighttpd $out/bin/lighttpd
              install -Dm644 COPYING $out/share/licenses/lighttpd/COPYING
              runHook postInstall
            '';
          });

          proftpdArm = crossStatic.stdenv.mkDerivation {
            pname = "pbjb-proftpd";
            version = pkgs.proftpd.version;
            src = pkgs.proftpd.src;
            patches = pkgs.proftpd.patches;
            buildInputs = [ crossStatic.zlib ];
            configureFlags = [
              "--sysconfdir=/mnt/secure/etc"
              "--localstatedir=/var/run"
              "--disable-auth-pam"
              "--disable-cap"
              "--disable-dso"
              "--disable-nls"
              "--disable-ident"
              "--disable-curses"
              "--disable-ncurses"
              "--enable-static"
              "--disable-shared"
              "ac_cv_func_setpgrp_void=yes"
              "ac_cv_func_setgrent_void=yes"
              "install_user=root"
              "install_group=root"
            ];
            LDFLAGS = "-static";
            enableParallelBuilding = true;
            installPhase = ''
              install -Dm755 proftpd $out/bin/proftpd
              install -Dm644 COPYING $out/share/licenses/proftpd/COPYING
            '';
            meta = {
              description = "Static ARMv7 ProFTPD for PocketBook";
              platforms = lib.platforms.linux;
            };
          };

          iptablesArm = crossStatic.iptables-legacy.overrideAttrs (old: {
            configureFlags =
              (lib.filter (
                f: f != "--enable-shared" && f != "--enable-bpf-compiler" && f != "--enable-nfsynproxy"
              ) (old.configureFlags or [ ]))
              ++ [
                "--enable-static"
                "--disable-shared"
                "--disable-nftables"
              ];
            buildInputs = lib.filter (p: (p.pname or "") != "libpcap") (old.buildInputs or [ ]);
            postInstall = ''
              mkdir -p $out/bin
              cp $out/sbin/xtables-legacy-multi $out/bin/iptables
            '';
          });

            lftpArm = crossStatic.lftp.overrideAttrs (old: {
              buildInputs = (old.buildInputs or [ ]) ++ [ crossStatic.ncurses ];
              configureFlags =
                (lib.filter (f: !(lib.hasPrefix "--with-readline=" f)) (old.configureFlags or [ ]))
                ++ [
                  "--with-readline=yes"
                  "--with-readline-inc=${crossStatic.readline.dev}/include"
                ];
              preConfigure = (old.preConfigure or "") + ''
                configureFlagsArray+=("--with-readline-lib=-L${crossStatic.readline.out}/lib -lreadline -L${crossStatic.ncurses.out}/lib -lncursesw -ltinfo")
              '';
            });

            libtraceeventStatic = crossStatic.libtraceevent.overrideAttrs (old: {
              postPatch = (old.postPatch or "") + ''
                sed -i "/subdir('plugins')/d; /subdir('samples')/d" meson.build
              '';
              mesonFlags = (old.mesonFlags or [ ]) ++ [ "-Ddoc=false" ];
              ninjaFlags = [ ];
              installTargets = [ "install" ];
              outputs = [
                "out"
                "dev"
              ];
            });

            libtracefsStatic =
              (crossStatic.libtracefs.override {
                libtraceevent = libtraceeventStatic;
              }).overrideAttrs
                (old: {
                  mesonFlags = (old.mesonFlags or [ ]) ++ [ "-Ddoc=false" ];
                  ninjaFlags = [ ];
                  installTargets = [ "install" ];
                  outputs = [
                    "out"
                    "dev"
                  ];
                });

            powertopArm =
              (crossStatic.powertop.override {
                libtraceevent = libtraceeventStatic;
                libtracefs = libtracefsStatic;
              }).overrideAttrs
                (_: {
                  LDFLAGS = "-static";
                });

            sambaArm = crossStatic.stdenv.mkDerivation {
              pname = "pbjb-samba";
              version = "3.6.25";
              src = pkgs.fetchurl {
                url = "https://download.samba.org/pub/samba/stable/samba-3.6.25.tar.gz";
                hash = "sha256-jyyKfyvYmw39Io7ZF4FYUvfGJbK8CTYwSsPtY6r4N1E=";
              };
              nativeBuildInputs = [ pkgs.perl ];
              patches = map (f: ./samba-patches + "/${f}") (
                builtins.attrNames (builtins.readDir ./samba-patches)
              );
              preConfigure = "cd source3";
              CFLAGS = "-std=gnu89 -fcommon -Wno-implicit-function-declaration -Wno-implicit-int -Wno-int-conversion -Wno-incompatible-pointer-types -ffunction-sections -fdata-sections";
              LDFLAGS = "-static -Lbin -Wl,--gc-sections";
              configureFlags = [
                "--disable-ipv6"
                "--localstatedir=/var/run"
                "--sharedstatedir=/var"
                "--prefix=/mnt/secure"
                "--sbindir=/mnt/secure/bin"
                "--datarootdir=/mnt/secure"
                "--disable-avahi"
                "--disable-cups"
                "--disable-external-libtalloc"
                "--disable-external-libtdb"
                "--disable-external-libtevent"
                "--disable-pie"
                "--disable-relro"
                "--enable-static"
                "--disable-swat"
                "--disable-shared-libs"
                "--with-codepagedir=/mnt/secure/etc/samba"
                "--with-configdir=/mnt/secure/etc/samba"
                "--with-included-iniparser"
                "--with-included-popt"
                "--with-lockdir=/var/lock"
                "--with-logfilebase=/var/log"
                "--with-nmbdsocketdir=/var/nmbd"
                "--with-piddir=/var/run"
                "--with-privatedir=/mnt/secure/etc/samba"
                "--with-sendfile-support"
                "--without-acl-support"
                "--without-cluster-support"
                "--without-ads"
                "--without-krb5"
                "--without-ldap"
                "--without-pam"
                "--without-winbind"
                "--without-libtdb"
                "--without-libtalloc"
                "--without-libnetapi"
                "--without-libsmbclient"
                "--without-libsmbsharemodes"
                "--without-libtevent"
                "--without-libaddns"
                "--with-shared-modules=pdb_wbc_sam,idmap_nss,nss_info_template,auth_winbind,auth_wbc,auth_domain,rpc_lsarpc,rpc_samr,rpc_winreg,rpc_initshutdown,rpc_dssetup,rpc_wkssvc,rpc_svcctl,rpc_ntsvcs,rpc_netlogon,rpc_netdfs,rpc_srvsvc,rpc_spoolss,rpc_eventlog,auth_unix,auth_winbind,auth_wbc"
                "ac_cv_lib_attr_getxattr=no"
                "ac_cv_search_getxattr=no"
                "ac_cv_file__proc_sys_kernel_core_pattern=yes"
                "libreplace_cv_HAVE_C99_VSNPRINTF=yes"
                "libreplace_cv_HAVE_GETADDRINFO=yes"
                "libreplace_cv_HAVE_IFACE_IFCONF=yes"
                "libreplace_cv_HAVE_IPV6=no"
                "libreplace_cv_HAVE_IPV6_V6ONLY=no"
                "LINUX_LFS_SUPPORT=yes"
                "samba_cv_CC_NEGATIVE_ENUM_VALUES=yes"
                "samba_cv_HAVE_GETTIMEOFDAY_TZ=yes"
                "samba_cv_HAVE_IFACE_IFCONF=yes"
                "samba_cv_HAVE_KERNEL_OPLOCKS_LINUX=yes"
                "samba_cv_HAVE_SECURE_MKSTEMP=yes"
                "samba_cv_HAVE_WRFILE_KEYTAB=no"
                "samba_cv_USE_SETREUID=yes"
                "samba_cv_USE_SETRESUID=yes"
                "samba_cv_have_setreuid=yes"
                "samba_cv_have_setresuid=yes"
                "ac_cv_header_libunwind_h=no"
                "ac_cv_header_zlib_h=no"
                "samba_cv_zlib_1_2_3=no"
                "ac_cv_path_PYTHON="
                "ac_cv_path_PYTHON_CONFIG="
              ];
              preBuild = ''
                patchShebangs ../pidl/pidl ../librpc/build_idl.sh script/build_idl.sh
                PIDL_OUTPUTDIR="librpc/gen_ndr" CPP="${crossStatic.stdenv.cc.targetPrefix}gcc -E" PIDL="../pidl/pidl" \
                  srcdir=. ../librpc/build_idl.sh --full ../librpc/idl/dcerpc.idl
              '';
              makeFlags = [
                "MODULES="
                "PICFLAG="
                "DYNEXP="
                "bin/libtevent.a"
                "bin/samba_multicall"
              ];
              enableParallelBuilding = true;
              installPhase = ''
                install -Dm755 bin/samba_multicall $out/bin/smbd
                install -Dm644 ../COPYING $out/share/licenses/samba/COPYING
              '';
              meta = {
                description = "Static ARMv7 Samba 3.6.25 multicall server for PocketBook";
                platforms = lib.platforms.linux;
              };
            };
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
          # ARMv7 binaries and Linux 3.10.65+ modules.
          services = pkgs.runCommand "pbjb-services" { } ''
            mkdir -p $out
            cp -a ${./svc}/. $out/
            chmod -R u+w $out
            install -Dm755 ${dropbear}/bin/dropbear $out/bin/dropbear
            ln -sf dropbear $out/bin/dropbearkey
            install -Dm755 ${sftpServer}/bin/sftp-server $out/bin/sftp-server
            install -Dm755 ${rsyncArm}/bin/rsync $out/bin/rsync
            install -Dm755 ${htopArm}/bin/htop $out/bin/htop
            install -Dm755 ${nanoArm}/bin/nano $out/bin/nano
            install -Dm755 ${lighttpdArm}/bin/lighttpd $out/bin/lighttpd
            install -Dm755 ${proftpdArm}/bin/proftpd $out/bin/proftpd
              install -Dm755 ${iptablesArm}/sbin/xtables-legacy-multi $out/bin/iptables
              install -Dm755 ${lftpArm}/bin/lftp $out/bin/lftp
              install -Dm755 ${powertopArm}/bin/powertop $out/bin/powertop
              install -Dm755 ${sambaArm}/bin/smbd $out/bin/smbd
              ${crossStatic.stdenv.cc.bintools.out}/bin/armv7l-unknown-linux-musleabihf-strip --strip-all \
                $out/bin/dropbear \
                $out/bin/sftp-server \
                $out/bin/rsync \
                $out/bin/htop \
                $out/bin/nano \
                $out/bin/lighttpd \
                $out/bin/proftpd \
                $out/bin/iptables \
                $out/bin/lftp \
                $out/bin/powertop \
                $out/bin/smbd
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
              sftp-server = sftpServer;
              rsync = rsyncArm;
              htop = htopArm;
              nano = nanoArm;
              lighttpd = lighttpdArm;
              proftpd = proftpdArm;
                iptables = iptablesArm;
                lftp = lftpArm;
                powertop = powertopArm;
                samba = sambaArm;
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
                    ln -s ${dropbearHost}/bin/dropbear dropbearkey
                    ./dropbearkey -h 2>&1 | grep -q -- 'ed25519'
                    touch $out
                  '';
              svc-bins =
                pkgs.runCommand "check-svc-bins"
                  {
                    nativeBuildInputs = [ pkgs.binutils ];
                  }
                  ''
                    for bin in \
                      ${sftpServer}/bin/sftp-server \
                      ${rsyncArm}/bin/rsync \
                      ${htopArm}/bin/htop \
                      ${nanoArm}/bin/nano \
                      ${lighttpdArm}/bin/lighttpd \
                      ${proftpdArm}/bin/proftpd \
                        ${iptablesArm}/sbin/xtables-legacy-multi \
                        ${lftpArm}/bin/lftp \
                        ${powertopArm}/bin/powertop \
                        ${sambaArm}/bin/smbd
                    do
                      readelf -h "$bin" | grep -q 'Machine:.*ARM'
                      ! readelf -l "$bin" | grep -q INTERP
                      ! readelf -d "$bin" | grep -q NEEDED
                    done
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
