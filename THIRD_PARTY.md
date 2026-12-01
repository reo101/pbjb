# Third-party dependencies and migration limits

## First-party code

The Zig build compiles `src/*.zig` and `scripts/*.zig`. It uses the Zig standard
library. The `su` and `jailbreak` programs also link the target libc. For the ARM
build, Zig supplies static musl. No first-party C translation unit is compiled.

The MD4 code in `src/md4.zig` is a port of this repository's `ntlmhash.c`, extended
for multiple blocks. Its algorithm and test vectors follow
[RFC 1320](https://www.rfc-editor.org/rfc/rfc1320). The original helper sources had
no embedded license notices. The upstream tree has no top-level LICENSE file.
This migration does not assign a new license to the original project or its assets.
Resolve redistribution terms with their authors before publishing a binary release.

## Nix-built third-party components (former Git submodules)

Git submodules (`.gitmodules`, `dropbear-hacks`, `linux-pine64`) have been removed.
Their replacements are built purely by Nix:

| Component | Source | Pinned reference | Nix package |
| --- | --- | --- | --- |
| Dropbear | Nixpkgs `pkgs.dropbear.src` + `dropbear-patches/pocketbook.patch` | Nixpkgs pinned in `flake.lock` | `.#dropbear` |
| `linux-pine64` | [ezdiy/linux-pine64](https://github.com/ezdiy/linux-pine64) (`flake = false`) | `466858fe6618d99bef5793da81a4742605448efd` | `.#linux-modules` |

- `.#dropbear` cross-compiles upstream Dropbear (with Ed25519 and RSA-SHA256
  public-key support) as a static ARMv7 musl multicall binary (`dropbear`,
  `dbclient`, `scp`) using `pkgsCross.armv7l-hf-multiplatform.pkgsStatic`.
  `dropbear-patches/pocketbook.patch` preserves `-H` (forced home directory),
  `-Y` (master password), and `PUBKEY_RELAXED_PERMS` (for FAT-backed
  `/mnt/ext1/.ssh`), and installs upstream `LICENSE` to
  `$out/share/licenses/dropbear/LICENSE`.
- `.#linux-modules` cross-compiles all 77 Linux `3.10.65+` ARMv7 kernel modules
  using the pinned `kernel.org` crosstool GCC 4.9.4 (`x86_64-linux` host) and sorts
  them by dependency depth with `sortmods.sh`. The checked-in `svc/bin/dropbear`
  and `svc/etc/mod/3.10.65+/` artifacts were removed in favor of these Nix outputs.
## Remaining prebuilt service programs

The other third-party programs in `svc/bin/` are **not** Zig ports and have not yet
been translated to pure Nix builds. The versions below come from the historical
build recipes and are **not verified provenance claims for the checked-in ELF files**.
Matching every bundled binary to its exact source and build flags requires a
separate reproducibility and license audit.

| Program | Historical recipe version | Use |
| --- | --- | --- |
| Samba | 3.6.25 plus `samba-patches/` | `smbd`, `nmbd`, `smbpasswd` |
| ProFTPD | 1.3.5e | FTP service |
| iptables | 1.8.3 | Firewall, save/restore links |
| rsync | 3.2.3 | File transfer |
| Lighttpd | 1.4.54 | HTTP service |
| OpenSSH portable | 8.1p1 | `sftp-server` |
| htop | 2.2.0 | Process monitor |
| PowerTOP | 2.10 | Power diagnostics |
| nano | 4.6 | Editor |
| lftp | 4.8.4 | Transfer client |

The historical `Makefile` was removed so Nix is the single build entry point.
Some of the remaining third-party programs originally depended on PocketBook SDK5
libraries (ncurses, OpenSSL, zlib, libnl) and require dedicated Nix cross-build
recipes to replace the remaining checked-in binaries.

Historical toolchain references:

- [Bootlin ARMv7 toolchain](https://toolchains.bootlin.com/downloads/releases/toolchains/armv7-eabihf/tarballs/armv7-eabihf--musl--stable-2018.11-1.tar.bz2)
- [PocketBook SDK5](https://github.com/ezdiy/pocketbook-sdk5)
## Preserved assets and runtime requirements

- `samba-patches/` includes upstream security patches and local size/configuration
  changes. Preserve their copyright and license text.
- `svc/etc/mod/` is populated at build time by `.#linux-modules` inside `.#services`
  and `.#bundle`. Preserve matching kernel source and license obligations when
  distributing binary modules. Static helper builds do not prove kernel-module
  compatibility on target hardware.
- `svc/etc/terminfo/` contains compiled terminal descriptions and symlinks.
- `svc/etc/`, `svc/.profile`, `svc/.config/`, `svc/.ssh`, `svc/bin/*.sh`,
  `svc/bin/*.app`, and `svc/runonce/` contain runtime configuration and shell scripts.
  They are copied as data, not executed during builds or tests.
- `assets/lighttpd-modules.txt` preserves the old `plugin-static.h` module list.
  `zig build lighttpd-header` generates that header for the optional Lighttpd recipe.
- The service scripts depend on firmware paths under `/mnt`, `/ebrmain`, `/lib`,
  `/proc`, and `/sys`, and on firmware/BusyBox commands. Examples include `iv2sh`,
  `dialog`, `netagent`, `mount`, `chattr`, `mkpasswd`, and `reboot`.

The historical service defaults include root access, public shares, network
listeners, and firmware-specific mount behavior. Review them before deployment.
No claim is made that old service versions or bundled binaries are secure.

## Remaining work

- Device testing, firmware compatibility, and live activation are outside this work.
- The replacement installers operate on inactive directory trees. They do not run
  exploits, install setuid files, change immutable flags, unmount live paths, show
  firmware dialogs, or reboot. Jailbreak installation prepares payload files only.
- Self-extracting shell `.app` archives were replaced by directories and compiled
  installer programs. A firmware launcher/UI and live activation need separate work.
- Service runtime shell scripts are preserved. Translating those scripts, Samba,
  Dropbear, Linux, and the other service projects would be separate projects.
- The first-party tests do not validate bundled third-party executable behavior.
  Rebuilding those programs with pinned sources and checksums, carrying complete
  license notices, and verifying their target behavior is separate work.
- The installer refuses unmanaged executable overwrites and unmanaged removal.
  Importing an old on-device installation is not an automatic migration path.
