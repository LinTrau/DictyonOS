# Installing, upgrading and rolling back dictyonos

This is the user-facing entry point the README does not have: how to get a
machine up from an empty directory, how to move it to a new generation, how to
get back, and what to do when it does not come up. The README explains *why* the
stack looks the way it does; [ACCEPTANCE.md](../ACCEPTANCE.md) is the transcript
of a run that proves the claims below still hold.

## QEMU is the only supported platform

dictyonos boots as a QEMU virtual machine on an `x86_64-linux` host with Nix.
That is the supported configuration, and the only one the acceptance exercises:

* no bare-metal boot: direct kernel boot hands the kernel and initramfs to QEMU
  with `-kernel`/`-initrd` and attaches the rootfs as `/dev/vda`; the optional
  self-bootable image boots through SeaBIOS -> Limine (BIOS) -> multiboot2 from
  a raw disk image. There is no install media, no UEFI/ESP entry and no physical
  disk install; both modes are QEMU-only;
* no installer: nothing partitions a disk for you, nothing writes to a physical
  device, and stage 1 finds the root device from `root=` on the command line
  (`/dev/vda` in direct mode, `/dev/vda2` in image mode) and the optional state
  disk as `/dev/vdb`;
* `x86_64` only: Asterinas' AArch64 support is still early, so no `aarch64-linux`
  output is promised;
* no multi-user story: the guest has a single `root` account, reachable over ssh
  with a key the launcher generates. There is no login prompt, no password and no
  user management.

A minimal install is therefore: a checkout, `nix run` (or `nix run .#boot-image`
for the bootable image), and a directory the launcher owns.

## What the host needs

| requirement | why |
| --- | --- |
| Nix with flakes (`experimental-features = nix-command flakes`) | the flake is the supported entry point |
| `x86_64-linux` | the kernel, the image and the toolchain are built for it |
| QEMU (from the flake, or `QEMU_BIN=/usr/bin/qemu-system-x86_64`) | it is the machine |
| `/dev/kvm` (recommended, not required) | `ENABLE_KVM=0` falls back to TCG, which is dramatically slower |
| network (recommended, not required) | a from-scratch build substitutes from the cache; once built, the guest boots with `NET=0` |

Disk space, with the numbers the build actually produces:

* a from-scratch build is the expensive case: the Asterinas Rust toolchain, the
  Lix build, the kernel and the 596 MiB ext2 image all land in the Nix store.
  That is several GiB; the only measured figure in this repository is the 596 MiB
  image itself, so treat the store number as a budget rather than a measurement,
  or let `nixConfig` substitute the cached outputs;
* the self-bootable image (`packages.bootImage`) is another 661 MiB in the
  default layout: 1 MiB reserved for Limine stage 2 before p1, a dynamically
  sized FAT32 boot partition (minimum 64 MiB; 64 MiB in the default build) and
  the same 596 MiB ext2 rootfs as partition 2. Direct boot does not need it;
  `nix run .#boot-image` builds it on demand;
* every state disk is a separate `512 MiB` ext2 file under the working
  directory — sparse, so it only costs what was actually written. Delete it and
  it comes back on the next run;
* nothing outside the working directory is written. The launcher does not touch
  `/etc`, does not register services, and does not need root.

Memory and CPU count default to `MEM=8G SMP=1`; the acceptance steps fit in that.
The QEMU CPU model is `host` when KVM is in use and
`Icelake-Server,+x2apic,+vmx` under TCG. KVM is the default and needs `/dev/kvm`;
`ENABLE_KVM=0` forces the TCG path, and `CPU=<model>` overrides either choice.
`TIMEOUT=240` is a hard wall-clock limit on **every** QEMU run, not a
"nothing answered" threshold: the launcher `exec`s `timeout --foreground
$TIMEOUT` around QEMU, so an interactive session is killed after four minutes
too. Raise it for anything longer than a smoke test; CI runs the acceptance with
`TIMEOUT=900` and larger `STEP_WAIT`/`HALT_WAIT`.

## First run, from an empty directory

