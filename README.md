# dictyonos

[**English**](README.md) | [简体中文](README.zh-CN.md)

<p align="center">
  <img src="assets/logo.png" alt="" width="200">
</p>

dictyonos is a bootable QEMU machine assembled from three upstream projects:

| layer | upstream | role |
| --- | --- | --- |
| kernel | [Asterinas](https://github.com/asterinas/asterinas) | Safe-Rust framekernel, Linux-ABI compatible |
| init + userland | [sixos](https://codeberg.org/amjoseph/sixos) + [infuse.nix](https://codeberg.org/amjoseph/infuse.nix) | `s6` / `s6-rc` instead of systemd; infuse combinators instead of the NixOS module system |
| package manager | [Lix](https://lix.systems/) | the system-default `nix` |

`nix run` builds and boots the system. It provides a root shell on the serial
console, `s6-svscan` as PID 1, and dropbear on port 22. Inside the guest, `nix` is
Lix and `/nix/store` is writable; store paths persist across reboots.

The upstream trees are not modified. This repository contains the glue: Nix
expressions, one stage-1 init script, and launcher scripts.

## Scope

This is a proof of concept, not a distribution. It has no installer, upgrade
channel, or security response process, and makes no production-readiness claim.
It targets `x86_64-linux` under QEMU.

Upstreams are consumed at pinned revisions without patches. Workarounds for
missing upstream features are listed under *Upstream gotchas*.

Asterinas provides the kernel. sixos and infuse.nix define services and
configuration at build time; s6 and s6-rc supervise them at runtime without
systemd, a message bus, or runtime configuration parsing. Lix provides Nix at
build time and inside the guest.

Approximate sizes: the kernel payload is 19.9 MB (its Nix closure is only the
kernel); the userspace closure is 985.3 MB, packed into a 596 MiB image. The
minimal profile reduces the image to 395 MiB.

## Boot flow

Two boot paths share the same kernel, initramfs, and root filesystem:

* **Direct kernel boot** (default, `nix run`): QEMU is given the kernel with
  `-kernel`, the initramfs with `-initrd`, and the read-only ext2 rootfs on
  `/dev/vda`.
* **Bootable image** (`nix run .#boot-image`): QEMU is given only a raw disk
  image. SeaBIOS boots Limine from the FAT boot partition; Limine reads
  `limine.conf`, loads a multiboot2 copy of the kernel and the initramfs, and
  passes `root=/dev/vda2`. stage1 then mounts partition 2 as the read-only root.

```
QEMU  direct: -kernel + -initrd + -append, read-only vda + rw vdb
  or  image : raw disk as read-only vda (p1 FAT boot, p2 ext2 root); no -kernel
  v
SeaBIOS -> Limine (BIOS) -> multiboot2 (image path only)
  v
Asterinas kernel -> unpack initramfs -> /init as PID 1
                                            initramfs.nix + stage1-init.sh
  | mount proc / sys / devtmpfs; link /dev/ptmx
  | mount read-only root (vda or vda2) -> /sysroot
  | mount read-write /dev/vdb -> /var; bind /var/nix-var -> /nix/var
  | overlay /nix/store over /var/nix-store-upper
  | select configuration (see Switching generations)
  | switch_root /sysroot <chosen>/boot/init
  v
s6-linux-init -> s6-svscan (PID 1)
  | rc.init -> <chosen>/bin/activate -> s6-rc-init + s6-rc change default
  v
s6-rc services: set-hostname, mounts.{proc,sys,dev.pts,dev.shm,tmp,""}, net-dhcp,
  state-sync, lix-daemon(+log), ssh(+log), boot-confirm
  + s6-linux-init-early-getty on ttyS0
```

### Why not ownerboot / kexec?

sixos normally boots through `ownerboot`, which hands the new system to the
kernel with `kexec`. Asterinas does not implement `kexec`. dictyonos instead uses
the sixos configuration closure (the derivation `mkConfiguration` produces and
normally passes to kexec) as the root filesystem. It boots this closure by direct
kernel boot or from a Limine multiboot2 disk image, avoiding kexec. The image
path uses the kernel-copy patch described in gotcha 15. sixos is unmodified; its
`boot/kernel-params` file supplies the `configuration=` parameter consumed by
`rc.init`.

## Layout

```
flake.nix                      inputs, packages, apps
default.nix                    sixos site + Lix profile + kernel/initramfs wiring
kernel.nix                     Asterinas kernel derivation
vendor.nix                     cargo vendor FOD + offline .cargo/config.toml
initramfs.nix                  stage-1 cpio.gz (static busybox + /init)
stage1-init.sh                 the stage-1 /init
rootfs.nix                     rootfs.ext2 derivation
boot-image.nix                 self-bootable disk image (Limine + multiboot2 + rootfs)
scripts/run-vm.sh              QEMU launcher
scripts/make-bootable-image.sh builds packages.bootImage and prints the image path
scripts/patch-boot-kernel.py   patches the kernel copy embedded in that image for Limine
scripts/dictyonos-switch       records which configuration the next boot starts
scripts/merge-cargo-locks.py   merges the three Cargo.lock files
scripts/vendor-git-deps.py     rewrites vendored git dependencies into path deps
```

## Quick start

```sh
git clone https://github.com/LinTrau/dictyonos
cd dictyonos
nix run                       # builds kernel + initramfs + rootfs, then boots QEMU
```

To boot the self-bootable disk image instead:

```sh
nix run .#boot-image          # SeaBIOS -> Limine -> multiboot2; no host -kernel
```

Installation, upgrade, rollback, and recovery are documented in
[docs/INSTALL.md](docs/INSTALL.md).

Without a binary cache, the first build compiles the Asterinas kernel, builds
Lix from source (gotcha 13), and packs a 596 MiB ext2 image in the Nix sandbox.
This takes a few minutes. CI pushes outputs to
[`dictyonos.cachix.org`](https://dictyonos.cachix.org), declared in the flake's
`nixConfig`; machines that trust flake configuration can substitute them:

```sh
nix run --accept-flake-config
```

Nix ignores a flake's `nixConfig` unless `accept-flake-config` is enabled. On a
multi-user installation where you are not a trusted user, also add
`dictyonos.cachix.org-1:IRpGeZZJpVtQ7uPSCYKHbhz012v62JVyFwFH5ZSbSh8=` to
`trusted-public-keys` in `/etc/nix/nix.conf`.

After boot:

```sh
ssh -i .dictyonos-vm/id_ed25519 -p 2222 root@127.0.0.1    # launcher-generated key
```

Because the guest store is writable, builds can run inside the guest:

```sh
nix build --no-link --print-out-paths --expr 'derivation { name = "hi";
  system = "x86_64-linux"; builder = "/bin/sh"; args = [ "-c" "echo hi > $out" ]; }'
```

### Flake outputs (`x86_64-linux`)

| output | description |
| --- | --- |
| `packages.default` / `packages.rootfs` | standard ext2 rootfs image (ssh + Lix daemon + DHCP) |
| `packages.rootfs-minimal` | serial-only ext2 image: no ssh, DHCP, Lix, or iproute2 (395 MiB vs 596 MiB) |
| `packages.rootfs-dev` | standard image plus a GNU userland (bash, coreutils, grep, tar, gzip, curl) on `PATH` |
| `packages.kernel` | Asterinas kernel ELF (`asterinas-osdk-bin.elf`) |
| `packages.system-minimal` / `packages.system-dev` | the sixos configurations behind the two profiles |
| `packages.system` | sixos top-level configuration derivation |
| `packages.initramfs` | stage-1 `initramfs.cpio.gz` |
| `packages.bootImage` | default 661 MiB raw disk image: MBR, dynamically sized FAT32 boot partition (minimum 64 MiB; 64 MiB in the default build) with Limine + multiboot2 kernel copy + initrd, and the ext2 rootfs as partition 2 |
| `apps.default` | one-shot QEMU launcher |
| `apps.boot-image` | the same launcher in image mode: attaches the image instead of passing `-kernel`/`-initrd`/`-append` |
| `devShells.kernel` | Asterinas toolchain (Rust nightly + OSDK prerequisites) |

### Running the VM

```sh
nix run                                  # interactive serial console
AUTO=1 nix run                           # acceptance: two boots, then exit
AUTO=1 BOOT2=0 nix run                   # first boot only
AUTO=1 GUARD=1 nix run                   # automatic-rollback regression, direct boot
EPHEMERAL=1 nix run                      # discard the state disk first
NET=0 nix run                            # boot without a NIC (and without ssh)
SSH_PORT=2200 nix run                    # forward a different host port
TIMEOUT=300 nix run                      # give up after N seconds
MEM=16G SMP=4 nix run                    # more resources
nix run .#boot-image                     # interactive, booted from the disk image
AUTO=1 nix run .#boot-image             # acceptance, booted from the image
AUTO=1 GUARD=1 nix run .#boot-image     # automatic-rollback regression, image boot
DICTYONOS_BOOT_IMAGE=img ./scripts/run-vm.sh   # launch an existing disk image
```

Environment variables: `DICTYONOS_KERNEL_ELF`, `DICTYONOS_ROOTFS`,
`DICTYONOS_INITRAMFS`, `DICTYONOS_CONFIG`, `DICTYONOS_STATE`,
`DICTYONOS_WORKDIR`, `DICTYONOS_BOOT_IMAGE` (alias `IMAGE`), `CMDLINE`, `NET`,
`MEM`, `SMP`, `CPU`, `TIMEOUT`, `QEMU_BIN`, `ENABLE_KVM`, `AUTO`, `AUTO_WAIT`,
`BOOT2`, `GUARD`, `GUARD_FAIL_WAIT`, `GUARD_BROKEN_SETTLE`, `STEP_WAIT`,
`HALT_WAIT`, `EPHEMERAL`, `ROLLBACK`, `SERIAL_LOG`, `SERIAL_LOG_BOOT2`,
`SERIAL_LOG_HOST`, `SERIAL_LOG_GUARD_SETUP`, `SERIAL_LOG_GUARD_BROKEN`,
`SERIAL_LOG_GUARD_ROLLBACK`, `SSH_KEY`, `SSH_PORT`, `SSH_BIND`, `SSH_WAIT`.

`CMDLINE` applies to direct boot only; image mode prints a warning and ignores
it because the image command line is stored in `limine.conf`. `CMDLINE` with
`loglevel=info` enables Asterinas' per-syscall logging. In image mode the launcher
seeds its throwaway SSH public key into `/root/.ssh/authorized_keys` on the state
disk. `AUTO=1 ROLLBACK=1` selects the `dictyonos (prevboot, rollback)` Limine
entry (entry 2); in an interactive image-mode run, select it in the Limine menu
within its 5-second timeout.

`SSH_BIND` (default `127.0.0.1`) is the host address for QEMU's user-mode port
forward and all host-side probes (port check, ssh, `ssh-keyscan`, shutdown check).
It accepts an IPv4 address or hostname; IPv6 literals are rejected.
`SSH_BIND=0.0.0.0` binds all interfaces while probes still connect to `127.0.0.1`.
When `NET` is not 0, the port-in-use check runs before the state disk is created
or wiped and before image mode seeds a key. In direct mode, `ROLLBACK=1` appends
`dictyonos.rollback=1` to the launcher-built command line.

### The two disks

`/dev/vda` is the system image, attached read-only. In direct mode it is the ext2
rootfs. In image mode it is the raw disk image: a FAT32 boot partition (p1,
starting at 1 MiB) sized from the boot payload (25% headroom plus 8 MiB, rounded
up to whole MiB, minimum 64 MiB; 64 MiB in the default build, ending at 65 MiB)
and the ext2 rootfs as partition 2 (p2). stage1 mounts the device named by `root=`.

`/nix/store` must be writable for Lix builds and fetches, so stage1 mounts an
overlayfs over it: the store on `/dev/vda` is the lower layer and
`/var/nix-store-upper` on the state disk is the upper layer. Everything else on
`/dev/vda` stays read-only. If the overlay mount fails, stage1 logs a message and
falls back to a read-only bind mount.

`/dev/vdb` is a 512 MiB ext2 state disk, created on first run at
`${DICTYONOS_WORKDIR:-$PWD/.dictyonos-vm}/state.ext2` and reused afterwards;
`EPHEMERAL=1` replaces it with a blank disk. stage1 mounts it at `/var` and binds
`/var/nix-var` over `/nix/var`. The store's upper layer and `/var` share this disk.

Asterinas does not perform background writeback (gotcha 11), so the `state-sync`
service commits `/var` with `sync -f` every 30 seconds. Data written since the
last sync is lost if the VM terminates without a final sync.

### Switching generations

The image carries one configuration, named by `configuration=` on the kernel
command line. A state disk can store another choice in
`/nix/var/nix/profiles/nextboot`; stage1 reads it before falling back to the
command line.

`dictyonos-switch` records a configuration and chooses a rollback target: the
confirmed `booted-generation` if present, otherwise the running
`/run/current-system`, otherwise the current `nextboot`. It resets `boot-attempts`
and removes `boot-attempts-for` so the new choice starts with a clean attempt:

```sh
dictyonos-switch /nix/store/<new-configuration>
# next boot: /nix/store/<new-configuration>
# go back : boot with dictyonos.rollback=1 (/nix/store/<previous>)
```

Booting with `dictyonos.rollback=1` selects `prevboot` first, falling back to
`booted-generation`, then `nextboot`, then the command-line configuration:

```sh
CONFIG="$(nix build --no-link --print-out-paths .#system)"
CMDLINE="$(cat "$CONFIG/boot/kernel-params") dictyonos.rollback=1" nix run
```

A candidate is usable only if it is a path under `/nix/store`, contains no `..`,
and has `boot/init` and an executable `bin/activate`. Switching is not live; the
new configuration takes effect on the next reboot.

Automatic rollback uses files in `/var/lib/dictyonos` on the state disk:
`booted-generation` is the confirmed configuration; `boot-attempts` counts starts
of the current candidate without confirmation; `boot-attempts-for` records which
candidate that count belongs to; `boot-candidate` is the path stage1 selected for
the current boot. A confirmed candidate (matching `booted-generation`) is not
counted and resets any leftover count. If the candidate differs from
`boot-attempts-for` with a non-zero count, stage1 resets the count first.
Otherwise the candidate gets one attempt: stage1 atomically writes
`boot-attempts=1` and `boot-attempts-for=<candidate>` before handoff. If that boot
never reaches `boot-confirm`, the next boot sees the count, logs
`boot-attempts: rolling back to prevboot`, and falls back to `prevboot`, then the
confirmed `booted-generation`, then the command-line `configuration=` (the image
configuration in image mode). Before clearing the count it atomically rewrites
`nextboot` to the fallback; if that rewrite fails, the count is kept and rollback
is retried on the next boot. If no usable fallback distinct from the candidate
exists, stage1 retries the candidate and logs this.

`boot-confirm` is a oneshot ordered after `state-sync`, `lix-daemon`, and `ssh`.
It reads `boot-candidate` (falling back to `/run/current-system`), validates it
(`/nix/store`, no `..`, `boot/init`, executable `bin/activate`) and that
`/run/current-system` exists, then confirms once its dependencies are ready:
`state-sync` is up; when Lix is present, `lix-daemon` must be up with its socket
and answer `nix store ping --store daemon` within 30 s (5 s per attempt), then
`nix eval --expr '1 + 1'` must return `2` within 10 s; when ssh is present,
`sshRun` writes `/run/dropbear.ready` atomically after host-key setup and IPv4
address discovery, and `boot-confirm` waits up to 120 s for that marker, the `ssh`
service up, a process named `dropbear`, and a loopback TCP banner beginning
`SSH-2.0-`. The oneshot has a 180 s `timeout-up` budget (30 + 10 + 120). On
success it records `booted-generation`, resets `boot-attempts` to 0, removes
`boot-attempts-for`, and commits `/var`.

`dictyonos.rollback=1` takes priority over the guard: it selects `prevboot`, then
the confirmed `booted-generation`, then `nextboot`, then the command-line
`configuration=`, and `boot-confirm` records whichever was selected. stage1 writes
the chosen path to `boot-candidate` and exports `init` and `configuration` before
`switch_root`, so `/run/boot` makes `rc.init` activate the selected configuration.

### Without flakes

`default.nix` and `rootfs.nix` take every source as an explicit argument and can
be used with `nix-build`. The flake is the supported entry point.

## Kernel derivation

`cargo osdk build` resolves crates.io and `git` dependencies at build time.
`packages.kernel` (`kernel.nix`) turns the kernel build into a pure derivation:

* **Dependencies are vendored up front.** Asterinas builds with `-Zbuild-std`, so
  three lock files matter: `Cargo.lock`, `osdk/Cargo.lock`, and rust-src's
  `library/Cargo.lock`. `scripts/merge-cargo-locks.py` merges their `[[package]]`
  blocks, deduplicated on `(name, version, source)` (a workspace-local entry
  without `source` does not shadow an external crate of the same name and
  version). `rustPlatform.fetchCargoVendor` turns the result into a fixed-output
  derivation (`vendor.nix`) with an offline `.cargo/config.toml`.
* **Git dependencies become path dependencies.** `scripts/vendor-git-deps.py`
  rewrites any `git = ...` dependency whose crate exists in the vendor tree
  (`source-git-*` directories) to `path = ...`. It matches renamed dependencies by
  `package = "..."` and handles multi-line tables with `rev`/`tag`/`branch` in any
  position, including the last item, stripping the pin. `cargo-osdk` regenerates
  its base crate on every build, and Cargo refuses to resolve a replaced git
  source without a lock file. The vendored crates are also why `kernel.nix`
  copies them and relaxes any `#![deny(missing_docs)]` (for example in `smoltcp`):
  Cargo passes `--cap-lints=allow` only to non-path dependencies.
* **The build uses Asterinas' package set**, with its overlay supplying the
  matching Rust nightly and prebuilt Linux vDSOs (`VDSO_LIBRARY_DIR`).
  `OSDK_LOCAL_DEV=1` builds and uses `cargo-osdk` from the same tree.

**Changing any lock file requires re-pinning `vendorHash`.** A fixed-output
derivation's store path depends only on its hash and name, so a stale `vendorHash`
in `vendor.nix` silently reuses the old vendor tree. Set the hash to
`sha256-AAAA...`, build, and copy the `got:` value from the error.

### Build metadata

Asterinas writes the compiling user and host into `/proc/version`. `cargo-osdk`
sets `OSDK_BUILD_USERNAME` and `OSDK_BUILD_HOSTNAME` from `whoami` for its `cargo`
child, so `kernel.nix` places a `cargo` shim earlier on `PATH`. The result always
reads:

```
Linux version 5.13.0 (dictyonos@builder) (rustc ...) #1 SMP ...
```

The build fails if the compiling user or host leaks through. The shim also
remaps toolchain and vendor store paths out of the ELF debug info; otherwise Nix's
reference scanner includes them and pulls a 4 GiB closure into the image instead
of about 20 MB.

## Configuration

* **The Nix sandbox is off.** Asterinas lacks the full namespace set a strict
  sandbox needs and has no page-cache pressure reclaim, so `/etc/nix/nix.conf`
  sets `sandbox = false`. Lix's seccomp filter is unavailable on Asterinas, so Lix
  is built with `-Dseccomp-sandboxing=disabled` (gotcha 13).
* **No `mdevd` / `udev`.** Asterinas provides `devtmpfs`; `/dev` is populated by
  the kernel and no netlink hotplug events are awaited.
* **`mounts.proc`, `mounts.sys`, and `mounts.""` are empty bundles.** The
  initramfs already moved live `/proc` and `/sys` into the new root, so remounting
  them fails with `EBUSY`; `/` cannot be remounted read-write because the system
  disk is read-only. The bundles exist so after-references resolve.
* **First-boot activation is pre-empted.** `rootfs.nix` pre-creates the `/etc`,
  `/bin/sh`, and `/usr/bin/env` links with the targets activation's `readlink`
  checks expect, so the linkify pass is skipped on a read-only root (gotcha 1).
* **No getty target.** `s6-linux-init-maker -G` (derived by sixos from
  `boot.kernel.console`) already supervises a getty on `ttyS0`. A second getty
  cannot take the controlling terminal and fails with `TIOCSCTTY: Operation not
  permitted`.
* **`net-dhcp` is best-effort.** It brings up every non-`lo` interface and runs
  `udhcpc` under a timeout; every step is guarded and it always exits 0, so a
  missing NIC cannot stall boot. It writes `/etc/resolv.conf` (a symlink into
  tmpfs-backed `/run`) with the QEMU user-mode resolver.
* **`ssh` is public-key only.** The launcher generates a throwaway keypair and
  passes the public half on the kernel command line; the service writes it to
  `/root/.ssh/authorized_keys` on the state disk. Image mode seeds the same file
  before boot. Both writers leave one managed line tagged `dictyonos-managed`
  (legacy `dictyonos` lines are replaced), preserve user-installed keys, and keep
  `authorized_keys` at mode 0600. dropbear runs with `-s`, so password logins are
  disabled. It waits up to 60 s for a routable NIC address, binds that address plus
  `127.0.0.1:22`, and falls back to loopback only if no address appears (gotcha 8).
* **Profiles.** `default.nix` takes `profile = "minimal" | "rootfs" | "dev"`.
  `minimal` drops ssh, DHCP, Lix, and iproute2; because sixos' generated
  `activate`/`nextboot` scripts reference `${pkgs.nix}`, `default.nix` substitutes
  small `nix`/`nix-store` shims so Lix's ~132 MiB closure is excluded. The system
  closure falls from 343.6 MiB to 210.1 MiB and the image from 596 MiB to 395 MiB;
  `rootfs-dev` adds a GNU userland mostly already in the closure (system closure
  344.1 MiB instead of 343.6 MiB). `rootfs.nix` links `/etc/nix/nix.conf` and
  `/etc/iproute2` only when the profile has them, and pre-creates an empty
  `/etc/iproute2` otherwise.
* **Service logs are bounded.** `ssh`, `lix-daemon`, and `state-sync` use `s6-log`
  (`s1000000 n5 S5000000 t`) under `/var/log/<service>`: rotation at about 1 MiB,
  at most 5 archives and 5 MiB of archives, with TAI64N timestamps. Each service
  holds at most about 6 MiB (three services: 18 MiB) on the 512 MiB state disk.
  Loggers run without `-b`; if the log directory is not writable at startup, the
  logger forwards output to the console (`s6-cat`).
* **`has-hwclock` is on.** Asterinas has no RTC, but this makes sixos install its
  real `hwclock` oneshot (scripts end in `|| true`) instead of the file-backed
  fake one, which redirects state into `/etc` and would fail on a read-only root.

## Upstream gotchas

1. **sixos' `activate` can abort silently.** It runs under `set -e`, and its
   `linkify` pass writes to `$RWMOUNT/<path>`, where `$RWMOUNT` is set only by the
   first-boot branch. On a read-only root, any failed `ln -sfT` aborts activation
   before `s6-rc-init` runs; the machine remains at the `s6-linux-init` early getty
   with no services. Every link activation touches must exist or resolve;
   `rootfs.nix` fails the build if one of its links dangles.
2. **Lix requires `/nix/store` to be a mount point.**
   `LocalStore::makeStoreWritable` issues
   `mount(NULL, /nix/store, none, MS_REMOUNT | MS_BIND, 0)` when `statvfs` reports
   `ST_RDONLY`; the kernel returns `EINVAL` unless the target is a mount root. The
   overlay makes `/nix/store` a mount point; the read-only fallback uses a
   self-bind mount. `/nix/store/.links` must also exist, because `LocalStore`'s
   constructor creates it even for `nix eval`.
3. **sixos `apply-tags` empties the host when no tag is active.**
   `lib.composeManyExtensions []` evaluates to `(_: _: {})`, leaving only
   `tags`/`canonical`/`name`. This repository declares one always-true identity tag
   (`dictyonos`); real upstream tags are left off because they pull in
   kexec/ownerboot/initrd machinery Asterinas cannot use.
4. **sixos' s6-rc patches target nixpkgs 24.05.** Building against newer nixpkgs
   fails with `2 out of 7 hunks FAILED` in
   `0009-add-OLDSTATE_UNPROPAGATED_RESTART.patch`. `nixpkgs-sixos` is pinned to
   `nixos-24.05`; Lix comes from a separate `nixos-26.05` input.
5. **Longruns must use `six.mkFunnel`.** `six.mkService { type = "longrun"; ... }`
   emits `up`/`down`, but `s6-rc-compile` requires `run`; only `mkFunnel`/`mkLogger`
   produce it.
6. **Asterinas does not parse the baud suffix on `console=`.**
   `console=ttyS0,115200n8` is rejected (`console not found, falling back to
   tty0`), sending userspace output to a nonexistent framebuffer. Plain
   `console=ttyS0` is required.
7. **`fs.protected_hardlinks` blocks hardlinking the store.** Manual assembly with
   `cp -al` fails with `EPERM`; building inside the sandbox (`rootfs.nix`) avoids
   this.
8. **Asterinas cannot bind an IPv4 wildcard address.** `bind()` resolves its
   argument in the local routing table
   (`kernel/core/src/net/route/mod.rs:lookup_local_iface`) and returns
   `EADDRNOTAVAIL` for anything other than a local address, including `0.0.0.0` and
   `::`. Plain dropbear `-p 22` selects the IPv6 wildcard from getaddrinfo, fails on
   `IPV6_V6ONLY` and `bind(::)`, and exits with "No listening ports available"
   without trying IPv4. The `ssh` service waits up to 60 s for a routable IPv4
   address and binds it plus `127.0.0.1:22` (Asterinas does not hairpin connections
   to a non-loopback local address), falling back to loopback only if no address
   appears.
9. **dropbear validates the login shell through `/etc/shells`.** Without the file,
   glibc's `getusershell(3)` falls back to "/bin/sh,/bin/csh"; root's shell in a
   sixos-generated `passwd` is a store path, so logins fail with "User 'root' has
   invalid shell, rejected" even when the key is accepted. `rootfs.nix` writes
   `/etc/shells` from `passwd`.
10. **sixos' generated `finish.user` scripts use `-Ws4`.** `execlineb -W -s 4`
    requires four positional parameters, so every restart of a dying service logs
    `execlineb: fatal: too few arguments: expecting at least 4 but got 3`. This is
    a symptom of a service that keeps dying, not a separate fault.
11. **Asterinas does no background writeback and `sync(2)` is unusable here.**
    Dirty pages leave the guest only when something calls `syncfs()` on the owning
    filesystem. System-wide `sync` logs `block: failed to do Write on the device
    with error status: IoError` against the read-only system disk and does not
    reliably reach the state disk. The `sync` mount option is ignored because
    Asterinas' `PerMountFlags` has no `SYNCHRONOUS` bit. `sync -f /var` (syncfs on
    the state disk) works and returns 0; `state-sync` uses it.
12. **Nothing creates `/dev/ptmx`.** Asterinas' devpts keeps the master at
    `/dev/pts/ptmx` and expects a symlink, so `posix_openpt()` returns `ENOENT`
    until `/dev/ptmx` exists. The initramfs creates the link; otherwise every Lix
    build fails with `opening pseudoterminal master: No such file or directory`.
13. **Lix 2.94 cannot disable its seccomp filter at runtime.** `filter-syscalls`
    was removed in 2.90 and `setupSyscallFilter()` runs before every local build,
    so on a kernel without `seccomp(2)` a guest build fails with `unable to load
    seccomp BPF program: Function not implemented`. The meson option
    `-Dseccomp-sandboxing=disabled` disables it, which requires building Lix from
    source; `default.nix` does so.
14. **Asterinas writes ext2 xattrs that `e2fsck` rejects.** After a guest build,
    `debugfs` on the state disk reports `Extended attribute in inode 15 has a hash
    (0) which is invalid`, `i_blocks is 8, should be 16`, and `Block bitmap
    differences`, all in the directory overlayfs uses as its upper layer. The guest
    does not notice and files read back correctly. Do not run a repairing `e2fsck`
    on a state disk you want to keep.
15. **Limine cannot load the Asterinas kernel as built.** Three assumptions
    conflict: (1) cargo-osdk sets `e_machine` to EM_386 for QEMU's `-kernel`
    multiboot loader, but Limine determines ELF class from `e_machine` and would
    load the 64-bit kernel as 32-bit; (2) Limine's BIOS loader supplies a
    multiboot2 framebuffer tag and, without a framebuffer request, selects the EGA
    text buffer at `0xb8000`, causing Asterinas' framebuffer component to panic in
    `IoMem::acquire` (`AccessDenied`) because `IoMem` covers only PCI MMIO above
    low memory; (3) the kernel header marks ACPI_NEW (RSDP) as required, and Limine
    aborts with `multiboot2: XSDP requested but not found`. `boot-image.nix`
    patches a copy of the kernel ELF (`scripts/patch-boot-kernel.py`): it sets
    `e_machine` to EM_X86_64, replaces `.multiboot2_header` with a 48-byte header
    requesting an optional `1024x768x32` framebuffer, and drops the
    information-request and entry-address tags (Limine uses `e_entry` and still
    supplies memory map, command line, module, and bootloader-name tags). The
    direct-boot kernel derivation is unchanged; without an ACPI tag Asterinas falls
    back to `ScanBios` as under `-kernel`.
16. **Asterinas misidentifies transitional virtio-pci devices.**
    `VirtioPciModernTransport::new` maps device IDs at or below `0x1040` to
    `device_id - 0x1000`, applying the transitional-to-modern offset in the wrong
    direction: transitional block ID `0x1001` becomes `1` (network), the block
    driver does not bind, and `/dev/vda` is absent. The image is attached
    modern-only (`disable-legacy=on`, `disable-modern=off`), as in direct boot;
    SeaBIOS in QEMU 8.2.7 and 11.1.2 boots it, and Asterinas sees `/dev/vda` with
    `/dev/vda1` and `/dev/vda2`.

## Verifying

```sh
AUTO=1 nix run
```

The run boots the machine twice. The first boot checks `uname -a`, `/proc/version`,
`readlink /proc/1/exe`, `ps aux`, activation completion, `s6-svstat` and log tails
for every longrun, both disks, network configuration, `nix --version`, `nix eval`,
a write/`sync -f`/read-back round-trip on the state disk, a real build, and `nix
store add-file`. The host also checks a live ssh handshake and runs a command over
ssh.

The second boot starts a fresh machine on the same state disk and verifies that
`/var/persist-early`, `/var/persist-late`, and both store paths are present with
the same contents and that the dropbear host key matches. The host runs `e2fsck
-fn`, reads state without mounting via `debugfs`, and compares the host key from
`ssh-keyscan` across boots. `REBOOT-PERSISTENCE-OK` is printed only when all checks
pass.

Each boot ends with `poweroff -f`: the kernel writes 0x10 to the `isa-debug-exit`
port, QEMU exits 33, and the launcher treats that as a successful shutdown.
Transcripts are `./serial.log`, `./serial-boot2.log`, and `./serial.host.log`. A
captured run is in [ACCEPTANCE.md](ACCEPTANCE.md).

The same acceptance runs from the bootable disk image:

```sh
AUTO=1 nix run .#boot-image
```

QEMU receives no `-kernel`, `-initrd`, or `-append`. The transcript begins with
`Limine 12.5.2 (x86-64, BIOS)` and the two-entry menu, followed by
`multiboot2: Loading executable boot():/boot/kernel.elf`; stage1 logs `mounted
read-only system image from /dev/vda2 on /sysroot`. The SSH key is seeded on the
state disk. `AUTO=1 ROLLBACK=1 nix run .#boot-image` selects Limine's `dictyonos
(prevboot, rollback)` entry and boots `prevboot`.

Automatic rollback regression:

```sh
AUTO=1 GUARD=1 nix run
AUTO=1 GUARD=1 nix run .#boot-image
```

`GUARD=1` starts with a fresh state disk and runs three boots. The first boots a
good generation, then copies it to `/nix/store/dictyonos-broken-generation` with a
`bin/activate` that prints an error and exits 1 before s6-rc starts, and switches
`nextboot` to it. The second boot must select the broken generation, record
attempt 1 (`boot-attempts: booting unconfirmed ... (attempt 1)`), fail before s6,
and never run `boot-confirm`; the host stops the VM after the failure appears.
The third boot must find `boot-attempts=1` with `boot-attempts-for` pointing at
the broken generation, log `boot-attempts: rolling back to prevboot`, rewrite
`nextboot` to the good generation before clearing the count, confirm it, pass
ssh, and print `BOOT-GUARD-OK`. Final state must have `boot-attempts=0` with
`booted-generation` and `nextboot` naming the good generation. Transcripts are
`./serial-guard-setup.log`, `./serial-guard-broken.log`,
`./serial-guard-rollback.log`, and `./serial.host.log`; with `SERIAL_LOG` set they
default to `${SERIAL_LOG%.log}-guard-{setup,broken,rollback}.log`, and
`SERIAL_LOG_GUARD_SETUP`, `SERIAL_LOG_GUARD_BROKEN`, and
`SERIAL_LOG_GUARD_ROLLBACK` override them in both modes. `GUARD_FAIL_WAIT` (default
120 s) bounds the wait for the broken-generation error; `GUARD_BROKEN_SETTLE`
(default 5 s) delays host shutdown.

[.github/workflows/ci.yml](.github/workflows/ci.yml) builds `packages.bootImage`
and runs the direct acceptance on every push and pull request, then one boot with
`ROLLBACK=1` on the same state disk (expecting `prevboot`,
`./serial-rollback.log`). It repeats both runs from the image under
`image-acceptance/`, runs `GUARD=1` under `guard-direct/` and `guard-image/`, and
uploads all transcripts.

Release verification goes further: `./scripts/smoke-bundle.sh` accepts the qemu
archive (unpacked and booted with its `start.sh`) and the zstd-compressed bootable
image (decompressed and booted in image mode with `run-vm.sh`). Both wait for
ssh, run a command in the guest (`uname`, PID 1, and a marker), and require the
machine to power off through the launcher.
[.github/workflows/release.yml](.github/workflows/release.yml) runs it on both
artifacts before publishing.

Release artifacts can be verified with [docs/VERIFY-RELEASE.md](docs/VERIFY-RELEASE.md):
`sha256sum -c SHA256SUMS`, verify the keyless cosign signature over `SHA256SUMS`
with `SHA256SUMS.sigstore.json`, and compare `BUILD-INFO` store paths and source
revision with a local rebuild.

## Known limitations

* The guest has no toolchain of its own: builds needing a compiler must fetch one
  from a binary cache, and the store upper layer and `/var` share the same 512 MiB
  state disk.
* `uname -a` reports `Linux 5.13.0` by design: Asterinas advertises a Linux ABI.
  `/proc/version` identifies the actual kernel and Rust compiler.
* Syscall 334 (`rseq`) is unimplemented and logged once per process start; glibc
  handles `ENOSYS`.
* **No INET wildcard bind** (gotcha 8): services that need all interfaces must
  enumerate their addresses.
* **State-disk durability runs on a 30-second timer.** Asterinas does no
  background writeback (gotcha 11), so `state-sync` commits `/var`; writes from
  the last half minute before VM termination are lost, including newly built store
  paths.
* **The bootable image is BIOS-only.** It boots through SeaBIOS and Limine's BIOS
  build; there is no UEFI/ESP entry. Direct kernel boot remains the default.
* **Image-mode SSH keys come from the state disk.** The image command line is
  stored in `limine.conf` and cannot carry the launcher key, so the launcher
  rewrites `/root/.ssh/authorized_keys` on `/dev/vdb` before boot. A state disk
  used only for direct boots does not have that file.
* **A repairing `e2fsck` would damage the state disk** (gotcha 14). Acceptance
  only runs `e2fsck -fn`.
* **Automatic rollback needs a usable fallback.** A fresh state disk has no
  `prevboot` and no confirmed `booted-generation`; if its first candidate is the
  image configuration, stage1 keeps retrying. A generation is recorded as booted
  when it reaches `boot-confirm`, so failures after confirmation (for example, a
  longrun dying later) are not detected. `dictyonos.rollback=1` remains available
  for manual rollback in direct mode, and Limine's `dictyonos (prevboot, rollback)`
  entry does the same in image mode (`ROLLBACK=1` selects it in AUTO mode).

## License & upstream credits

The glue layer in this repository (`flake.nix`, `default.nix`, `kernel.nix`,
`vendor.nix`, `initramfs.nix`, `rootfs.nix`, `stage1-init.sh`, and `scripts/`) is
licensed under the **Mozilla Public License 2.0** (`LICENSE`), matching Asterinas.

It consumes, but does not modify or redistribute, the following upstream projects.
Their licenses apply to them, not to this repository:

| upstream | license | notes |
| --- | --- | --- |
| [Asterinas](https://github.com/asterinas/asterinas) | MPL-2.0 | kernel; referenced by revision via the `asterinas` input and built locally by `kernel.nix` |
| [sixos](https://codeberg.org/amjoseph/sixos) | GPL-3.0-only (see its `COPYING.GPL3-ONLY`) | s6-based service layer |
| [infuse.nix](https://codeberg.org/amjoseph/infuse.nix) | GPL-3.0 (per its repository) | attribute-set combinators sixos is built on |
| [Lix](https://lix.systems/) | LGPL-2.1 | package manager; built from source without seccomp support (gotcha 13) |
| [dropbear](https://matt.ucc.asn.au/dropbear/dropbear.html) | MIT | ssh server |
| [nixpkgs](https://github.com/NixOS/nixpkgs) | MIT | package definitions |
| [skarnet s6 / s6-rc / s6-linux-init](https://skarnet.org/software/) | ISC | process supervision, pulled in through sixos |

Because sixos and infuse.nix are fetched as build inputs at their revisions,
anyone redistributing a built dictyonos image redistributes GPL-3.0 binaries and
must comply with those terms.
