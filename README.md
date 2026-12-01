# pbjb

Zig 0.17.1 ports of the first-party PocketBook utilities and offline installers,
packaged and built with Nix. The original project is [ezdiy/pbjb](https://github.com/ezdiy/pbjb).

## Build and test

Use Nix on Linux. The flake pins Nixpkgs (with Zig 0.17.1 and upstream third-party
service tools) and `linux-pine64` without Git submodules.

```console
nix build .#default
nix build .#armv7
nix build .#dropbear
nix build .#linux-modules
nix build .#services
nix build .#bundle
nix flake check
```

| Flake package | Output |
| --- | --- |
| `.#default` | Host Zig utilities and offline installers (`bin/`) |
| `.#armv7` | Static ARMv7 (`arm-linux.3.10.65-musleabihf`, Cortex-A7) Zig binaries (`armv7/bin/`) |
| `.#dropbear` | Static ARMv7 multicall Dropbear (`dropbear`, `dbclient`, `scp`, `dropbearkey`) with Ed25519 support |
| `.#sftp-server`, `.#rsync`, `.#htop`, `.#nano`, `.#lighttpd`, `.#proftpd`, `.#iptables`, `.#lftp`, `.#powertop`, `.#samba` | Static ARMv7 third-party service binaries built purely by Nix |
| `.#linux-modules` | Sorted Linux `3.10.65+` ARMv7 kernel modules (`1/` through `4/`) |
| `.#services` | Complete service tree combining `svc/`, Nix-built ARMv7 binaries, and `.#linux-modules` |
| `.#bundle` | Offline installer bundle with `services/`, `jailbreak/`, and ARMv7 installers |

For interactive Zig development, enter the flake shell:

```console
nix develop
zig build
zig build test fmt
zig build arm
```

The `test` step runs host tests only. `nix flake check` verifies host builds,
Zig tests, formatting, static ARMv7 ELF attributes, Dropbear, kernel module
vermagic, and the full bundle. `.#linux-modules`, `.#services`, and `.#bundle`
require `x86_64-linux` because the kernel build uses the prebuilt `x86_64`
GCC 4.9.4 ARM cross-compiler from `kernel.org`.
## Programs

| Program | Source | Purpose |
| --- | --- | --- |
| `ntlmhash` | `src/ntlmhash.zig`, `src/md4.zig` | NT password hash, UTF-8 input to UTF-16LE MD4 |
| `su` | `src/su.zig` | Existing privileged command execution helper |
| `jailbreak` | `src/jailbreak.zig` | Port of the original Linux-specific helper |
| `services-installer` | `scripts/services_installer.zig` | Offline service tree install, update, and removal |
| `jailbreak-installer` | `scripts/jailbreak_installer.zig` | Offline payload staging and removal |

`ntlmhash PASSWORD` writes 32 uppercase hexadecimal bytes without a newline, as
before. The new implementation accepts valid UTF-8 and passwords up to 4096 UTF-8
bytes. It supports multi-block input and rejects malformed encoding. MD4 is present
only for legacy NT hash compatibility, not for new authentication designs.

The helper ports add checked errors, bounded buffers, and defined group handling.
Their tests cover pure functions only. Build success is not evidence that a device
or firmware version supports the original operations.

## Offline installer workflow

Create a separate, inactive filesystem tree with the firmware settings array at
`ebrmain/config/settings/settings.json`, or an existing settings array at
`mnt/ext1/system/config/settings/settings.json`. Pass an absolute path to this tree.
The programs reject `/`, protected top-level paths, and symlink path components.

Build the host installers and the ARM payload bundle with Nix:

```console
nix build .#default -o result-host
nix build .#bundle -o result-bundle
```

`result-bundle/services/` contains the preserved `svc/` assets, the Nix-built
ARMv7 service binaries (`dropbear`, `sftp-server`, `rsync`, `htop`, `nano`,
`lighttpd`, `proftpd`, `iptables`, `lftp`, `powertop`, `smbd`), the `3.10.65+`
kernel modules, and the ARMv7 Zig `ntlmhash`.
`result-bundle/jailbreak/` contains the ARMv7 Zig `su` and `jailbreak`.
For host-side offline installation on an existing disposable image at
`/home/user/pbjb-image`:

```console
result-host/bin/services-installer plan --root /home/user/pbjb-image
result-host/bin/services-installer install --root /home/user/pbjb-image --payload result-bundle/services --confirm
result-host/bin/services-installer uninstall --root /home/user/pbjb-image --confirm
```

Use the same commands with `jailbreak-installer` and `--payload result-bundle/jailbreak`
to stage or remove files under `var/tmp/pbjb-jailbreak/` in that image. Staging uses
mode 0755, without setuid or immutable bits.
Service installation copies files and symlinks, preserves top-level `etc/firewall`,
`*passwd`, and `*.conf`, and saves copies under `mnt/secure/.pbjb-config-backup/`.
It generates JSON controls from the second-line `##` descriptions in `etc/init.d/`.
It saves existing settings and root settings in sibling `.pbjb-old` files. It writes
`.pkgver` last. On update, use `install` again with the new payload.

Removal uses `.pbjb-services-manifest`. It restores the saved settings and keeps
configuration files, backup copies, user files, and directories. Existing unowned
service executables cause `UnmanagedTargetExists` instead of being overwritten.
Migrate legacy installations in a separate offline copy. Reserve `.pbjb-*` metadata
and `.pbjb-old` backups for the installer.

Keep the offline tree and payload unchanged by other processes while installing.
Each file copy is atomic, but the complete installation is not a transaction.
After an interrupted installation, inspect the tree before using it. The manifest
permits cleanup of managed service files. Preserve the UI backup files for recovery.

## Migration scope

The first-party C helpers and the two shell installers have been replaced. The new
installers provide explicit offline commands instead of firmware dialog menus and
self-extracting `.app` archives. Live jailbreak activation, privilege installation,
immutable flags, bind mounts, reboot actions, and automatic removal of unmanaged
legacy installations are outside this port. No device activation was tested.

Samba, Dropbear, Linux, and the other service programs are third-party dependencies.
They have **not** been translated to Zig. Dropbear (from Nixpkgs with
`dropbear-patches/pocketbook.patch`), `sftp-server`, `rsync`, `htop`, `nano`,
`lighttpd`, `proftpd`, `iptables`, `lftp`, `powertop`, Samba `3.6.25` (with
`samba-patches/`), and the Linux `3.10.65+` kernel modules (`linux-pine64`) are
all built purely by Nix. No prebuilt ELF binaries remain in the repository.
The service startup shell scripts, service configuration, terminal data, and
patches are preserved under `svc/`, `dropbear-patches/`, and `samba-patches/`.
See [THIRD_PARTY.md](THIRD_PARTY.md) for details and remaining scope.

Generate the historical Lighttpd module header with `zig build lighttpd-header`
inside `nix develop`.
## Original support links

For general device support, use the original
[MobileRead thread](https://www.mobileread.com/forums/showthread.php?p=3921722).
Use GitHub for reproducible technical issues.

По-русски: [4PDA discussion](http://4pda.ru/forum/index.php?s=&showtopic=886480&view=findpost&p=92768601).