```sh
git clone https://github.com/LinTrau/dictyonos
cd dictyonos
nix run                      # builds kernel + initramfs + rootfs, then boots QEMU
```

With a cache trusted (`nix run --accept-flake-config`) the artifacts are
substituted instead of built. What happens on the first run, in order:

1. the flake builds or substitutes `packages.kernel` (the Asterinas ELF),
   `packages.initramfs` (stage 1) and `packages.rootfs` (the 596 MiB ext2
   image), plus `packages.system`, the sixos configuration they boot. Image mode
   also builds `packages.bootImage`, which carries the same artifacts plus
   Limine and the rootfs as a raw disk;
2. before touching the state disk, the launcher fails fast if
   `SSH_BIND:SSH_PORT` is already in use (default `127.0.0.1:2222`; `SSH_BIND`
   takes an IPv4 address or hostname, rejects IPv6 literals, and `0.0.0.0`
   binds all host interfaces while probes still connect to `127.0.0.1`); then it
   creates `${DICTYONOS_WORKDIR:-$PWD/.dictyonos-vm}/` and, because no state disk
   exists yet, a fresh `512 MiB` ext2 disk at `state.ext2` inside it;
3. it generates a throwaway ed25519 keypair there and hands the public half to
   the guest on the kernel command line in direct mode, so `ssh` works on the
   first boot without any provisioning step. Image mode has no host-supplied
   command line, so it writes the public key into
   `/root/.ssh/authorized_keys` on the state disk instead (see the next section);
4. QEMU starts with `/dev/vda` set to the rootfs (direct) or the whole bootable
   image (image mode), always `readonly=on`, and `/dev/vdb` set to the state
   disk; the serial console is attached to your terminal;
5. `ssh -i .dictyonos-vm/id_ed25519 -p 2222 root@127.0.0.1` works as soon as
   dropbear is up — the key matters, because dropbear only receives the public
   half and there is no password login. Stop the
   machine from inside with `poweroff -f`; from the host, interrupt the
   launcher. QEMU runs with `-nographic -display none -monitor none -serial
   stdio`, so the serial console is plain stdio and there is no `Ctrl-A` monitor
   escape to fall out of.

The directory the launcher owns:

```
.dictyonos-vm/
├── state.ext2                 the 512 MiB state disk (keep it: /var and the store upper layer live here)
├── id_ed25519{,.pub}          the throwaway ssh key
└── hostkey.{scan,file}.bootN  the host key each boot presented and carried (acceptance runs only)
```

Transcripts are written next to your shell, not in the workdir. An interactive
run writes `./serial.log`; an `AUTO=1` run adds `./serial.host.log` (host-side
ssh, `e2fsck` and `debugfs` evidence) and, when it runs the second boot,
`./serial-boot2.log`. `ROLLBACK=1` boots once only, so it writes no boot-2 log.
`AUTO=1 GUARD=1` resets the state disk and runs three boots, writing
`./serial-guard-setup.log`, `./serial-guard-broken.log` and
`./serial-guard-rollback.log` next to `./serial.host.log`; they default to
`${SERIAL_LOG%.log}-guard-{setup,broken,rollback}.log`, and
`SERIAL_LOG_GUARD_SETUP`, `SERIAL_LOG_GUARD_BROKEN` and
`SERIAL_LOG_GUARD_ROLLBACK` override them in both direct and image mode. All of
them match the `*.log` ignore rule.

## Booting the self-bootable image

Direct kernel boot remains the default. The flake also builds a raw,
self-bootable disk image, `packages.bootImage`:

```sh
nix build .#bootImage
./scripts/make-bootable-image.sh -o dictyonos-bootable.img   # same build, copies the file out
nix run .#boot-image                                         # interactive, image mode
AUTO=1 nix run .#boot-image                                  # acceptance, image mode
```

