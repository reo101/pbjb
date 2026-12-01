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

## Nix-built third-party components

Git submodules (`.gitmodules`, `dropbear-hacks`, `linux-pine64`) and most
checked-in third-party binaries in `svc/bin/` have been replaced by pure Nix
cross-builds using `pkgsCross.armv7l-hf-multiplatform.pkgsStatic` (or the
pinned `kernel.org` GCC 4.9.4 toolchain for kernel modules):

| Component | Source | Nix package |
| --- | --- | --- |
| Dropbear (`dropbear`, `dbclient`, `scp`, `dropbearkey`) | Nixpkgs `pkgs.dropbear.src` + `dropbear-patches/pocketbook.patch` | `.#dropbear` |
| OpenSSH `sftp-server` | Nixpkgs `pkgs.openssh.src` | `.#sftp-server` |
| `rsync` | Nixpkgs `pkgs.rsync` (`--disable-idn`) | `.#rsync` |
| `htop` | Nixpkgs `pkgs.htop` | `.#htop` |
| `nano` | Nixpkgs `pkgs.nano` | `.#nano` |
| Lighttpd | Nixpkgs `pkgs.lighttpd` (static modules from `assets/lighttpd-modules.txt`) | `.#lighttpd` |
| ProFTPD | Nixpkgs `pkgs.proftpd.src` (`--sysconfdir=/mnt/secure/etc`) | `.#proftpd` |
| `iptables` | Nixpkgs `pkgs.iptables-legacy` (static `xtables-legacy-multi`) | `.#iptables` |
| `lftp` | Nixpkgs `pkgs.lftp` | `.#lftp` |
| `linux-pine64` | [ezdiy/linux-pine64](https://github.com/ezdiy/linux-pine64) (`466858fe6618d99bef5793da81a4742605448efd`) | `.#linux-modules` |

- `.#dropbear` builds upstream Dropbear (with Ed25519 and RSA-SHA256
  public-key support) as a static ARMv7 musl multicall binary.
  `dropbear-patches/pocketbook.patch` preserves `-H` (forced home directory),
  `-Y` (master password), and `PUBKEY_RELAXED_PERMS` (for FAT-backed
  `/mnt/ext1/.ssh`), and installs upstream `LICENSE` to
  `$out/share/licenses/dropbear/LICENSE`.
- `.#linux-modules` cross-compiles all 77 Linux `3.10.65+` ARMv7 kernel modules
  using the pinned `kernel.org` crosstool GCC 4.9.4 (`x86_64-linux` host) and
  sorts them by dependency depth with `sortmods.sh`.
- `.#services` installs stripped copies of all Nix-built ARMv7 binaries and the
  `3.10.65+` kernel modules into the service tree.

## Remaining prebuilt service programs

Two third-party binaries remain checked into `svc/bin/` and have not been
translated to pure Nix builds. The versions below come from the historical
build recipes and are **not verified provenance claims for the checked-in ELF files**.

| Program | Historical recipe version | Use |
| --- | --- | --- |
| Samba | 3.6.25 plus `samba-patches/` | `smbd`, `nmbd`, `smbpasswd` |
| PowerTOP | 2.10 | Power diagnostics |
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
