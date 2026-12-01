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

## Submodules

Both submodule directories were uninitialized at the start of this migration.
Their recorded revisions and URLs are preserved. They are not required for the
first-party Zig build or its tests. Their full source trees were not fetched or built.

| Directory | Upstream | Recorded commit | Role |
| --- | --- | --- | --- |
| `dropbear-hacks` | [ezdiy/dropbear-hacks](https://github.com/ezdiy/dropbear-hacks) | `276f3999acbc63d72c6e7dd56feeef8d9959ab44` | Dropbear SSH service changes |
| `linux-pine64` | [ezdiy/linux-pine64](https://github.com/ezdiy/linux-pine64) | `466858fe6618d99bef5793da81a4742605448efd` | Kernel and module build inputs |

Keep the upstream license files when initializing or distributing these trees.
The `.gitmodules` URLs and Git links identify the source revisions. The historical
`depth` entry is retained from upstream.

## Preserved service programs

These are third-party programs, not Zig ports. The versions below are the versions
in the historical Makefile recipes. They are **not verified provenance claims for
the checked-in ELF files**. Matching every bundled binary to its exact source and
build flags requires a separate reproducibility and license audit.

| Program | Historical recipe version or source | Use |
| --- | --- | --- |
| Dropbear | Pinned `dropbear-hacks` submodule | `dropbear`, `ssh`, `scp` |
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
| Linux modules | Assets for `3.10.65+` | Network, filesystem, crypto and character sets |

See the source URLs and compiler options in `Makefile`. The historical builds use
both a Bootlin ARMv7 musl toolchain and the PocketBook SDK5 toolchain. Some programs
need SDK libraries such as ncurses, OpenSSL, zlib, or libnl. Those libraries are
outside the first-party Zig/Nix package.

Historical toolchain sources:

- [Bootlin ARMv7 toolchain](https://toolchains.bootlin.com/downloads/releases/toolchains/armv7-eabihf/tarballs/armv7-eabihf--musl--stable-2018.11-1.tar.bz2)
- [PocketBook SDK5](https://github.com/ezdiy/pocketbook-sdk5)

The optional `make third-party` and `make modules` recipes retain their old URLs,
patches, and flags. These recipes do not provide a current secure supply chain or a
verified service rebuild. They may need external toolchains, obsolete libraries,
and repairs to old download sites. They are explicit opt-in targets.

## Preserved assets and runtime requirements

- `samba-patches/` includes upstream security patches and local size/configuration
  changes. Preserve their copyright and license text.
- `svc/etc/mod/` contains compressed binary kernel modules. Preserve them with the
  matching kernel source and its license obligations. Static helper builds do not
  prove kernel-module compatibility.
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