`nix build .#bootImage` leaves the image at `result/dictyonos-bootable.img`;
`scripts/make-bootable-image.sh` prints its store path (and copies it with
`-o`). In the default layout the image is 661 MiB and has a DOS MBR partition
table: partition 1 starts at 1 MiB and is a FAT32, bootable partition sized
from the boot payload — 25% headroom plus 8 MiB, rounded up to whole MiB, with a
64 MiB minimum, so 64 MiB (ending at 65 MiB) in the default build. It holds
Limine 12.5.2 (`/boot/limine/limine-bios.sys`), `/boot/limine/limine.conf`, a
multiboot2 copy of the kernel ELF and the stage-1 initramfs; partition 2
(596 MiB) is the standard ext2 rootfs. The command line
in `limine.conf` comes from `<configuration>/boot/kernel-params` with
`root=/dev/vda` rewritten to `root=/dev/vda2`. It has two entries,
`dictyonos (nextboot)` (the default) and `dictyonos (prevboot, rollback)`, which
appends `dictyonos.rollback=1`. Limine waits 5 seconds on the serial console
before booting entry 1.

In image mode `scripts/run-vm.sh` gives QEMU no `-kernel`, `-initrd` or
`-append`: the raw image is attached read-only as modern-only virtio-blk
`/dev/vda`, the state disk stays `/dev/vdb`, and SeaBIOS boots the image, Limine
loads the kernel/initramfs and stage1 mounts `/dev/vda2` as the read-only root.
Because the command line is baked into the image, `CMDLINE` is ignored in image
mode (the launcher warns), and the launcher seeds its throwaway SSH public key
into `/root/.ssh/authorized_keys` on the state disk with `debugfs` before boot
instead of passing it on the command line. Both that seeding and `sshRun` in
direct mode write a single managed line tagged `dictyonos-managed` (legacy
`dictyonos` lines are replaced), preserve user-installed keys, and leave
`authorized_keys` at mode 0600.

The kernel copy in the image is patched by `scripts/patch-boot-kernel.py`
(`e_machine` restored to EM_X86_64, multiboot2 header rewritten to request a
framebuffer and drop the ACPI request); `packages.kernel` and direct boot are
unchanged. See README gotchas 15 and 16 for why. To boot an already built image
by hand:

```sh
DICTYONOS_BOOT_IMAGE=/path/to/dictyonos-bootable.img ./scripts/run-vm.sh
```

The image is raw (not compressed); compress it to distribute, e.g.
`zstd -19 dictyonos-bootable.img` into `dictyonos-bootable.img.zst`.
`./scripts/smoke-bundle.sh` accepts a bare bundle directory, a qemu
`.tar.zst`/`.tar.gz` archive, or this bootable image as `.img`/`.raw` (with
`.zst`), boots exactly the supplied artifact, checks ssh and self-poweroff, and
the release workflow runs it on both published artifacts before publishing.

## Profiles: minimal, standard and dev

The same `default.nix` composes three systems; only the package/service set and
the generated `/etc` differ:

| profile | outputs | what it has |
| --- | --- | --- |
| `minimal` | `rootfs-minimal`, `system-minimal` | serial console, busybox + s6/s6-rc, `state-sync`; no ssh, no DHCP, no Lix, no iproute2 |
| `rootfs` (default) | `rootfs`, `system` | the standard system: ssh, Lix daemon, DHCP, iproute2 routing tables |
| `dev` | `rootfs-dev`, `system-dev` | standard plus GNU tools (bash, coreutils, grep, tar, gzip, curl) on `PATH` |

`rootfs-minimal` has no package manager: `nix`/`nix-store` are tiny shims that
keep sixos' `activate`/`nextboot` bookkeeping working. A standard image is 596
MiB; the minimal image is 395 MiB (system closure 210.1 MiB vs 343.6 MiB).
`rootfs.nix` only links `/etc/nix/nix.conf` and `/etc/iproute2` when the profile
carries them, and pre-creates an empty `/etc/iproute2` otherwise so sixos'
activation linkify pass stays a no-op on the read-only root.

`nix run` bakes in the standard rootfs, so boot another profile by pointing the
launcher directly at its image and configuration:

