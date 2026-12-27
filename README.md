# dictyonos

[**English**](README.md) | [简体中文](README.zh-CN.md)

<p align="center">
  <img src="assets/logo.png" alt="" width="200">
</p>

A bootable QEMU machine that fuses three upstream projects:

| layer | upstream | role |
| --- | --- | --- |
| kernel | [Asterinas](https://github.com/asterinas/asterinas) | Safe-Rust framekernel, Linux-ABI compatible |
| init + userland | [sixos](https://codeberg.org/amjoseph/sixos) + [infuse.nix](https://codeberg.org/amjoseph/infuse.nix) | `s6` / `s6-rc` instead of systemd; infuse combinators instead of the NixOS module system |
| package manager | [Lix](https://lix.systems/) | the system-default `nix` |

`nix run` builds all of it from source and boots it. You get a root shell on the
serial console, `s6-svscan` as PID 1 and dropbear on port 22. Inside the guest,
`nix` is Lix and `/nix/store` is writable: the machine can build and add store
paths, and they are still there after a reboot.

None of the three upstream trees is modified. This repository is glue: Nix
expressions, one early-boot shell script, one launcher script.

## Why this stack

**This is a proof of concept, not a distribution.** It asks one narrow question:
can three independently evolving projects be woven into a system that boots, with
none of them forked? The answer so far is "yes, in QEMU". There is no
installer, no upgrade path, no security response process and no claim of
production readiness. A few pieces here exist only because an upstream has not
grown the feature yet; each is commented where it lives, and *Upstream gotchas*
below is effectively a to-do list for those upstreams.

What keeps the experiment tractable is that the glue stays thin: Asterinas,
sixos, infuse.nix and Lix are consumed at pinned revisions and patched nowhere.
Why these three, though? Not because each is interesting on its own, but because
they reinforce each other.

### A small trusted computing base, with memory safety where it counts

A conventional Linux system puts an enormous amount of code in harm's way: a C
kernel of tens of millions of lines, plus privileged daemons such as `systemd`,
`udev` and the original `nix-daemon`. Here the kernel is Asterinas'
framekernel, which confines `unsafe` to a small OSTD frame so that drivers and
kernel services are written in Safe Rust; above it, `s6-svscan` supervises the
machine with `fork`/`exec`, pipes and signals, and `s6-rc` reads a database
compiled at build time, so nothing parses configuration or talks to a bus at
runtime.

"Memory-safe distribution" would be an overclaim: busybox, `s6`, dropbear and
Lix are not memory-safe, and they run as root. The narrower claim is that the
*large* privileged component, the kernel, is the memory-safe one. For scale:
the kernel payload is 19.9 MB and its Nix closure is exactly itself, while the
userspace closure is 985.3 MB packed into a 596 MiB image.

### One mental model, from packages to services

NixOS has a seam in it. Packages are ordinary functions like `callPackage`,
overlays and `overrideAttrs`, but services live on the other side of a module
system with its own evaluation model, feeding systemd units with their own state
machine. Two mental models, one system, and a global option tree whose cost is
paid on every rebuild.

sixos removes the seam: a service *is* a derivation, a target *is* a bundle, and
both are composed with plain Nix and `infuse.nix` combinators. The whole graph
is compiled into an `s6-rc` database at build time. `default.nix` here is
under five hundred lines and defines every service the machine runs, ordering
included, with no module system and no `config`/`mkIf` indirection. A project
this small can hold its whole system in one file, and the build either produces
a coherent graph or fails.

### Low impedance between a young kernel and its userland

systemd is not merely large; it is entangled with Linux-specific behaviour:
cgroup hierarchies, mount propagation, netlink and udev events, a long tail of
syscalls and pseudo-filesystems. Reimplementing enough of that to satisfy it is
a serious burden for a kernel that is still growing its Linux ABI, and it is
precisely the burden Asterinas would otherwise have to carry.

`s6` asks for very little: `fork`, `exec`, signals, pipes, file
descriptors. Its supervisor tree is orthogonal POSIX primitives all the way
down. The fit is good enough that the service set here comes up within about a
second of guest time on a kernel with no `rseq`, no netlink, no ACPI (a poweroff
is a write to QEMU's `isa-debug-exit` port) and no working `kexec`. Where
Asterinas does have gaps they are shallow and
enumerable (it cannot bind an IPv4 wildcard address, which is gotcha 8), and that
is a far better failure mode than a service manager that hangs halfway
through boot.

### A plausible substrate for microVMs and confidential computing

Nothing in that direction is implemented here, so read this as a reason to care
about the shape of the stack rather than as a feature. A kernel whose `unsafe`
surface is small enough to audit, and eventually to verify, is the right trusted
computing base for a confidential-computing guest (Intel TDX, AMD SEV-SNP),
where the guest kernel is part of what gets measured and attested. A supervision
tree built out of `fork`/`exec` and signals, with no daemon bus and no
interpreted configuration, gives the short deterministic cold start a
serverless microVM is judged on. And content-addressed closures are how an
immutable node says what it is running. Put those together with a read-only
system image and a small writable state disk and the shape of a disposable,
measurable guest is already visible.

## Boot flow

There are two ways in, sharing the same kernel, initramfs and root filesystem:

* **Direct kernel boot** (the default, `nix run`): QEMU is handed the kernel with
  `-kernel`, the initramfs with `-initrd`, and the rootfs as a read-only ext2
  disk on `/dev/vda`. No bootloader is involved.
* **Bootable image** (`nix run .#boot-image`): QEMU gets only a raw disk image.
  SeaBIOS boots Limine from the image's FAT boot partition, Limine reads
  `limine.conf` and loads a multiboot2 copy of the kernel and the initramfs, and
  passes a command line with `root=/dev/vda2`; stage1 then mounts partition 2 of
  that same image as the read-only root. The image is built by
  `packages.bootImage` (see below).

```
QEMU  direct: -kernel + -initrd + -append, read-only vda + rw vdb    no GRUB, no kexec
  or  image : raw disk as read-only vda (p1 FAT boot, p2 ext2 root); no -kernel
  |  image path: SeaBIOS -> Limine (BIOS) -> multiboot2 -> the same kernel and initrd
  v
Asterinas kernel
  |  unpacks initramfs.cpio.gz, runs /init as PID 1
  v
[dictyonos-init]                                 initramfs.nix + stage1-init.sh
  |  mount proc / sys / devtmpfs, link /dev/ptmx
  |  mount -t ext2 -o ro <root=> -> /sysroot     /dev/vda (direct) or /dev/vda2 (image): configuration + store
  |  mount -t ext2 -o rw /dev/vdb -> /var        the writable state disk
  |  bind /var/nix-var over /nix/var             nextboot/prevboot live there
  |  overlay /nix/store: lower = vda, upper = /var/nix-store-upper
  |  read /var/lib/dictyonos: booted-generation, boot-attempts,
  |    boot-attempts-for, boot-candidate (boot guard)
  |  pick a configuration: with dictyonos.rollback=1 prevboot, then
  |    booted-generation, then nextboot; otherwise nextboot if usable, else
  |    configuration= from /proc/cmdline (usable = /nix/store, no .., boot/init,
  |    executable bin/activate). An unconfirmed candidate gets one attempt; the next boot
  |    falls back prevboot -> booted-generation -> configuration=, rewriting
  |    nextboot before clearing the attempt
  |  record the chosen generation in boot-candidate; export init= and
  |    configuration= so rc.init activates it
  |  mount --move /proc /sys /dev into /sysroot
  |  switch_root /sysroot <chosen>/boot/init
  v
s6-linux-init                                    mounts tmpfs /run, unpacks its cpio,
  |                                              dumps the kernel environment (with
  |                                              the chosen init/configuration) into /run/boot
  v
s6-svscan                                        long-lived PID 1
  |  rc.init -> <chosen>/bin/activate -> s6-rc-init + s6-rc change default
  v
s6-rc services: set-hostname, mounts.{proc,sys,dev.pts,dev.shm,tmp,""}, net-dhcp,
                state-sync, lix-daemon(+log), ssh(+log), boot-confirm
  + s6-linux-init-early-getty on ttyS0            interactive root shell
```

### Why not ownerboot / kexec?

sixos normally boots through `ownerboot`, which hands the new system to the
kernel with `kexec`. Asterinas does not implement `kexec`, so that path is
unusable here. Instead the sixos *configuration closure*, the same derivation
`mkConfiguration` produces and normally feeds to kexec, is shipped as the
root filesystem and booted either with QEMU's direct kernel boot (the default)
or from the self-bootable disk image, whose Limine multiboot2 entries run the
same kernel and initramfs; both avoid kexec, and the image path needs the
kernel-copy patch described in gotcha 15. sixos itself is untouched: its own
`boot/kernel-params` file already supplies the `configuration=` parameter that
`rc.init` knows how to consume.

## Layout

```
flake.nix                      inputs, packages, apps
default.nix                    the sixos site + Lix system profile + kernel/initramfs wiring
kernel.nix                     the Asterinas kernel, as a pure derivation
vendor.nix                     the cargo vendor FOD + the offline .cargo/config.toml
initramfs.nix                  builds the stage-1 cpio.gz (static busybox + /init)
stage1-init.sh                 the stage-1 /init itself
rootfs.nix                     pure derivation that emits rootfs.ext2
boot-image.nix                 assembles the self-bootable disk image (Limine + multiboot2 + rootfs)
scripts/run-vm.sh              boots the result under QEMU
scripts/make-bootable-image.sh builds packages.bootImage and prints the image path
scripts/patch-boot-kernel.py   patches the kernel copy embedded in that image for Limine
scripts/dictyonos-switch       records which configuration the next boot starts
scripts/merge-cargo-locks.py   merges the three Cargo.lock files the build needs
scripts/vendor-git-deps.py     rewrites vendored git dependencies into path deps
```

## Quick start

```sh
git clone https://github.com/LinTrau/dictyonos
cd dictyonos
nix run                       # builds kernel + initramfs + rootfs, then boots QEMU
```

To boot the self-bootable disk image instead, build and launch
`packages.bootImage`:

```sh
nix run .#boot-image          # SeaBIOS -> Limine -> multiboot2; no host -kernel
```

Full installation, upgrade, rollback and recovery details: [docs/INSTALL.md](docs/INSTALL.md).

Without a cache the first build compiles the Asterinas kernel, builds Lix from
source (gotcha 13) and packs a 596 MiB ext2 image, all inside the Nix sandbox:
give it a few minutes. CI pushes those outputs to
[`dictyonos.cachix.org`](https://dictyonos.cachix.org), which the flake declares
in `nixConfig`, so a machine that trusts flake configuration substitutes them
instead:

```sh
nix run --accept-flake-config
```

Nix ignores a flake's `nixConfig` unless `accept-flake-config` is on (a warning
says so), which is what keeps the cache opt-in rather than something a flake can
push on you. On a multi-user install where you are not a trusted user, Nix also
refuses to take the signing key from the flake; add
`dictyonos.cachix.org-1:IRpGeZZJpVtQ7uPSCYKHbhz012v62JVyFwFH5ZSbSh8=` to
`trusted-public-keys` in `/etc/nix/nix.conf` as root in that case.

Afterwards:

```sh
ssh -i .dictyonos-vm/id_ed25519 -p 2222 root@127.0.0.1    # key is generated by the launcher
```

The store in the guest is writable, so a recipe can be built there:

```sh
nix build --no-link --print-out-paths --expr 'derivation { name = "hi";
  system = "x86_64-linux"; builder = "/bin/sh"; args = [ "-c" "echo hi > $out" ]; }'
```

### Flake outputs (`x86_64-linux`)

| output | what |
| --- | --- |
| `packages.default` / `packages.rootfs` | the standard ext2 root filesystem image (ssh + Lix daemon + DHCP) |
| `packages.rootfs-minimal` | the serial-only ext2 image: no ssh, DHCP, Lix or iproute2 (395 MiB vs 596 MiB) |
| `packages.rootfs-dev` | the standard image plus a GNU userland (bash, coreutils, grep, tar, gzip, curl) on `PATH` |
| `packages.kernel` | the Asterinas kernel ELF (`asterinas-osdk-bin.elf`) |
| `packages.system-minimal` / `packages.system-dev` | the sixos configurations behind those two profiles |
| `packages.system` | the sixos top-level configuration derivation |
| `packages.initramfs` | the stage-1 `initramfs.cpio.gz` |
| `packages.bootImage` | the 661 MiB default raw disk image: MBR, a dynamically sized FAT32 boot partition (minimum 64 MiB; 64 MiB in the default build) with Limine + multiboot2 kernel copy + initrd, and the ext2 rootfs as partition 2 |
| `apps.default` | one-shot QEMU launcher |
| `apps.boot-image` | the same launcher in image mode: attaches the image instead of passing `-kernel`/`-initrd`/`-append` |
| `devShells.kernel` | the Asterinas toolchain (Rust nightly + OSDK prerequisites) |

### Running the VM

```sh
nix run                                  # interactive serial console
AUTO=1 nix run                           # the acceptance: two boots, then exit
AUTO=1 BOOT2=0 nix run                   # only the first of the two boots
AUTO=1 GUARD=1 nix run                   # automatic-rollback regression, direct boot
EPHEMERAL=1 nix run                      # throw the state disk away first
NET=0 nix run                            # boot without a NIC (and without ssh)
SSH_PORT=2200 nix run                    # forward a different host port
TIMEOUT=300 nix run                      # give up after N seconds
MEM=16G SMP=4 nix run                    # more resources
nix run .#boot-image                     # interactive, booted from the disk image
AUTO=1 nix run .#boot-image             # the same acceptance, booted from the image
AUTO=1 GUARD=1 nix run .#boot-image     # automatic-rollback regression, image boot
DICTYONOS_BOOT_IMAGE=img ./scripts/run-vm.sh   # launch an existing disk image
```

Useful environment variables: `DICTYONOS_KERNEL_ELF`, `DICTYONOS_ROOTFS`,
`DICTYONOS_INITRAMFS`, `DICTYONOS_CONFIG`, `DICTYONOS_STATE`,
`DICTYONOS_WORKDIR`, `DICTYONOS_BOOT_IMAGE` (alias `IMAGE`), `CMDLINE`, `NET`, `MEM`, `SMP`, `CPU`,
`TIMEOUT`, `QEMU_BIN`, `ENABLE_KVM`, `AUTO`, `AUTO_WAIT`, `BOOT2`, `GUARD`,
`GUARD_FAIL_WAIT`, `GUARD_BROKEN_SETTLE`, `STEP_WAIT`, `HALT_WAIT`, `EPHEMERAL`, `ROLLBACK`,
`SERIAL_LOG`, `SERIAL_LOG_BOOT2`, `SERIAL_LOG_HOST`, `SERIAL_LOG_GUARD_SETUP`,
`SERIAL_LOG_GUARD_BROKEN`, `SERIAL_LOG_GUARD_ROLLBACK`, `SSH_KEY`, `SSH_PORT`, `SSH_BIND`, `SSH_WAIT`.

`CMDLINE` is handy for debugging: appending `loglevel=info` to it restores
Asterinas' per-syscall trace. It applies to direct boot only; image mode prints
a warning and ignores it, because the image's command line is baked into
`limine.conf`. Direct boot stays the default. In image mode the launcher seeds
its throwaway SSH public key into `/root/.ssh/authorized_keys` on the state
disk instead of passing it on the command line, and `AUTO=1 ROLLBACK=1` makes
the launcher choose the `dictyonos (prevboot, rollback)` Limine menu entry
(entry 2) instead of appending `dictyonos.rollback=1` to a host-supplied command
line. In an interactive image-mode run, pick that entry in the Limine menu
yourself within its 5-second timeout.

`SSH_BIND` (default `127.0.0.1`) is the host address QEMU's user-mode port
forward binds and the address every host-side probe (port check, ssh,
`ssh-keyscan`, shutdown check) connects to, so the guest's root SSH is not
exposed to the LAN by default. It takes an IPv4 address or hostname; IPv6
literals are rejected. `SSH_BIND=0.0.0.0` binds all host interfaces while the
probes still connect to `127.0.0.1`. When `NET` is not 0 the port-in-use check
runs before the state disk is created or wiped (and before image mode seeds a
key), so a conflict cannot damage an existing state disk. In direct mode,
`ROLLBACK=1` is shorthand that appends `dictyonos.rollback=1` to the
launcher-built command line.

### The two disks

`/dev/vda` is the system image, attached with `readonly=on`. In direct mode it
is the whole ext2 rootfs; in image mode it is the raw disk image, with a FAT32
boot partition (p1, starting at 1 MiB) sized from the boot payload — 25%
headroom plus 8 MiB, rounded up to whole MiB, with a 64 MiB minimum, so it is
64 MiB in the default build and p1 ends at 65 MiB — and the ext2 rootfs as
partition 2 (p2), and stage1 mounts whichever device `root=` names (`/dev/vda`
direct, `/dev/vda2` image).
It is a content-addressed, shareable artifact, so ideally nothing writes to it. One
directory cannot avoid being written to, though: `/nix/store` is where Lix puts
everything it builds or fetches, and a store that cannot be written to makes the
guest a read-only appliance. So stage1 mounts an overlayfs there: `/dev/vda`'s
store (partition 2 in image mode) is the lower layer and `/var/nix-store-upper`, which lives on the state
disk described below, is the upper one. `nix store add-file` and `nix build`
in the guest land in the upper layer, and everything else on `/dev/vda` stays
read-only. If the mount fails, stage1 falls back to a read-only bind-mount, says
so on the console and boots anyway.

`/dev/vdb` is a 512 MiB ext2 state disk, created on first run under
`${DICTYONOS_WORKDIR:-$PWD/.dictyonos-vm}/state.ext2` and reused afterwards;
`EPHEMERAL=1` replaces it with a blank one. stage1 grafts it over `/var` and
binds `/var/nix-var` over `/nix/var`, so the Lix database, profiles and the
daemon socket have somewhere to live. The store's upper layer shares this disk,
which is the practical ceiling on what can be built inside the guest. Nothing
outside `.dictyonos-vm/` is touched.

Asterinas never writes dirty pages back on its own (gotcha 11), so a small
`state-sync` service commits `/var` with `sync -f` every 30 seconds. That is
what makes the disk reusable: without it, its contents evaporate when the VM
dies.

### Switching generations

The image carries one configuration, and `configuration=` on the kernel command
line is how stage1 finds it. A state disk can carry another choice: stage1 reads
`/nix/var/nix/profiles/nextboot`, which lives on `/dev/vdb`, before it falls
back to the command line, so a configuration recorded there decides the next
boot.

`dictyonos-switch` records one and picks a rollback target: the confirmed
`booted-generation` if there is one, otherwise the running
`/run/current-system`, otherwise the current `nextboot`. It also resets
`boot-attempts` (and removes `boot-attempts-for`) so the new choice starts
with a clean attempt:

```sh
dictyonos-switch /nix/store/<new-configuration>
# next boot: /nix/store/<new-configuration>
# go back : boot with dictyonos.rollback=1 (/nix/store/<previous>)
```

Booting with `dictyonos.rollback=1` starts `prevboot` instead (falling back to
`booted-generation`, then `nextboot`, then the command-line configuration if
`prevboot` is unusable). In practice that means handing the whole command line
to the launcher, because it is the launcher that writes it:

```sh
CONFIG="$(nix build --no-link --print-out-paths .#system)"
CMDLINE="$(cat "$CONFIG/boot/kernel-params") dictyonos.rollback=1" nix run
```

A candidate is usable only when it is a path under `/nix/store`, contains no
`..`, and has `boot/init` and an executable `bin/activate`, so a profile left
behind by a different image falls through instead of stopping the boot. The
switch is not hot: nothing restarts now, and the machine keeps running what it
booted until it is rebooted.

Automatic rollback is built on files in `/var/lib/dictyonos` on the state disk:
`booted-generation` names the configuration whose boot was confirmed,
`boot-attempts` counts how many times a selected candidate generation has been
started without a confirmation, `boot-attempts-for` records which candidate
that count belongs to, and `boot-candidate` is the path stage1 selected for the
current boot. Stage1's candidate is `nextboot` when that profile is usable,
otherwise the `configuration=` from the command line. A confirmed candidate
(matching `booted-generation`) is never counted and resets any leftover count.
When the candidate differs from `boot-attempts-for` with a non-zero count,
stage1 resets the count before interpreting it. Otherwise the candidate gets
one attempt: stage1 persists `boot-attempts=1` and
`boot-attempts-for=<candidate>` atomically before handing off. If that boot
never reaches `boot-confirm`, the following boot sees the still-unconfirmed
candidate and its count, logs `boot-attempts: rolling back to prevboot`, and
falls back to `prevboot`; if `prevboot` is missing or unusable it tries the
confirmed `booted-generation`, then the `configuration=` from the kernel
command line (in image mode the image's own configuration). Before clearing
`boot-attempts` it atomically rewrites `nextboot` to the fallback, so a power
loss in between cannot leave the broken generation selected with a zero count;
if that rewrite fails the count is kept and the rollback is retried next boot.
If no usable fallback distinct from the candidate exists (for example a fresh
state disk whose candidate is already the image's configuration), stage1 keeps
retrying the candidate and logs that. Automatic rollback therefore happens on
the boot after ONE unconfirmed attempt, not after two failed boots.

`boot-confirm` is a oneshot ordered after `state-sync`, `lix-daemon` and `ssh`.
It reads `boot-candidate` (falling back to `/run/current-system` if missing),
validates it (`/nix/store` path, no `..`, `boot/init`, executable
`bin/activate`) and that `/run/current-system` exists, then confirms only
after the dependencies are actually ready: `state-sync` is up; when Lix is
present it waits up to 30 s for `lix-daemon` to be up with its socket and
answer `nix store ping --store daemon` (5 s timeout), then runs
`nix eval --expr '1 + 1'` under a 10 s timeout and expects `2`; when ssh is
present `sshRun` writes `/run/dropbear.ready` atomically after host-key setup
and the IPv4 wait, and `boot-confirm` waits up to 120 s for that marker, the
`ssh` service up, a process named `dropbear`, and a loopback TCP banner
beginning `SSH-2.0-`. The whole oneshot has a 180 s `timeout-up` budget
(30 + 10 + 120). Once those pass it records the candidate in
`booted-generation`, resets `boot-attempts` to 0, removes `boot-attempts-for`,
and commits `/var`.

`dictyonos.rollback=1` still works and takes priority: it boots `prevboot`,
then the confirmed `booted-generation`, then `nextboot`, then the
`configuration=` from the command line, without consulting the guard, and the
confirmation oneshot records whichever was selected as the booted generation.
Stage1 writes the chosen path to `boot-candidate` and exports `init` and
`configuration` before `switch_root`, so s6-linux-init's `/run/boot`
environment dump makes `rc.init` activate the selected configuration rather
than the one baked into the kernel command line.

### Without flakes

`default.nix` and `rootfs.nix` take every source as an explicit argument, so
they work with `nix-build` too. In practice the flake is the supported entry
point.

## The kernel derivation

`cargo osdk build` normally wants a network: it resolves crates.io and `git`
dependencies at build time. `packages.kernel` (`kernel.nix`) turns the whole
thing into a pure derivation, so a fresh checkout really does build with one
`nix build`:

* **Every dependency is vendored up front.** Asterinas builds itself with
  `-Zbuild-std`, so three lock files matter: `Cargo.lock` from the Asterinas
  tree, `osdk/Cargo.lock`, and rust-src's own `library/Cargo.lock`.
  `scripts/merge-cargo-locks.py` merges their `[[package]]` blocks into one
  lock file, de-duplicated on `(name, version, source)` (a workspace-local
  entry without `source` never shadows an external crate of the same name and
  version), which `rustPlatform.fetchCargoVendor` turns into a fixed-output
  derivation (`vendor.nix`), offline `.cargo/config.toml` included.
* **Git dependencies become path dependencies.** `scripts/vendor-git-deps.py`
  rewrites any `git = ...` dependency in `Cargo.toml` whose crate is present
  in the vendor tree (`source-git-*` directories) into a `path = ...` entry:
  it matches renamed dependencies by their `package = "..."` name, and handles
  multi-line tables with `rev`/`tag`/`branch` anywhere, including as the last
  item, stripping that pin. Cargo refuses to resolve a replaced git source
  without a lock file, and `cargo-osdk` regenerates its base crate (a fresh
  workspace, no lock) on every build. Those vendored crates are also why
  `kernel.nix` copies them and relaxes any `#![deny(missing_docs)]` (as in
  `smoltcp`): cargo only passes `--cap-lints=allow` to non-path dependencies.
* **The build runs in Asterinas' own package set**, with its overlay applied:
  that is what supplies the matching Rust nightly and the prebuilt Linux vDSOs
  the kernel embeds (`VDSO_LIBRARY_DIR`). `OSDK_LOCAL_DEV=1` is set, so
  `cargo-osdk` is built and used from the same tree and emits paths that are
  still valid for the build.

**If you change any lock file, you must re-pin the vendor hash.** A fixed-output
derivation's store path is a function of its hash and name only, so a stale
`vendorHash` in `vendor.nix` silently reuses the old vendor tree. To
re-capture it, set the hash to `sha256-AAAA...`, build, and copy the `got:`
value out of the error.

### Privacy: redacted build metadata

Asterinas bakes the compiling user and host into `/proc/version`.
`cargo-osdk` sets `OSDK_BUILD_USERNAME` / `OSDK_BUILD_HOSTNAME` from
`whoami` for the `cargo` child it spawns, so the only way to override them
without patching upstream is a `cargo` shim earlier on `PATH`. `kernel.nix`
installs one, so the result always reads:

```
Linux version 5.13.0 (dictyonos@builder) (rustc ...) #1 SMP ...
```

and the build fails outright if the compiling user or host leaks through. The
shim also remaps the toolchain and vendor store paths out of the ELF's debug
info: without that, Nix's reference scanner follows them and drags a 4 GiB
closure into the image instead of a 20 MB one.

## Configuration choices that matter

* **The Nix sandbox is off.** Asterinas does not implement the full namespace
  set a strict sandbox needs, and it has no page-cache pressure reclaim yet, so
  the generated `/etc/nix/nix.conf` contains `sandbox = false`. Lix still
  wants a seccomp filter around every build, which Asterinas cannot provide, so
  the image's Lix is built with `-Dseccomp-sandboxing=disabled` (gotcha 13).
* **No `mdevd` / `udev`.** Asterinas provides `devtmpfs`, so `/dev` is
  populated by the kernel. Nothing waits on netlink hotplug events.
* **`mounts.proc`, `mounts.sys` and `mounts.""` are empty bundles.** The
  initramfs already moved a live `/proc` and `/sys` into the new root, so
  re-mounting them would fail with `EBUSY`; `/` cannot be remounted
  read-write either, because the system disk is read-only on purpose. The
  bundles exist only so the after-references other targets make still resolve.
* **The first-boot activation branch is pre-empted.** `rootfs.nix` pre-creates
  the `/etc`, `/bin/sh` and `/usr/bin/env` links that activation would create,
  with the exact targets its `readlink` comparisons test for, so its linkify
  pass is skipped on a read-only root. Gotcha 1 explains why that matters.
* **There is no getty target.** `s6-linux-init-maker -G` (derived by sixos from
  `boot.kernel.console`) already supervises a getty on `ttyS0`. A second one
  cannot take the controlling terminal and fails with
  `TIOCSCTTY: Operation not permitted`.
* **`net-dhcp` is best-effort.** It brings every non-`lo` interface up and
  runs `udhcpc` under a timeout, but every step is guarded and it always exits
  0, so a missing or unsupported NIC cannot stall the boot. It also seeds
  `/etc/resolv.conf` (a symlink into the tmpfs-backed `/run`, because `/etc`
  itself is read-only) with the QEMU user-mode resolver.
* **`ssh` is public-key only.** The launcher generates a throwaway keypair,
  passes the public half on the kernel command line, and the service writes it
  to `/root/.ssh/authorized_keys` on the state disk; image mode seeds the same
  file before boot. Both writers (image-mode seeding in the launcher and
  `sshRun`) leave a single managed line tagged `dictyonos-managed` (legacy
  `dictyonos` lines are replaced), preserve user-installed keys, and keep
  `authorized_keys` at mode 0600. dropbear runs with
  `-s`, so password logins are off by construction; it waits up to 60 s for a
  routable NIC address, binds that address plus `127.0.0.1:22`, and falls back
  to loopback only if no address appears (gotcha 8).
* **Profiles are derived from one composition, not copied.** `default.nix`
  takes `profile = "minimal" | "rootfs" | "dev"`. The `minimal` profile drops
  ssh, DHCP, Lix and iproute2; because sixos' generated `activate`/`nextboot`
  scripts hard-reference `${pkgs.nix}`, `default.nix` swaps `nix`/`nix-store`
  for tiny shims so Lix's ~132 MiB closure stays out. The system closure falls
  from 343.6 MiB to 210.1 MiB and the image from 596 MiB to 395 MiB;
  `rootfs-dev` adds a GNU userland that is mostly already in the closure
  (system closure 344.1 MiB instead of 343.6 MiB). `rootfs.nix` only links `/etc/nix/nix.conf` and
  `/etc/iproute2` when the selected profile has them, and pre-creates an empty
  `/etc/iproute2` otherwise so sixos' linkify pass stays a no-op.
* **Service logs are rotated and bounded.** `ssh`, `lix-daemon` and
  `state-sync` use explicit `s6-log` loggers (`s1000000 n5 S5000000 t`) under
  `/var/log/<service>`: the current file rotates at ~1 MiB, at most 5 archives
  and 5 MiB of archives are kept, and every line gets a TAI64N timestamp. One
  service therefore holds at most ~6 MiB (3 services: 18 MiB) on the 512 MiB
  state disk. Loggers deliberately run without `-b`, so a full disk cannot
  block a service; if the log directory is not writable at startup the logger
  forwards the stream to the console (`s6-cat`) instead of exiting in a loop.
* **`has-hwclock` is on.** Asterinas has no RTC, so the tag is not literally
  true, but it makes sixos install its real `hwclock` oneshot (whose scripts end
  in `|| true`) instead of the *file-backed* fake one, which `redirfd`s state
  into `/etc` and would therefore spin on a read-only root.

## Upstream gotchas found the hard way

1. **sixos' `activate` can abort silently, and then nothing works.** It runs
   under `set -e`, and its `linkify` pass writes to `$RWMOUNT/<path>`, where
   `$RWMOUNT` is set *only* by the first-boot branch, so on a read-only root
   any failed `ln -sfT` kills activation before `s6-rc-init` ever runs. The
   machine still boots into the `s6-linux-init` *early getty*, which looks like
   a working serial console with no services. Every link activation touches has
   to already exist or resolve; `rootfs.nix` fails the build if one of its own
   links dangles.
2. **Lix refuses to run on a store that is not a mount point.**
   `LocalStore::makeStoreWritable` issues
   `mount(NULL, /nix/store, none, MS_REMOUNT | MS_BIND, 0)` whenever `statvfs`
   reports `ST_RDONLY`, and the kernel answers `EINVAL` unless the target is
   the root of a mount. The overlay solves this on the way up; the read-only
   fallback keeps the old self-bind-mount for it. `/nix/store/.links` also has
   to exist, because `LocalStore`'s constructor creates it unconditionally, even
   for a pure `nix eval`.
3. **sixos `apply-tags` erases the host when no tag is active.**
   `lib.composeManyExtensions []` evaluates to `(_: _: {})`, so with an empty
   tag set the host collapses to just `tags`/`canonical`/`name`. This
   repository declares one always-true identity tag (`dictyonos`) purely to keep
   the host alive; every real upstream tag is deliberately left off because each
   one drags in kexec/ownerboot/initrd machinery Asterinas cannot use.
4. **sixos' s6-rc patch series only applies to nixpkgs 24.05.** Building sixos
   against a newer nixpkgs fails with `2 out of 7 hunks FAILED` in
   `0009-add-OLDSTATE_UNPROPAGATED_RESTART.patch`. `nixpkgs-sixos` is therefore
   pinned to `nixos-24.05`, and Lix comes from a second (`nixos-26.05`) input.
5. **Longruns must use `six.mkFunnel`.** `six.mkService { type = "longrun"; ... }`
   emits `up`/`down`, but `s6-rc-compile` wants `run`; only `mkFunnel`/
   `mkLogger` produce it.
6. **Asterinas does not parse the baud suffix on `console=`.**
   `console=ttyS0,115200n8` is rejected (`console not found, falling back to
   tty0`), which silently sends all userspace output to a framebuffer that does
   not exist. Plain `console=ttyS0` is required.
7. **`fs.protected_hardlinks` blocks hardlinking the store.** Anyone assembling
   the image by hand with `cp -al` hits `EPERM`. Building it inside the
   sandbox (as `rootfs.nix` does) sidesteps this entirely.
8. **Asterinas cannot bind an IPv4 wildcard address.** `bind()` resolves its
   argument in a local routing table
   (`kernel/core/src/net/route/mod.rs:lookup_local_iface`) and answers
   `EADDRNOTAVAIL` for anything that is not a local address, `0.0.0.0` and `::`
   included, so the usual `listen(0.0.0.0:22)` cannot work at all. A plain
   dropbear `-p 22` is worse: it takes the IPv6 wildcard from getaddrinfo, fails
   on `IPV6_V6ONLY` and `bind(::)`, and exits with "No listening ports
   available" without ever trying IPv4. The `ssh` service therefore waits up to
  60 s for the NIC to have a routable IPv4 address and binds that address plus
  `127.0.0.1:22` (Asterinas does not hairpin connections to a non-loopback
  local address), falling back to loopback-only if none appears.
9. **dropbear validates the login shell through `/etc/shells`.** With the file
   absent glibc's `getusershell(3)` falls back to "/bin/sh,/bin/csh", and
   root's shell in a sixos-generated `passwd` is a store path, so every login is
   refused with "User 'root' has invalid shell, rejected" even though the key
   was accepted. `rootfs.nix` writes `/etc/shells` from `passwd` itself.
10. **sixos' generated `finish.user` scripts carry `-Ws4`.** `execlineb -W -s 4`
    demands four positional parameters, so every restart of a dying service
    prints `execlineb: fatal: too few arguments: expecting at least 4 but got 3`
    on the console. It is a symptom, not a cause: fix the service that keeps
    dying and the noise stops.
11. **Asterinas does no background writeback, and `sync(2)` is unusable here.**
    Dirty pages leave the guest only when something calls `syncfs()` on the
    filesystem that owns them. The system-wide `sync` logs
    `block: failed to do Write on the device with error status: IoError`
    against the read-only system disk and does not reliably reach the state disk;
    the `sync` *mount option* is dropped on the floor, because Asterinas'
    `PerMountFlags` has no `SYNCHRONOUS` bit. `sync -f /var` (syncfs on the
    state disk) works and returns 0, which is what `state-sync` uses.
12. **Nothing creates `/dev/ptmx`.** Asterinas' devpts keeps the multiplexing
    master at `/dev/pts/ptmx` and expects a symlink (its own source says so), so
    `posix_openpt()` answers `ENOENT` until `/dev/ptmx` exists. The initramfs
    creates that link, or every Lix build dies with
    `opening pseudoterminal master: No such file or directory`.
13. **Lix 2.94 has no way to switch off its seccomp filter at runtime.** The
    `filter-syscalls` option was removed in 2.90, and `setupSyscallFilter()`
    runs unconditionally in front of every local build, so on a kernel without
    `seccomp(2)` a guest build dies with `unable to load seccomp BPF program:
    Function not implemented`. The way out is the library's own meson switch,
    `-Dseccomp-sandboxing=disabled`, which means building Lix from source
    rather than substituting it. `default.nix` does exactly that.
14. **Asterinas' ext2 writes xattrs that `e2fsck` rejects.** A `debugfs` check
    of the state disk after a guest build reports `Extended attribute in inode
    15 has a hash (0) which is invalid`, `i_blocks is 8, should be 16` and
    `Block bitmap differences`, all of them in the directory overlayfs uses as
    its upper layer. Nothing in the guest notices, files read back correctly, and
   the disk is disposable. Do not run a *repairing* `e2fsck` on one you care
   about, though.
15. **Limine cannot load the Asterinas kernel as built.** Three assumptions
    clash. First, cargo-osdk patches the ELF `e_machine` to EM_386 so QEMU's
    `-kernel` multiboot loader accepts it, but Limine decides the ELF class from
    `e_machine` and would load the 64-bit kernel as 32-bit. Second, Limine's
    BIOS loader always supplies a multiboot2 framebuffer tag, and without a
    framebuffer request tag it picks the EGA text buffer at `0xb8000`;
    Asterinas' framebuffer component then panics in `IoMem::acquire`
    (`AccessDenied`), because `IoMem` only covers PCI MMIO above the top of low
    memory. Third, the kernel's header requests an ACPI_NEW (RSDP) tag as
    required, and Limine aborts with `multiboot2: XSDP requested but not
    found`. `boot-image.nix` therefore patches a *copy* of the kernel ELF
    (`scripts/patch-boot-kernel.py`): it sets `e_machine` back to EM_X86_64,
    replaces `.multiboot2_header` with a 48-byte header that requests an
    optional framebuffer (`1024x768x32`) and drops the information-request and
    entry-address tags (Limine uses `e_entry` and still supplies the memory map,
    command line, module and bootloader-name tags). The direct-boot kernel
    derivation is untouched; without an ACPI tag Asterinas falls back to
    `ScanBios` exactly as it does under `-kernel`.
16. **Asterinas misidentifies transitional virtio-pci devices.** Its
    `VirtioPciModernTransport::new` maps a device ID at or below `0x1040` to
    `device_id - 0x1000`, the transitional-to-modern offset applied in the wrong
    direction: the transitional block ID `0x1001` becomes `1` (network), the
    block driver never binds, and there is no `/dev/vda`. The image is therefore
    attached modern-only (`disable-legacy=on`, `disable-modern=off`), the same
    device model direct boot uses; SeaBIOS in both QEMU 8.2.7 and 11.1.2 boots
    from it, and Asterinas sees `/dev/vda` with partitions `/dev/vda1` and
    `/dev/vda2`.

## Verifying

```sh
AUTO=1 nix run
```

boots the machine **twice**. The first boot runs the checks on the serial
console: `uname -a`, `cat /proc/version`, `readlink /proc/1/exe`, the full
`ps aux`, whether sixos' activation reached the end, `s6-svstat` for every
longrun and the tail of their logs under `/var/log`, both disks and the network
configuration, `nix --version` and `nix eval --expr '1 + 1'`, a
write/`sync -f`/read-back round-trip on the state disk, and a real build plus a
`nix store add-file` that prove `/nix/store` is writable. In parallel the host
checks a live ssh handshake and runs a command through it.

The second boot starts a fresh machine on the *same* state disk and has to find
`/var/persist-early`, `/var/persist-late` and both store paths still there with
their contents, and has to present the same dropbear host key. The host
contributes evidence of its own: `e2fsck -fn` on the image, `debugfs` reads
taken without mounting it (Asterinas powers off without unmounting anything, so
the image is never synced on the way out), and the client-visible host key from
`ssh-keyscan`, compared across the two boots. The run prints
`REBOOT-PERSISTENCE-OK` only when all of that holds.

Each boot ends with `poweroff -f`, so the machine goes away by itself: the
kernel writes 0x10 to the `isa-debug-exit` port, QEMU exits with status 33, and
the launcher reports that as the poweroff rather than waiting for `TIMEOUT`.

Three transcripts come out of it: `./serial.log` (boot 1), `./serial-boot2.log`
(boot 2) and `./serial.host.log` (ssh, `e2fsck`, `debugfs`). A captured run is
in [ACCEPTANCE.md](ACCEPTANCE.md).

The same acceptance can be run against the self-bootable disk image:

```sh
AUTO=1 nix run .#boot-image
```

QEMU gets no `-kernel`, `-initrd` or `-append`; the transcript starts with
`Limine 12.5.2 (x86-64, BIOS)` and the two-entry menu, then `multiboot2: Loading
executable boot():/boot/kernel.elf`, and stage1 logs `mounted read-only system
image from /dev/vda2 on /sysroot`. The SSH key is seeded into
`/root/.ssh/authorized_keys` on the state disk instead of being passed on the
command line. `AUTO=1 ROLLBACK=1 nix run .#boot-image` on the same state disk
selects Limine's `dictyonos (prevboot, rollback)` entry and hands off to
`prevboot`.

Automatic rollback has its own regression:

```sh
AUTO=1 GUARD=1 nix run
AUTO=1 GUARD=1 nix run .#boot-image
```

`GUARD=1` starts with a fresh state disk and runs three boots. The first boots a
good generation, and after `boot-confirm` copies the running configuration to
`/nix/store/dictyonos-broken-generation` with a `bin/activate` that prints an
error and exits 1 before s6-rc starts, then switches `nextboot` to it. The
second boot must select the broken generation, count attempt 1 (`boot-attempts:
booting unconfirmed ... (attempt 1)`), fail before s6 and never run
`boot-confirm`; the host stops the machine once the failure appears in the
transcript. The third boot must find `boot-attempts=1` with `boot-attempts-for`
pointing at the broken generation, log `boot-attempts: rolling back to
prevboot`, rewrite `nextboot` to the good generation before clearing the
count, confirm that generation, pass ssh and print `BOOT-GUARD-OK`; the final
state disk must hold `boot-attempts=0` with both `booted-generation` and
`nextboot` naming the good generation. The transcripts are
`./serial-guard-setup.log`, `./serial-guard-broken.log`,
`./serial-guard-rollback.log` and `./serial.host.log`. Those names are
deterministic defaults: with `SERIAL_LOG` set they are
`${SERIAL_LOG%.log}-guard-setup.log`, `-guard-broken.log` and
`-guard-rollback.log`, and `SERIAL_LOG_GUARD_SETUP`, `SERIAL_LOG_GUARD_BROKEN`
and `SERIAL_LOG_GUARD_ROLLBACK` override them directly in both direct and image
mode. `GUARD_FAIL_WAIT` (default 120 s) bounds the wait for the broken
generation's error and `GUARD_BROKEN_SETTLE` (default 5 s) lets the host settle
before stopping it.

[.github/workflows/ci.yml](.github/workflows/ci.yml) builds `packages.bootImage`
and runs the direct acceptance on every push and pull request, then one more
boot with `ROLLBACK=1` on the same state disk, which has to come up on
`prevboot` (`./serial-rollback.log`). It then repeats both runs from the image
in `image-acceptance/` with its own state disk, runs the `GUARD=1` regression in
`guard-direct/` and `guard-image/`, and uploads the transcripts from all of them
either way.

A release goes one step further: `./scripts/smoke-bundle.sh` accepts the qemu
archive (unpacked and booted with its `start.sh`) and the zstd-compressed
bootable image (decompressed and booted in image mode with `run-vm.sh`);
either way it waits for ssh, runs a command in the guest (`uname`, PID 1 and a
marker) and requires the machine to power itself off through the launcher.
[.github/workflows/release.yml](.github/workflows/release.yml) runs it on both
published bootable artifacts before publishing, so a bundle or image that does
not boot is never attached to a tag.

Release artifacts can be verified with [docs/VERIFY-RELEASE.md](docs/VERIFY-RELEASE.md):
`sha256sum -c SHA256SUMS`, then check the keyless cosign signature over
`SHA256SUMS` with `SHA256SUMS.sigstore.json`, and compare `BUILD-INFO`'s
store paths and source revision with what you rebuilt.

## Known limitations

* The guest can build, but it has no toolchain of its own: a build that needs a
  compiler has to pull one from a binary cache first, and both the upper layer
  of the store and `/var` live on the same 512 MiB state disk.
* `uname -a` reports `Linux 5.13.0` on purpose: Asterinas advertises a Linux
  ABI. `/proc/version` is the honest tell, and it names the Rust compiler, not a
  C one.
* Syscall 334 (`rseq`) is unimplemented and logged once per process start;
  glibc handles `ENOSYS` gracefully.
* **No INET wildcard bind** (gotcha 8): a service that wants "all interfaces"
  has to enumerate the addresses it actually has.
* **State-disk durability runs on a 30-second timer.** Asterinas does no
  background writeback (gotcha 11), so `/var` is committed by the `state-sync`
  service rather than by the kernel: anything written in the last half minute
  before the VM dies is lost, including a store path you just built.
* **The bootable image is BIOS-only.** It boots through SeaBIOS and Limine's
  BIOS build; there is no UEFI/ESP entry. Direct kernel boot stays the default
  and needs no bootloader at all.
* **Image-mode SSH keys come from the state disk.** The image's command line is
  baked into `limine.conf` and cannot carry the launcher's key, so the launcher
  rewrites `/root/.ssh/authorized_keys` on `/dev/vdb` before boot. A state disk
  used only by direct boots does not have that file.
* **A repairing `e2fsck` would damage the state disk** (gotcha 14). The
  acceptance only ever runs `e2fsck -fn`.
* **Automatic rollback needs a usable fallback.** The guard works from the
  state disk: a fresh state disk has no `prevboot` and no confirmed
  `booted-generation`, so a first boot whose candidate is already the image's
  configuration has nothing else to fall back to and keeps retrying instead of
  falling back. A generation that reaches `boot-confirm` is recorded as booted,
  so a failure after the normal runlevel is confirmed (for example a longrun
  that dies later) is not detected. `dictyonos.rollback=1` remains available
  to pick `prevboot` by hand in direct mode, and Limine's `dictyonos (prevboot,
  rollback)` entry does the same in image mode (`ROLLBACK=1` sends the
  keystrokes in AUTO mode).

## License & upstream credits

The glue layer in this repository (`flake.nix`, `default.nix`, `kernel.nix`,
`vendor.nix`, `initramfs.nix`, `rootfs.nix`, `stage1-init.sh` and `scripts/`) is
licensed under the **Mozilla Public License 2.0** (`LICENSE`), matching
Asterinas.

It consumes, but does not modify or redistribute, the following upstream
projects. Their licenses apply to them, not to this repository:

| upstream | license | notes |
| --- | --- | --- |
| [Asterinas](https://github.com/asterinas/asterinas) | MPL-2.0 | kernel; referenced by revision via the `asterinas` input and built locally by `kernel.nix` |
| [sixos](https://codeberg.org/amjoseph/sixos) | GPL-3.0-only (see its `COPYING.GPL3-ONLY`) | s6-based service layer |
| [infuse.nix](https://codeberg.org/amjoseph/infuse.nix) | GPL-3.0 (per its repository) | attribute-set combinators sixos is built on |
| [Lix](https://lix.systems/) | LGPL-2.1 | package manager; built from source without seccomp support (gotcha 13) |
| [dropbear](https://matt.ucc.asn.au/dropbear/dropbear.html) | MIT | ssh server |
| [nixpkgs](https://github.com/NixOS/nixpkgs) | MIT | package definitions |
| [skarnet s6 / s6-rc / s6-linux-init](https://skarnet.org/software/) | ISC | process supervision, pulled in through sixos |

Because sixos and infuse.nix are fetched as build inputs at their own revisions,
anyone redistributing a *built* dictyonos image is redistributing GPL-3.0
binaries and must honour those terms.
