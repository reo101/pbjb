# pbjb

Zig 0.17.1 ports of the first-party PocketBook utilities and offline installers.
The original project is [ezdiy/pbjb](https://github.com/ezdiy/pbjb).

## Build and test

Use Linux and exactly Zig 0.17.1. With Nix, enter the existing flake development shell:

```console
nix develop
zig version
zig build
zig build test fmt
zig build arm
```

Find host programs in `zig-out/bin/`. Find static ARMv7 programs in
`zig-out/armv7/bin/`. The `arm` step uses `arm-linux.3.10.65-musleabihf`, Cortex-A7,
and safe optimization. It only compiles and installs files into the output directory.
The `test` step always runs host tests, even with an explicit cross target.

For an explicit cross build:

```console
zig build -Dtarget=arm-linux.3.10.65-musleabihf -Dcpu=cortex_a7 -Doptimize=safe
```

The Makefile aliases are `make`, `make test`, and `make arm`. Build the host and ARM
Nix packages, with their tests, using:

```console
nix build .#default
nix build .#armv7
nix flake check
```

The lock file pins Nixpkgs with Zig 0.17.1. The Nix source set contains the Zig
programs, build inputs, and documentation. It excludes bundled service executables.
Packages and checks support Linux. Development shells follow the template's system list.
No external Zig packages or source downloads are needed for the utility build.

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

Assemble payload directories without running any target program:

```console
make bundle
```

Find the ARM installers in `zig-out/bundle/`. The `services/` payload contains the
preserved `svc/` assets plus the new ARM `ntlmhash`. The `jailbreak/` payload contains
the new ARM `su` and `jailbreak`. For host-side offline installation, use the host
installer with these ARM payloads. For example, with an existing disposable image
at `/home/user/pbjb-image`:

```console
zig-out/bin/services-installer plan --root /home/user/pbjb-image
zig-out/bin/services-installer install --root /home/user/pbjb-image --payload zig-out/bundle/services --confirm
zig-out/bin/services-installer uninstall --root /home/user/pbjb-image --confirm
```

Use the same commands with `jailbreak-installer` and `--payload zig-out/bundle/jailbreak`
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
They have **not** been translated to Zig. The service startup shell scripts, service
configuration, kernel modules, terminal data, patches, and third-party executables
are preserved. See [THIRD_PARTY.md](THIRD_PARTY.md) for versions and remaining work.

The explicit `make third-party` and `make modules` targets retain historical recipes.
They require separate SDKs or toolchains and initialized submodules. These recipes
are not part of the Zig/Nix checks and were not executed during this migration.
Generate the historical Lighttpd module header with `zig build lighttpd-header`.

## Original support links

For general device support, use the original
[MobileRead thread](https://www.mobileread.com/forums/showthread.php?p=3921722).
Use GitHub for reproducible technical issues.

По-русски: [4PDA discussion](http://4pda.ru/forum/index.php?s=&showtopic=886480&view=findpost&p=92768601).