```sh
MIN="$(nix build --no-link --print-out-paths .#rootfs-minimal)"
MINSYS="$(nix build --no-link --print-out-paths .#system-minimal)"
DICTYONOS_ROOTFS="$MIN" DICTYONOS_CONFIG="$MINSYS" NET=0 ./scripts/run-vm.sh
```

The minimal profile has no ssh or DHCP, so it comes up on the serial console
only.

## The state disk: what persists, and what does not

`/dev/vda` is a content-addressed artifact and stays read-only (in image mode
the whole raw image is read-only and the rootfs is its partition 2, mounted from
`/dev/vda2`; the state disk is still `/dev/vdb`). Two things need to be
writable, so both live on the state disk:

* `/var` is grafted onto `/dev/vdb`, with `/var/nix-var` bind-mounted over
  `/nix/var` — that is where the Lix database, the profiles and the daemon
  socket live;
* `/nix/store` is an overlayfs whose lower layer is the image and whose upper
  layer is `/var/nix-store-upper`, also on the state disk. Lix can therefore
  write into the store from inside the guest.

That single 512 MiB file is also the ceiling: it holds `/var`, the store's upper
layer and everything you build in the guest, together.

Asterinas never writes dirty pages back on its own (README gotcha 11) and
`poweroff` does not unmount anything, so durability is a timer, not a syscall:
the `state-sync` service commits `/var` with `sync -f` every 30 seconds.
**Anything written in the last half minute before the machine dies is lost**,
including a store path you just built. `nix run`'s own boot sequence powers off
the same way; the acceptance run's second boot is what proves the timer worked.

To throw the disk away, so the next boot starts from the image's own state:

```sh
EPHEMERAL=1 nix run          # replaces .dictyonos-vm/state.ext2 with a blank one
```

Deleting the file has the same effect. Never run a *repairing* `e2fsck` on a
state disk (README gotcha 14): read-only checks (`e2fsck -fn`) are what the
acceptance uses, and a repair damages the overlay's upper layer.

### Logs on the state disk

`ssh`, `lix-daemon` and `state-sync` write through explicit `s6-log` loggers
to `/var/log/<service>/current` (with TAI64N timestamps). Each logger rotates
the current file at about 1 MiB and keeps at most 5 archived files and 5 MiB
of archives (`s1000000 n5 S5000000 t`), bounding one service to about 6 MiB
and all three to 18 MiB of the 512 MiB state disk. They run without `-b`, so a
full disk cannot stall the service, and if the log directory cannot be created
at startup they fall back to forwarding the service's output to the console.
Removing the state disk (`EPHEMERAL=1`) also clears the logs.

## Upgrading to a new generation

Two different things get called "upgrading" here, and they cover different
halves of the system. The switch is never hot: nothing restarts now, the machine
keeps running what it booted, and only the next boot reads a recorded choice.

* **a new image** — `nix run` from a newer checkout — replaces the kernel, stage
  1 and the userspace the image carries. The kernel arrives through `-kernel`,
  so only a new QEMU invocation can change it. In image mode the new
  `packages.bootImage` carries its own kernel copy, `limine.conf` and rootfs, so
  `nix run .#boot-image` swaps all of them at once, but the state disk's
  `nextboot` still overrides the configuration;
* **a new generation** — `dictyonos-switch` — changes which configuration's
  `boot/init` stage 1 hands off to. That is userspace only:
  `<configuration>/boot/kernel` is a placeholder the boot path never reads
  (`default.nix:180-189`).

Nothing in this repository has ever booted two genuinely different
configurations: CI builds one image, boots it, then rolls that same image back,
and repeats both boots from the bootable image (`.github/workflows/ci.yml`); the
"new generation" the acceptance switches to is a copy of the running closure
(`scripts/run-vm.sh`), and so is the deliberately broken copy the boot-guard
regression tries to boot. Treat
the cross-image cases below as documented behaviour of stage 1, not as tested
procedures.

### Boot a new image

Clear the recorded choice first, from inside the running guest, or the old one
wins over the new image:

```sh
rm -f /nix/var/nix/profiles/nextboot /nix/var/nix/profiles/prevboot
sync -f /var
```

then boot as usual against the same state disk:

```sh
nix run
nix run .#boot-image    # if you boot the self-bootable image
```

Skipping that step does not upgrade: stage 1 reads `nextboot` before
`configuration=` on the command line, and a path recorded by an earlier switch
is still present, because guest-built store paths live in the state disk's upper
layer and survive the image change. You get the old userspace under the new
kernel. An earlier `AUTO=1` run is enough to leave such a profile behind.

### Record a generation

With the new closure already under `/nix/store` in the guest:

```sh
dictyonos-switch /nix/store/<new-configuration>
# next boot: /nix/store/<new-configuration>
# go back : boot with dictyonos.rollback=1 (/nix/store/<previous>)
```

Getting a closure built on the host into the guest is still manual:

```sh
NEW="$(nix build --no-link --print-out-paths .#system)"   # on the host
NIX_SSHOPTS="-i .dictyonos-vm/id_ed25519 -p 2222" \
  nix copy --to ssh://root@127.0.0.1 "$NEW"              # while the VM is up
# inside the guest:
dictyonos-switch "$NEW"
```

`dictyonos-switch` writes `/nix/var/nix/profiles/nextboot` (on the state disk),
records a rollback target as `prevboot` (the confirmed `booted-generation` if
one exists, otherwise the running `/run/current-system`, otherwise the current
`nextboot`), resets `boot-attempts`/`boot-attempts-for`, and commits with
`sync -f /var` itself, so the choice survives even if the machine goes away
before the next `state-sync` tick. It refuses anything outside `/nix/store`,
containing `..`, or lacking `boot/init` or an executable `bin/activate`, because
a path that will not exist or cannot activate on the next boot is not a choice.

Boot order, from `stage1-init.sh`: with `dictyonos.rollback=1` it tries
`prevboot`, then the confirmed `booted-generation`, then `nextboot`, then
`configuration=` from the command line; otherwise it takes `nextboot` when
usable and falls back to `configuration=`. A path is usable only when it is
under `/nix/store`, contains no `..`, and has both `boot/init` and an executable
`bin/activate`. `booted-generation`, `boot-attempts`, `boot-attempts-for` and
`boot-candidate` in `/var/lib/dictyonos` add the automatic fallback described
under "Rolling back". A candidate whose directory is really gone from the merged
`/nix/store` is skipped with a message instead of stopping the boot — but a path
kept in the state disk's upper layer is not gone, which is why clearing
`nextboot` matters when what you want is the new image.

## Rolling back

There are two paths: a manual switch, which keeps working as before, and the
automatic fallback after a boot that was never confirmed.

### Manual rollback

In direct mode the rollback is one kernel command line argument, and the
launcher is what writes the command line, so you pass it through `CMDLINE`:

```sh
CONFIG="$(nix build --no-link --print-out-paths .#system)"
CMDLINE="$(cat "$CONFIG/boot/kernel-params") dictyonos.rollback=1" nix run
```

with `ROLLBACK=1` as the shorthand the CI job uses:

```sh
ROLLBACK=1 nix run
```

In image mode `CMDLINE` is ignored; the same rollback is a Limine menu choice.
`AUTO=1 ROLLBACK=1 nix run .#boot-image` makes the launcher send Down + Enter to
select the second entry, `dictyonos (prevboot, rollback)`, whose command line
ends in `dictyonos.rollback=1`. In an interactive image-mode run
(`ROLLBACK=1` without `AUTO=1`) the launcher prints a reminder instead of
typing for you; pick that entry in the Limine menu during its 5-second timeout.

`dictyonos.rollback=1` makes stage 1 try `prevboot` first, then the confirmed
`booted-generation`, then `nextboot`, then the command line's `configuration=`
(in image mode that is the `configuration=` baked into `limine.conf`).
`dictyonos-switch` records the confirmed `booted-generation` as `prevboot` when
it has one (otherwise the running or current generation), so one step back is
kept — and it only exists after a switch. On a fresh state disk stage 1 seeds
`nextboot` from the image and leaves `prevboot` alone, so `ROLLBACK=1` there is a
no-op that simply boots `nextboot`. The manual flag takes priority over the boot
guard and does not consult or change `boot-attempts`; the `boot-confirm` oneshot
still runs afterwards and records whichever generation was selected.

### Automatic rollback

After a confirmed boot the state disk carries three small files in
`/var/lib/dictyonos`: `booted-generation` (the configuration whose boot was
confirmed, written by `boot-confirm`), `boot-attempts` (how many times the
selected candidate generation has been started without a confirmation; 0 once
confirmed) and `boot-candidate` (the path stage1 selected this boot). A fourth
file, `boot-attempts-for` (the candidate a non-zero count belongs to), is
transient: stage1 writes it only while an unconfirmed candidate is being tried,
and it is removed when the count is cleared (by stage1's rollback path,
`dictyonos-switch`, or `boot-confirm`), so a healthy confirmed system does not
keep it. Stage1 selects `nextboot` when it is usable, otherwise the
command-line `configuration=`; that path is the candidate. A confirmed
candidate (matching `booted-generation`) is never counted and resets any
leftover count; when the candidate differs from `boot-attempts-for` with a
non-zero count, stage1 resets the count before interpreting it.

A `boot-confirm` oneshot is ordered after `state-sync`, `lix-daemon` and `ssh`.
It reads `boot-candidate` (falling back to `/run/current-system` if missing),
validates the path (`/nix/store`, no `..`, `boot/init`, executable
`bin/activate`) and that `/run/current-system` exists, then confirms only once
the dependencies are ready: `state-sync` is up; when Lix is present it waits up
to 30 s for `lix-daemon` to be up with its socket and answer `nix store ping
--store daemon` (5 s timeout), then runs `nix eval --expr '1 + 1'` under a 10 s
timeout and expects `2`; when ssh is present, `sshRun` writes
`/run/dropbear.ready` atomically after host-key setup and the IPv4 wait, and
`boot-confirm` waits up to 120 s for that marker, the `ssh` service up, a
process named `dropbear`, and a loopback TCP banner beginning `SSH-2.0-`. The
oneshot's `timeout-up` is 180 s (30 + 10 + 120). It then records the selected
candidate from `boot-candidate` in `booted-generation`, resets `boot-attempts`
to 0, removes `boot-attempts-for`, and commits `/var`.

Stage1 gives an unconfirmed candidate one attempt: it writes `boot-attempts=1`
and `boot-attempts-for=<candidate>` atomically before handing off. If that boot
never reaches the confirmation stage, the next boot sees `boot-attempts=1` and
the candidate still different from `booted-generation`, logs `boot-attempts:
rolling back to prevboot`, and falls back to `prevboot`; if `prevboot` is
missing or unusable it tries the confirmed `booted-generation`, then the
command-line `configuration=`. Before clearing the count it atomically rewrites
`nextboot` to the fallback, so a power loss in between cannot leave the broken
generation selected with a zero count; if that rewrite fails the count is kept
and the rollback is retried on the following boot. If no usable fallback
distinct from the candidate exists, stage1 keeps retrying the candidate with a
log line saying so. Automatic rollback happens on the boot after ONE unconfirmed
attempt, not after two failed boots.

A fresh state disk has no `prevboot` and no confirmed `booted-generation`; if
its first boot's candidate is already the image's own configuration there is no
distinct fallback, so stage1 keeps retrying it. The guard only knows what the
confirmation stage reports: a generation that reaches `boot-confirm` and then
has a service fail later is already recorded as booted.

`AUTO=1 GUARD=1 nix run` (or `AUTO=1 GUARD=1 nix run .#boot-image`) runs the
regression: it confirms a good generation, copies the running configuration to
`/nix/store/dictyonos-broken-generation` with a `bin/activate` that exits 1
before s6-rc, switches `nextboot` to it, boots it once (expecting attempt 1 and
no confirmation), then boots again and requires the automatic fallback to
`prevboot`, the rewrite of `nextboot` before the count is cleared, a passing
ssh check, `BOOT-GUARD-OK`, and a final state of `boot-attempts=0` with both
`booted-generation` and `nextboot` naming the good generation.

What the guard cannot do: fall back when there is no usable fallback other than
the candidate (a fresh state disk with no `prevboot` or confirmed
`booted-generation`), or notice a failure after `boot-confirm` has already
recorded the generation as booted. Both cases are listed under the known
limitations in [README.md](../README.md); the manual `dictyonos.rollback=1` path
above remains available.

## When it does not boot

The failure modes are specific, and so are the ways out.

| symptom | what it means | what to do |
| --- | --- | --- |
| `FATAL: could not mount the system image`, then a shell | the `root=` device was not attached, or is not the ext2 image: `/dev/vda` in direct mode, `/dev/vda2` in image mode | run through `nix run` (direct) or `nix run .#boot-image` (image); do not attach the raw image where direct mode expects the ext2 rootfs, or vice versa |
| image mode hangs before the kernel starts, or never shows a Limine menu | SeaBIOS did not boot from the image | launch through `nix run .#boot-image` / `DICTYONOS_BOOT_IMAGE=... ./scripts/run-vm.sh`; the image must be `/dev/vda` and attached modern-only virtio-blk |
| `no state disk; /var will be a tmpfs` | `/dev/vdb` is absent or unreadable | the machine boots but nothing persists; check the state disk path and permissions |
| `warning: could not mount an overlay on /nix/store; the store stays read-only` | the overlay's upper layer could not be set up | the machine boots as a read-only appliance; rebuild the state disk with `EPHEMERAL=1` |
| the next boot does not reach s6 after a switch | the recorded generation does not start | with a usable `prevboot`, the following boot falls back automatically (`boot-attempts: rolling back to prevboot`); for a one-boot manual choice run `ROLLBACK=1 nix run`, i.e. `dictyonos.rollback=1` on the command line |
| `127.0.0.1:2222 is already in use` | another VM still holds the port on `SSH_BIND` | stop it, or `SSH_PORT=2200 nix run`; `SSH_BIND` defaults to `127.0.0.1`, takes an IPv4 address or hostname (IPv6 literals are rejected), and `SSH_BIND=0.0.0.0` binds all host interfaces while the port check and probes still use `127.0.0.1` |
| ssh is refused, but the serial console works | dropbear is bound to loopback only (no IPv4 address after 60 s, so the forwarded port cannot reach it), or the key is not the generated one | pass `-i .dictyonos-vm/id_ed25519`; in image mode the launcher rewrites `/root/.ssh/authorized_keys` on the state disk before boot, so rerun the image-mode launcher; `NET=0` skips the host-side port forward and key injection |
| the run stops at `TIMEOUT` | the wall clock ran out — it is not a hang detector | `TIMEOUT=1800` for interactive work, `loglevel=info` in `CMDLINE` for Asterinas' per-syscall trace |

There is **no dedicated rescue mode** — no single-user target, no installer to
fall back to, and direct kernel boot has no boot menu. (Image mode has Limine's
two-entry menu on the serial console, but both entries run the same kernel and
initramfs with only the rollback marker differing, so it is a generation
selector, not a rescue menu.) The machine does not go dark either. Stage 1's
`die()` prints `[dictyonos-init] FATAL: ...` and drops to a busybox shell on the
console (`stage1-init.sh:20`), and sixos runs `s6-linux-init-early-getty` on
`ttyS0`, so an activation that aborts leaves a root shell as well. Those shells
are the rescue entry, they are where the messages above appear, and the tools
available in them are the busybox the initramfs carries.

The state disk is disposable enough that `EPHEMERAL=1` is a legitimate recovery
action when you do not care about `/var` or the paths you built in the guest.

Every boot leaves a transcript on the host (`./serial.log`, and
`./serial-boot2.log` for the second boot of an acceptance run), which is the
first thing to attach to a bug report.

## Checking that the install works

```sh
AUTO=1 nix run
```

boots the machine twice against the same state disk and fails unless all of the
following hold:

* both boots answer `ssh`, and the machine goes away afterwards: normally the
  guest powers off, and a guest that only halts counts too because the launcher
  then stops QEMU itself;
* on boot 2 the guest finds `/var/persist-early` = `early`, `/var/persist-late`
  = `late` and the store path it built on boot 1, and prints
  `REBOOT-PERSISTENCE-OK` (`scripts/run-vm.sh`);
* the host reads the same two files back out of the image with `debugfs`, and the
  dropbear host key it dumped on boot 2 is byte-identical to boot 1's;
* boot 2 reports `handing off to /nix/store/dictyonos-generation-2/boot/init
  (from nextboot)` — the state disk's profile, not the command line, chose the
  configuration;
* both boots log `boot-confirm: confirmed ...` after the `state-sync` service,
  the `lix-daemon` ping/eval checks and the dropbear SSH banner check pass, and
  boot 2 records `/nix/store/dictyonos-generation-2`.

The `e2fsck -fn` output in `serial.host.log` is *recorded*, not asserted: per
gotcha 14 it reports xattr and bitmap damage on every run, which is expected and
is not a failure. [ACCEPTANCE.md](../ACCEPTANCE.md) records a full run;
[.github/workflows/ci.yml](../.github/workflows/ci.yml) runs the same thing on
pushes to `main` and on pull requests, plus a `ROLLBACK=1` boot that has to come
up on `prevboot` and the `GUARD=1` regression in `guard-direct/`.

The same checks run against the self-bootable image:

```sh
AUTO=1 nix run .#boot-image
```

It must pass the same two boots and ssh checks with no `-kernel`/`-initrd`/
`-append`; the serial transcript starts at SeaBIOS and Limine, and stage1 must
mount `/dev/vda2`. `AUTO=1 ROLLBACK=1 nix run .#boot-image` on the same state
disk must come up on `prevboot` via Limine's second entry. CI runs both direct
and image acceptance plus their rollbacks, with the image run in
`image-acceptance/` so its state disk and transcripts are separate, and runs the
automatic-rollback regression in `guard-direct/` and `guard-image/`.

Automatic rollback has a regression of its own in both modes:

```sh
AUTO=1 GUARD=1 nix run
AUTO=1 GUARD=1 nix run .#boot-image
```

It starts from a fresh state disk and runs the three boots described under
"Rolling back": a good boot confirms, the next boot tries the deliberately
broken copy once without confirming, and the third falls back to `prevboot`
automatically. CI uploads its `serial-guard-*.log` transcripts with the others.

## Deliberately not supported

* an installer, partitioning a physical disk, or writing to a physical disk (the
  bootable image is built by Nix and attached read-only);
* bare metal, UEFI, PXE, or installing a bootloader on a physical disk. Direct
  boot has no bootloader; image mode uses Limine's BIOS build through SeaBIOS
  inside QEMU (see README "Why not ownerboot / kexec?");
* `aarch64`, and any platform the acceptance does not exercise;
* multi-user, passwords, or account management;
* hot switching, automatic rollback when there is no usable fallback
  (`prevboot`, confirmed `booted-generation` or a distinct command-line
  configuration), and rescue tooling beyond the shells on the serial console;
* repairing the state disk with `e2fsck` (see gotcha 14).

Where the behaviour above is implemented, for when the document and the code
disagree — the code wins:

* state disk creation, key generation, port checks: `scripts/run-vm.sh`;
* generation order, overlayfs, `state-sync`, fallbacks: `stage1-init.sh`;
* the bootable image, Limine config and kernel copy patch: `boot-image.nix`,
  `scripts/make-bootable-image.sh`, `scripts/patch-boot-kernel.py`;
* image mode (disk attachment, state-disk SSH seeding, Limine rollback
  keystrokes): `scripts/run-vm.sh`;
* profiles and the `prevboot` handover: `scripts/dictyonos-switch`;
* the acceptance the claims above come from: `ACCEPTANCE.md`.
