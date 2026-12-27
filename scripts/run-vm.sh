#!/usr/bin/env bash
#
# dictyonos/scripts/run-vm.sh -- boot dictyonos under QEMU.
#
# Two boot paths are supported:
#
#   Direct kernel boot (the default): the Asterinas ELF goes straight to QEMU
#   with -kernel, the stage-1 initramfs with -initrd, and the sixos closure as
#   an ext2 -drive. Neither GRUB nor sixos ownerboot/kexec is involved.
#
#   Image boot (DICTYONOS_BOOT_IMAGE=... or IMAGE=..., or nix run
#   .#boot-image): QEMU gets no -kernel/-initrd/-append. SeaBIOS boots the raw
#   disk image, Limine reads its own config and loads the multiboot2 kernel copy
#   and initramfs, and stage1-init mounts partition 2 of the same image as the
#   read-only root (root=/dev/vda2).
#
# Two disks are attached:
#
#   /dev/vda  the system image, read-only. In direct mode it is the whole ext2
#             rootfs; in image mode it is the raw disk image (partition 1 is
#             the FAT boot partition, partition 2 the ext2 rootfs). It is a
#             content-addressed artifact shared through the Nix store (or a
#             release image), so it must never be written to.
#   /dev/vdb  a small writable state disk, created on first run and reused
#             afterwards. stage1 grafts it over /var. EPHEMERAL=1 throws it
#             away and starts from a blank one.
#
# Usage:
#   ./scripts/run-vm.sh                 interactive serial console
#   AUTO=1 ./scripts/run-vm.sh          boot, run the acceptance checks, exit
#   AUTO=1 BOOT2=0 ./scripts/run-vm.sh  only the first of the two acceptance boots
#   AUTO=1 GUARD=1 ./scripts/run-vm.sh  automatic-rollback regression (three boots)
#   EPHEMERAL=1 ./scripts/run-vm.sh     start with a blank state disk
#   NET=0 ./scripts/run-vm.sh           boot without a NIC (and without ssh)
#   TIMEOUT=300 ./scripts/run-vm.sh     give up after N seconds
#   DICTYONOS_BOOT_IMAGE=img ./scripts/run-vm.sh   boot the disk image instead
#
# AUTO=1 boots the machine twice against the same state disk: the first boot runs
# the acceptance checks and writes state, the second proves that the state (and
# dropbear's host key) survived the reboot. See "acceptance" below.
#
# AUTO=1 GUARD=1 runs the automatic boot guard regression instead (see
# "run_guard_regression" below): it boots a good generation and switches
# nextboot to a deliberately broken copy, boots the broken generation once
# (stage1 counts the unconfirmed attempt and the broken userspace never
# confirms), then boots again and requires stage1 to have fallen back to
# prevboot on its own after that ONE unconfirmed attempt. GUARD=1 always
# starts from a fresh state disk.
#
# Environment (all optional):
#   DICTYONOS_KERNEL_ELF / DICTYONOS_INITRAMFS / DICTYONOS_ROOTFS / DICTYONOS_CONFIG
#       override the artifacts (nix run sets these for you)
#   DICTYONOS_BOOT_IMAGE (alias IMAGE)
#       boot this self-bootable disk image instead of using direct kernel boot.
#       The kernel, initramfs, command line and rootfs then come from the image
#       (limine.conf); KERNEL_ELF/INITRAMFS/ROOTFS/CONFIG/CMDLINE are ignored.
#       The SSH public key cannot be passed on an embedded command line, so in
#       image mode it is seeded into /root/.ssh/authorized_keys on the state
#       disk instead, and ROLLBACK=1 selects the prevboot entry in the Limine
#       menu (in AUTO mode the launcher sends the arrow/enter keystrokes).
#   DICTYONOS_STATE / DICTYONOS_WORKDIR   where the state disk lives
#   SSH_KEY / SSH_PORT / SSH_BIND / SSH_WAIT
#       ssh keypair, forwarded port, bind address and timeout. SSH_BIND defaults
#       to 127.0.0.1 so the guest's root SSH is not exposed to the LAN; the
#       port-in-use check, ssh/ssh-keyscan probes and shutdown check all use it.
#       It takes an IPv4 address or hostname (IPv6 literals are rejected); a
#       wildcard 0.0.0.0 bind is probed on 127.0.0.1.
#   SERIAL_LOG / SERIAL_LOG_BOOT2 / SERIAL_LOG_HOST
#       where the boot-1 transcript, the boot-2 transcript and the host-side
#       evidence (ssh, e2fsck, debugfs) are written
#   SERIAL_LOG_GUARD_SETUP / SERIAL_LOG_GUARD_BROKEN / SERIAL_LOG_GUARD_ROLLBACK
#       the three GUARD=1 transcripts; they default to
#       ${SERIAL_LOG%.log}-guard-setup.log, -guard-broken.log and
#       -guard-rollback.log, and apply to both direct boot and image mode
#       (image mode uses the same variables)
#   MEM, SMP, CPU, QEMU_BIN, ENABLE_KVM, NET, AUTO, AUTO_WAIT, BOOT2, TIMEOUT,
#   STEP_WAIT, HALT_WAIT, CMDLINE, GUARD, GUARD_FAIL_WAIT, GUARD_BROKEN_SETTLE,
#   EPHEMERAL, ROLLBACK
#       remaining knobs. EPHEMERAL=1 recreates the state disk; GUARD=1 always
#       starts from a fresh state disk. GUARD_FAIL_WAIT and GUARD_BROKEN_SETTLE
#       tune the broken-boot wait and settle times.
#
# HALT_WAIT has to cover the whole scripted sequence: the machine only goes away
# after the acceptance steps have been typed and answered, and the host notices
# the moment it does -- either because QEMU exited by itself after the guest's
# poweroff, or because the guest halted and this script stopped it.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"

KERNEL_ELF="${DICTYONOS_KERNEL_ELF:-}"
ROOTFS="${DICTYONOS_ROOTFS:-}"
CONFIG="${DICTYONOS_CONFIG:-}"
INITRAMFS="${DICTYONOS_INITRAMFS:-}"
BOOT_IMAGE="${DICTYONOS_BOOT_IMAGE:-${IMAGE:-}}"

if [ -n "$BOOT_IMAGE" ]; then
  # Image mode needs no separate artifacts.
  if [ ! -e "$BOOT_IMAGE" ]; then
    echo "error: missing boot image $BOOT_IMAGE" >&2
    echo "       build it first: nix build .#bootImage" >&2
    exit 1
  fi
else
  # Called through nix run, the launcher exports all four of these. Called from
  # a checkout, this asks the flake for whatever is missing (a no-op once built).
  # A prebuilt bundle exports the three artifacts and CMDLINE instead of CONFIG:
  # it has no sixos configuration closure to read boot/kernel-params from, and it
  # must not need Nix at all. So resolve each artifact on its own.
  if [ -z "${CMDLINE:-}" ] && [ -z "$CONFIG" ]; then
    CONFIG="$(nix build --no-link --print-out-paths "$ROOT#system")"
  fi
  [ -n "$KERNEL_ELF" ] || KERNEL_ELF="$(nix build --no-link --print-out-paths "$ROOT#kernel")/asterinas-osdk-bin.elf"
  [ -n "$ROOTFS" ] || ROOTFS="$(nix build --no-link --print-out-paths "$ROOT#rootfs")"
  [ -n "$INITRAMFS" ] || INITRAMFS="$(nix build --no-link --print-out-paths "$ROOT#initramfs")/initrd"
fi

MEM="${MEM:-8G}"
SMP="${SMP:-1}"
NET="${NET:-1}"
GUARD="${GUARD:-0}"
TIMEOUT="${TIMEOUT:-240}"
QEMU_BIN="${QEMU_BIN:-qemu-system-x86_64}"
SSH_PORT="${SSH_PORT:-2222}"
SSH_BIND="${SSH_BIND:-127.0.0.1}"
# QEMU binds the forwarding rule on SSH_BIND; every host-side probe connects
# to the same address. A wildcard bind is probed on loopback instead.
SSH_ADDR="$SSH_BIND"
case "$SSH_BIND" in
  0.0.0.0) SSH_ADDR=127.0.0.1 ;;
  *:* )
    echo "error: SSH_BIND=$SSH_BIND: IPv6 bind addresses are not supported; use an IPv4 address" >&2
    exit 1
    ;;
esac
LOG="${SERIAL_LOG:-$PWD/serial.log}"
LOG2="${SERIAL_LOG_BOOT2:-${LOG%.log}-boot2.log}"
GLOG_SETUP="${SERIAL_LOG_GUARD_SETUP:-${LOG%.log}-guard-setup.log}"
GLOG_BROKEN="${SERIAL_LOG_GUARD_BROKEN:-${LOG%.log}-guard-broken.log}"
GLOG_ROLLBACK="${SERIAL_LOG_GUARD_ROLLBACK:-${LOG%.log}-guard-rollback.log}"
HOST_LOG="${SERIAL_LOG_HOST:-${LOG%.log}.host.log}"
WORKDIR="${DICTYONOS_WORKDIR:-$PWD/.dictyonos-vm}"
STATE="${DICTYONOS_STATE:-$WORKDIR/state.ext2}"

if [ -z "${AUTO_WAIT:-}" ]; then
  # The image boot waits for Limine's timeout (5 s) before the kernel starts,
  # so leave a little more room than the direct-boot default before typing.
  if [ -n "$BOOT_IMAGE" ]; then AUTO_WAIT=45; else AUTO_WAIT=30; fi
fi

if [ -z "$BOOT_IMAGE" ]; then
  for f in "$KERNEL_ELF" "$ROOTFS" "$INITRAMFS"; do
    if [ ! -e "$f" ]; then
      echo "error: missing $f" >&2
      echo "       build the artifacts first: nix build .#rootfs" >&2
      exit 1
    fi
  done
fi

# ---------------------------------------------------------------- state disk
# Fail immediately if another VM is still holding the forwarded port: QEMU
# would otherwise abort with "Could not set up host forwarding rule" and the
# run would sit through the full TIMEOUT for nothing. This check runs before
# the state disk is created or wiped, so a port conflict can never corrupt an
# existing VM's state disk, and before image mode seeds a key into it.
if [ "$NET" != "0" ] && (exec 3<>"/dev/tcp/$SSH_ADDR/$SSH_PORT") 2>/dev/null; then
  echo "error: $SSH_ADDR:$SSH_PORT is already in use (another dictyonos VM?)" >&2
  echo "       stop it, or set SSH_PORT=<other port>" >&2
  exit 1
fi

mkdir -p "$WORKDIR"
if [ "${EPHEMERAL:-0}" = "1" ] \
   || { [ "${AUTO:-0}" = "1" ] && [ "${GUARD:-0}" = "1" ]; } \
   || [ ! -e "$STATE" ]; then
  echo "==> creating a 512 MiB state disk at $STATE"
  rm -f "$STATE"
  truncate -s 512M "$STATE"
  mkfs.ext2 -q -F "$STATE"
fi

# ------------------------------------------------------------------ ssh keys
# A throwaway keypair is generated on the host and the public half is handed to
# the guest on the kernel command line. The blob carries no whitespace, which is
# what makes it survive the kernel splitting /proc/cmdline on spaces.
#
# Image mode has no host-supplied command line, so the key is written into the
# state disk instead. stage1 mounts that disk at /var and the rootfs makes /root
# a symlink to /var/root, so /root/.ssh/authorized_keys on the state disk is
# exactly the file dropbear reads. dropbear only rewrites that file when
# dictyonos.ssh_key= is on the command line, which never happens in image mode.
EXTRA_CMDLINE=""
SSH_KEY_TYPE=""
SSH_KEY_BLOB=""

# Read and validate the public half of SSH_KEY. Both modes pass the key to the
# guest (direct mode on the kernel command line, image mode into
# authorized_keys), so a malformed key has to fail here instead of producing an
# unbootable command line or an authorized_keys file dropbear quietly ignores.
read_ssh_public_key() {
  if [ ! -s "$SSH_KEY.pub" ]; then
    echo "error: missing ssh public key $SSH_KEY.pub" >&2
    exit 1
  fi
  SSH_KEY_TYPE=""
  SSH_KEY_BLOB=""
  read -r SSH_KEY_TYPE SSH_KEY_BLOB _ < "$SSH_KEY.pub" || true
  case "$SSH_KEY_TYPE" in
    ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp256|ecdsa-sha2-nistp384|ecdsa-sha2-nistp521|sk-ssh-ed25519@openssh.com|sk-ecdsa-sha2-nistp256@openssh.com) ;;
    *)
      echo "error: unsupported ssh public key type '$SSH_KEY_TYPE' in $SSH_KEY.pub" >&2
      echo "       expected an OpenSSH public key line: '<type> <base64>[ comment]'" >&2
      exit 1
      ;;
  esac
  if [ -z "$SSH_KEY_BLOB" ] || ! printf '%s' "$SSH_KEY_BLOB" | base64 -d >/dev/null 2>&1; then
    echo "error: invalid ssh public key base64 in $SSH_KEY.pub" >&2
    exit 1
  fi
}

if [ "$NET" != "0" ]; then
  SSH_KEY="${SSH_KEY:-$WORKDIR/id_ed25519}"
  if [ ! -f "$SSH_KEY" ]; then
    ssh-keygen -q -t ed25519 -N "" -C dictyonos -f "$SSH_KEY"
  fi
  read_ssh_public_key
  if [ -n "$BOOT_IMAGE" ]; then
    echo "==> seeding the ssh public key into $STATE:/root/.ssh/authorized_keys"
    auth_tmp="$WORKDIR/authorized_keys.seed.$$"
    existing_tmp="$WORKDIR/authorized_keys.prev.$$"
    rm -f "$auth_tmp" "$existing_tmp"
    LC_ALL=C debugfs -R "dump /root/.ssh/authorized_keys \"$existing_tmp\"" "$STATE" >/dev/null 2>&1 || true
    if [ -s "$existing_tmp" ]; then
      # Keep user-installed keys, but drop any previous copy of the key being
      # installed and any managed line (old comment 'dictyonos' or the current
      # 'dictyonos-managed'), so repeated runs replace one line instead of
      # appending duplicates.
      awk -v type="$SSH_KEY_TYPE" -v blob="$SSH_KEY_BLOB" '
        NF == 0 { next }
        $1 == type && $2 == blob { next }
        $NF == "dictyonos-managed" || $NF == "dictyonos" { next }
        { print }
      ' "$existing_tmp" > "$auth_tmp"
    else
      : > "$auth_tmp"
    fi
    printf '%s %s dictyonos-managed\n' "$SSH_KEY_TYPE" "$SSH_KEY_BLOB" >> "$auth_tmp"
    rm -f "$existing_tmp"
    debugfs -w -R "mkdir /root" "$STATE" >/dev/null 2>&1 || true
    debugfs -w -R "sif /root mode 040700" "$STATE" >/dev/null 2>&1 || true
    debugfs -w -R "mkdir /root/.ssh" "$STATE" >/dev/null 2>&1 || true
    debugfs -w -R "rm /root/.ssh/authorized_keys" "$STATE" >/dev/null 2>&1 || true
    debugfs -w -R "write \"$auth_tmp\" /root/.ssh/authorized_keys" "$STATE" >/dev/null
    debugfs -w -R "sif /root/.ssh/authorized_keys mode 0100600" "$STATE" >/dev/null
    debugfs -w -R "sif /root/.ssh mode 040700" "$STATE" >/dev/null
    rm -f "$auth_tmp"
  else
    EXTRA_CMDLINE="dictyonos.ssh_key_type=$SSH_KEY_TYPE dictyonos.ssh_key=$SSH_KEY_BLOB"
  fi
fi

if [ -n "$BOOT_IMAGE" ]; then
  if [ -n "${CMDLINE:-}" ]; then
    echo "warning: CMDLINE is ignored in image mode; the command line is in the image's limine.conf" >&2
  fi
  CMDLINE="(from the image's limine.conf; root=/dev/vda2)"
  # ROLLBACK=1 is carried by the limine.conf prevboot entry in image mode: AUTO
  # sends the menu keystrokes (see auto_rollback), interactive users pick the
  # "dictyonos (prevboot, rollback)" entry in the Limine menu.
else
  CMDLINE="${CMDLINE:-$(cat "$CONFIG/boot/kernel-params")}"
  CMDLINE="$CMDLINE $EXTRA_CMDLINE"
  # ROLLBACK=1 asks the machine to start the generation kept as prevboot instead of
  # the one that is selected now. stage1-init reads the marker off this command
  # line, so it is the same mechanism a person would use by hand.
  if [ "${ROLLBACK:-0}" = "1" ]; then
    CMDLINE="$CMDLINE dictyonos.rollback=1"
  fi
fi

ACCEL_ARGS=()
if [ "${ENABLE_KVM:-1}" = "1" ] && [ -e /dev/kvm ]; then
  ACCEL_ARGS=(-accel kvm)
  # A named CPU model only works under KVM when the host supports every feature
  # it implies; the host CPU is the safe default.
  CPU="${CPU:-host}"
else
  # Without KVM, QEMU falls back to TCG, which does not expose the host CPU. Use
  # a named model that still provides x2apic and vmx, which the kernel uses.
  CPU="${CPU:-Icelake-Server,+x2apic,+vmx}"
fi

NET_ARGS=()
if [ "$NET" != "0" ]; then
  # QEMU user-mode networking: 10.0.2.0/24, gateway 10.0.2.2, DNS 10.0.2.3, and
  # tcp/<SSH_BIND>:<SSH_PORT> on the host forwarded to port 22 in the guest.
  # Bind 127.0.0.1 by default so the VM's root SSH is not exposed to the LAN.
  NET_ARGS=(
    -netdev "user,id=net0,hostfwd=tcp:${SSH_BIND}:${SSH_PORT}-:22"
    -device "virtio-net-pci,netdev=net0,disable-legacy=on,disable-modern=off"
  )
fi

QEMU_ARGS=(
  -machine q35,kernel-irqchip=split
  -cpu "$CPU"
  -smp "$SMP"
  -m "$MEM"
  --no-reboot
  -nographic
  -display none
  -monitor none
  -serial stdio
  # Asterinas turns a poweroff into a write to QEMU's isa-debug-exit port, and it
  # assumes exactly this device (ostd/src/arch/x86/power.rs: iobase 0xf4, iosize
  # 4). Without it the write goes nowhere, the kernel falls back to halting the
  # CPUs, and QEMU sits there until TIMEOUT. With it, `poweroff -f` in the guest
  # makes QEMU exit on its own with status (0x10 << 1) | 1 = 33.
  -device isa-debug-exit,iobase=0xf4,iosize=0x04
  ${ACCEL_ARGS[@]+"${ACCEL_ARGS[@]}"}
)

if [ -n "$BOOT_IMAGE" ]; then
  # No -kernel/-initrd/-append: SeaBIOS boots the image directly. The image is
  # attached modern-only virtio-blk (the same device model as the direct-boot
  # rootfs; QEMU 8.2 and 11's SeaBIOS both boot from it) so Asterinas sees it as
  # /dev/vda, and stage1 mounts its second partition as root=/dev/vda2.
  QEMU_ARGS+=(
    -boot order=c
    -drive if=none,format=raw,id=bootimage,file="$BOOT_IMAGE",readonly=on
    -device virtio-blk-pci,bus=pcie.0,addr=0xc,drive=bootimage,serial=vboot,disable-legacy=on,disable-modern=off,queue-size=64,num-queues=1,request-merging=off,backend_defaults=off,discard=off,write-zeroes=off,event_idx=off,indirect_desc=off,queue_reset=off
  )
else
  QEMU_ARGS+=(
    -kernel "$KERNEL_ELF"
    -initrd "$INITRAMFS"
    -append "$CMDLINE"
    -drive if=none,format=raw,id=rootfs,file="$ROOTFS",readonly=on
    -device virtio-blk-pci,bus=pcie.0,addr=0xc,drive=rootfs,serial=vrootfs,disable-legacy=on,disable-modern=off,queue-size=64,num-queues=1,request-merging=off,backend_defaults=off,discard=off,write-zeroes=off,event_idx=off,indirect_desc=off,queue_reset=off
  )
fi

QEMU_ARGS+=(
  -drive if=none,format=raw,id=state,file="$STATE"
  -device virtio-blk-pci,bus=pcie.0,addr=0xd,drive=state,serial=vstate,disable-legacy=on,disable-modern=off,queue-size=64,num-queues=1,request-merging=off,backend_defaults=off,discard=off,write-zeroes=off,event_idx=off,indirect_desc=off,queue_reset=off
  -device virtio-serial-pci,disable-legacy=on,disable-modern=off
  -object rng-random,id=rng0,filename=/dev/urandom
  -device virtio-rng-pci,bus=pcie.0,addr=0x9,disable-legacy=on,disable-modern=off,rng=rng0
  ${NET_ARGS[@]+"${NET_ARGS[@]}"}
)

if [ -n "$BOOT_IMAGE" ]; then
  echo "==> dictyonos (image boot: Limine + multiboot2, no host -kernel/-initrd/-append)"
  echo "    image  : $BOOT_IMAGE (read-only vda; FAT boot p1 + ext2 root p2)"
  echo "    state  : $STATE (writable vdb)"
  echo "    net    : $NET"
  if [ "$NET" != "0" ]; then
    echo "    ssh    : ssh -i $SSH_KEY -p $SSH_PORT root@$SSH_ADDR"
  fi
  if [ "${ROLLBACK:-0}" = "1" ]; then
    if [ "${AUTO:-0}" = "1" ]; then
      echo "    rollback: selects the 'dictyonos (prevboot, rollback)' Limine entry"
    else
      echo "    rollback: pick 'dictyonos (prevboot, rollback)' in the Limine menu within 5 s (AUTO=1 lets the launcher send the keys)"
    fi
  fi
  echo "    poweroff: isa-debug-exit on port 0xf4; the guest stops the machine itself"
  echo "    cmdline: $CMDLINE"
else
  echo "==> dictyonos"
  echo "    kernel : $KERNEL_ELF"
  echo "    initrd : $INITRAMFS"
  echo "    rootfs : $ROOTFS (read-only vda)"
  echo "    state  : $STATE (writable vdb)"
  echo "    net    : $NET"
  if [ "$NET" != "0" ]; then
    echo "    ssh    : ssh -i $SSH_KEY -p $SSH_PORT root@$SSH_ADDR"
  fi
  echo "    poweroff: isa-debug-exit on port 0xf4; the guest stops the machine itself"
  echo "    cmdline: $CMDLINE"
fi
echo

# The transcript goes through a process substitution rather than a pipeline, and
# the shell is replaced by `timeout` itself: that keeps the PID of the pipeline
# element equal to the PID of `timeout`, which is the process stop_vm() has to
# signal (see below), and it keeps QEMU's stdin connected to the feeder.
run_qemu() {
  exec > >(tee "$1") 2>&1
  exec timeout --foreground "$TIMEOUT" "$QEMU_BIN" "${QEMU_ARGS[@]}"
}

# Poll for a real ssh handshake and show it in the transcript. $1 is where the
# host key this boot presents (as a client sees it) is recorded.
verify_ssh() {
  local deadline=$((SECONDS + ${SSH_WAIT:-120}))
  local opts=(-i "$SSH_KEY" -p "$SSH_PORT"
              -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null
              -o BatchMode=yes -o ConnectTimeout=3)
  echo "==> waiting for sshd on $SSH_ADDR:$SSH_PORT"
  while [ "$SECONDS" -lt "$deadline" ]; do
    if ssh "${opts[@]}" root@"$SSH_ADDR" "echo SSH-OK" 2>/dev/null | grep -q SSH-OK; then
      echo "==> ssh handshake succeeded; running a remote command"
      ssh "${opts[@]}" root@"$SSH_ADDR" "uname -a; cat /proc/1/comm; echo SSH-REMOTE-OK"
      # Boot 2 has to present this same key: that is what proves dropbear reused
      # the host key it stored on the state disk instead of making a new one.
      ssh-keyscan -p "$SSH_PORT" -t ed25519 "$SSH_ADDR" 2>/dev/null | grep -v '^#' >"$1" || true
      return 0
    fi
    sleep 2
  done
  echo "==> ssh handshake FAILED within ${SSH_WAIT:-120}s" >&2
  return 1
}

# ------------------------------------------------------- host-side checks

# Asterinas powers the machine off by writing 0x10 to QEMU's isa-debug-exit port,
# so with the -device above QEMU exits by itself and the guest's `poweroff -f` is
# a real poweroff: no halt-to-nowhere, no misleading "terminating on signal 15
# (timeout)" line in the transcript. Two endings are still possible, and this
# function has to notice whichever comes first:
#
#   the guest exits QEMU        there is no "Halting the machine" line -- the
#                               kernel writes the port and the process is gone
#   the guest halts instead     no device, or a kernel without it; the CPUs spin
#                               and only "Halting the machine" announces it
VM_HALTED=0
wait_for_halt() {
  VM_HALTED=0
  local deadline=$((SECONDS + ${2:-${HALT_WAIT:-240}}))
  while [ "$SECONDS" -lt "$deadline" ]; do
    if grep -q "Halting the machine" "$1" 2>/dev/null; then
      VM_HALTED=1
      return 0
    fi
    kill -0 "$VM_PID" 2>/dev/null || return 0
    sleep 1
  done
  return 1
}

# The second boot reuses the same forwarded port and the same state disk, so the
# first machine has to be *gone*: QEMU holds the port for as long as it lives,
# which makes the port a usable proof that the process ended and not just the
# guest.
stop_vm() {
  kill -TERM "$VM_PID" 2>/dev/null || true
  VM_STATUS=0
  wait "$VM_PID" 2>/dev/null || VM_STATUS=$?
  sleep 1 # let tee finish writing the transcript
  if [ "$NET" = "0" ]; then
    return 0
  fi
  local n
  for n in $(seq 1 20); do
    if ! (exec 3<>"/dev/tcp/$SSH_ADDR/$SSH_PORT") 2>/dev/null; then
      return 0
    fi
    sleep 0.5
  done
  echo "==> warning: $SSH_ADDR:$SSH_PORT is still held after stopping the VM" >&2
  return 1
}

# Turn QEMU's exit status into a sentence the transcript can be read for, and say
# whether it is the ending this script wants. Asterinas exits the machine with
# 0x10 for success and 0x20 for failure, and QEMU doubles the value and sets the
# low bit: 33 means the guest powered the machine off, 65 means it gave up.
# 124 is `timeout` firing, i.e. the machine never stopped at all.
report_stop() {
  local label="$1"
  case "$VM_STATUS" in
  33)
    echo "==> $label: the guest powered the machine off; QEMU exited by itself with 33 (isa-debug-exit 0x10, no timeout)" \
      | tee -a "$HOST_LOG"
    return 0 ;;
  65)
    echo "==> $label: the guest asked QEMU to exit with a failure status (65 = 0x20)" >&2
    return 1 ;;
  124)
    echo "==> $label: TIMEOUT expired while the machine was still running" >&2
    return 1 ;;
  0)
    echo "==> $label: QEMU exited on its own without a poweroff request" >&2
    return 1 ;;
  *)
    if [ "$VM_STATUS" -eq 143 ] && [ "${VM_HALTED:-0}" = "1" ]; then
      echo "==> $label: the guest halted; this script stopped the machine (signal $((VM_STATUS - 128)))"
      return 0
    fi
    if [ "$VM_STATUS" -ge 128 ]; then
      echo "==> $label: QEMU died on signal $((VM_STATUS - 128)) (exit status $VM_STATUS)" >&2
      return 1
    fi
    echo "==> $label: QEMU exited with status $VM_STATUS" >&2
    return 1 ;;
  esac
}

# Everything the guest wrote, read back by the host. debugfs opens the image
# without mounting it, so the host never has to trust a clean shutdown -- and
# e2fsck -fn reports the metadata state of the image.
dump_state() {
  local label="$1" f base
  base="$(basename "$STATE")"
  {
    echo
    # e2fsck prints the path it was given, so cd into the directory and hand it
    # the bare name: the transcript then carries no absolute host path.
    echo "== $label: e2fsck -fn $base =="
    rc=0
    (cd "$(dirname "$STATE")" && LC_ALL=C e2fsck -fn "$base") 2>&1 || rc=$?
    if [ "$rc" -ne 0 ]; then
      echo "e2fsck exit status: $rc"
    fi
    for f in /persist-early /persist-late /log/state-sync/current; do
      echo "== $f =="
      LC_ALL=C debugfs -R "cat $f" "$STATE" 2>/dev/null || true
    done
    echo "== /lib/dropbear =="
    LC_ALL=C debugfs -R "ls -l /lib/dropbear" "$STATE" 2>/dev/null || true
  } | tee -a "$HOST_LOG"
  rm -f "$WORKDIR/hostkey.file.$label"
  LC_ALL=C debugfs -R "dump /lib/dropbear/dropbear_ed25519_host_key \"$WORKDIR/hostkey.file.$label\"" \
    "$STATE" >/dev/null 2>&1 || true
}

# The host key a client saw, boot 1 against boot 2.
compare_host_keys() {
  {
    echo
    echo "== dropbear host key, as a client sees it =="
    if cmp -s "$WORKDIR/hostkey.scan.boot1" "$WORKDIR/hostkey.scan.boot2"; then
      echo "both boots presented the same key:"
      cat "$WORKDIR/hostkey.scan.boot1"
    else
      echo "MISMATCH between the two boots:"
      echo "  boot 1: $(cat "$WORKDIR/hostkey.scan.boot1" 2>/dev/null)"
      echo "  boot 2: $(cat "$WORKDIR/hostkey.scan.boot2" 2>/dev/null)"
    fi
  } | tee -a "$HOST_LOG"
  cmp -s "$WORKDIR/hostkey.scan.boot1" "$WORKDIR/hostkey.scan.boot2"
}

# The state disk after boot 2: the files the first boot wrote, and the host key
# dropbear must have reused rather than regenerated.
compare_state() {
  local rc=0 early late keys
  early="$(LC_ALL=C debugfs -R 'cat /persist-early' "$STATE" 2>/dev/null | tr -d '\r\n')"
  late="$(LC_ALL=C debugfs -R 'cat /persist-late' "$STATE" 2>/dev/null | tr -d '\r\n')"
  if cmp -s "$WORKDIR/hostkey.file.boot1" "$WORKDIR/hostkey.file.boot2"; then
    keys="byte-identical to boot 1"
  else
    keys="CHANGED since boot 1"
    rc=1
  fi
  {
    echo
    echo "== after boot 2, read from the state disk =="
    echo "persist-early: '$early'"
    echo "persist-late:  '$late'"
    echo "host key:      $keys"
  } | tee -a "$HOST_LOG"
  [ "$early" = "early" ] || rc=1
  [ "$late" = "late" ] || rc=1
  return "$rc"
}

# Wait for a fixed string to appear in a transcript.
wait_log() {
  local log="$1" pat="$2" deadline=$((SECONDS + ${3:-120}))
  while [ "$SECONDS" -lt "$deadline" ]; do
    grep -qa "$pat" "$log" 2>/dev/null && return 0
    sleep 1
  done
  return 1
}

# Read a file, or a symlink target, out of the state disk without mounting it.
state_cat() {
  LC_ALL=C debugfs -R "cat $1" "$STATE" 2>/dev/null | tr -d '\r\n'
}
state_link() {
  local out
  out="$(LC_ALL=C debugfs -R "stat $1" "$STATE" 2>/dev/null | sed -n 's/^Fast link dest: "\(.*\)"$/\1/p')"
  if [ -n "$out" ]; then
    printf '%s' "$out"
  else
    LC_ALL=C debugfs -R "cat $1" "$STATE" 2>/dev/null | tr -d '\r\n'
  fi
}

# ------------------------------------------------------------------ acceptance
# AUTO=1 boots the machine twice against the same state disk.
#
#   boot 1  the acceptance checks: what the kernel reports, that sixos'
#           activation reached s6-rc, that every longrun is up, that the system
#           disk is read-only and the state disk writable, that the network came
#           up, that Lix evaluates on a read-only store, and that /var reaches
#           the state disk. The host verifies ssh in parallel and then reads the
#           image back with dump_state.
#   boot 2  a fresh machine on that same state disk: the files written by boot 1
#           must still be there with the same contents, and dropbear must present
#           the same host key.
#
# The commands are typed into the guest's serial getty one step at a time. Fixed
# sleeps cannot pace this: one step deliberately sleeps 35 seconds waiting for
# the state-sync tick, and when the host runs ahead the guest's tty echoes the
# next commands while the current one is still running. The transcript then
# interleaves, and anything that cuts it at a marker loses output that was still
# coming. So every step ends with a sentinel that the feeder waits for, typed as
#     echo DICTYONOS-OK-"07"
# so that the echo of the command (the tty echoes what the host types) does not
# itself contain the string being waited for -- only the guest's output does.
AUTO_MARK=0
auto() {
  local mark deadline
  AUTO_MARK=$((AUTO_MARK + 1))
  mark="$(printf '%02d' "$AUTO_MARK")"
  printf '%s; echo DICTYONOS-OK-"%s"\n' "$1" "$mark"
  deadline=$((SECONDS + ${STEP_WAIT:-90}))
  while [ "$SECONDS" -lt "$deadline" ]; do
    if grep -q "DICTYONOS-OK-$mark" "$CURRENT_LOG" 2>/dev/null; then
      sleep 1
      return 0
    fi
    sleep 1
  done
  echo "==> step $AUTO_MARK got no answer from the guest within ${STEP_WAIT:-90}s" >&2
  printf 'DICTYONOS-STEP-TIMEOUT-%s\n' "$mark" >> "$HOST_LOG"
  return 0
}

auto_boot1() {
  sleep "${AUTO_WAIT:-30}"
  echo ""
  # No parentheses: the console shell is busybox ash, and an unquoted "(" in a
  # typed-in line makes it abort the whole line with a syntax error.
  auto "echo ==== DICTYONOS ACCEPTANCE boot 1 ===="
  auto "uname -a"
  auto "cat /proc/version 2>/dev/null; cat /proc/1/comm 2>/dev/null"
  auto "echo ---- PID 1 ----; readlink /proc/1/exe; ps aux 2>/dev/null"
  # Non-empty means sixos' activation reached s6-rc-init. If it did not, it
  # aborted somewhere in its linkify pass and the machine is sitting in the
  # s6-linux-init early getty with no services at all.
  auto "echo ---- s6 ----; if [ -d /run/s6-rc ]; then echo activation-completed; else echo activation-FAILED; fi; ls /run/service"
  auto "echo ---- svstat ----; for s in ssh ssh-log lix-daemon lix-daemon-log state-sync s6rc-oneshot-runner; do s6-svstat /run/service/\$s; done 2>&1"
  auto "echo ---- svclogs ----; echo '== ssh'; tail -25 /var/log/ssh/current 2>&1; echo '== lix-daemon'; tail -8 /var/log/lix-daemon/current 2>&1; echo '== state-sync'; tail -8 /var/log/state-sync/current 2>&1"
  # Persistence round-trip, run *before* anything else touches the store, so that
  # a failure here isolates the state disk rather than blaming whatever Lix did
  # to /nix/store's mount a moment later.  Only syncfs() on the state disk is
  # asked for: the system-wide sync(2) walks the read-only system disk too and
  # logs "block: failed to do Write ... IoError", which reads like a state-disk
  # failure but is not one.
  auto "echo ---- persist ----; echo early > /var/persist-early; sync -f /var/persist-early; echo targeted-sync-exit=\$?; cat /var/persist-early"
  auto "echo ---- disks ----; mount | grep -E 'vda|vdb|nix/store|/var'"
  # The devpts workaround has to keep working: Asterinas leaves the multiplexing
  # master at /dev/pts/ptmx and never creates /dev/ptmx itself, so stage1-init
  # links it. If upstream ever starts providing the node, this line shows it.
  auto "echo ---- ptmx ----; ls -l /dev/ptmx /dev/pts/ptmx 2>&1; ls /dev/pts 2>&1 | head -5"
  auto "echo ---- net ----; ip -o addr 2>/dev/null | head -4; cat /etc/resolv.conf 2>/dev/null; netstat -ltn 2>/dev/null | grep :22"
  auto "echo ---- LIX ----; nix --version"
  auto "nix eval --expr '1 + 1'"
  # The store is an overlay now, so prove the guest can really write into it:
  # one plain store object, then a real build through the daemon. Both land in
  # /var/nix-store-upper on /dev/vdb, which is what lets boot 2 find them.
  # Only syncfs() on the state disk is asked for, for the reason given above.
  auto "echo ---- store write ----; echo built-in-the-guest > /tmp/dictyonos-store-write.txt; nix store add-file /tmp/dictyonos-store-write.txt; echo add-file-exit=\$?; sync -f /var"
  auto "echo ---- build ----; nix build --no-link --print-out-paths --expr \"derivation { name = ''dictyonos-build-test''; system = ''x86_64-linux''; builder = ''/bin/sh''; args = [ ''-c'' ''echo built-in-the-guest > \\\$out'' ]; }\"; echo build-exit=\$?; sync -f /var"
  auto "echo ---- built content ----; ls -ld /nix/store/*-dictyonos-build-test /nix/store/*-dictyonos-store-write.txt; cat /nix/store/*-dictyonos-build-test; cat /nix/store/*-dictyonos-store-write.txt"
  # Generation switching. A second generation has to be a *different* store path
  # for this to mean anything, and the image carries exactly one configuration, so
  # the guest copies it to a second name first. That copy is a fixture, not a
  # hashed store path: it exists only so that the next boot has something else to
  # start. dictyonos-switch then records it in nextboot and keeps the booted
  # configuration as prevboot, on the state disk.
  auto "echo ---- generations ----; mkdir -p /nix/store/dictyonos-generation-2; cp -a /run/current-system/. /nix/store/dictyonos-generation-2/; echo copy-exit=\$?; dictyonos-switch /nix/store/dictyonos-generation-2; echo switch-exit=\$?; echo nextboot=\$(readlink /nix/var/nix/profiles/nextboot); echo prevboot=\$(readlink /nix/var/nix/profiles/prevboot); sync -f /var"
  # The late half of the round-trip deliberately syncs nothing itself: it waits
  # for the state-sync service's next tick, so the host-side debugfs read proves
  # the service (rather than this shell) committed the state disk.
  auto "echo ---- persist2 ----; echo late > /var/persist-late; sleep 35; cat /var/persist-late; ls -l /var/persist-late /var/persist-early; tail -3 /var/log/state-sync/current"
  auto "echo DICTYONOS-DONE"
  sleep 1
  echo "poweroff -f"
  sleep 5
}

auto_boot2() {
  sleep "${AUTO_WAIT:-30}"
  echo ""
  auto "echo ==== DICTYONOS ACCEPTANCE boot 2, same state disk ===="
  auto "echo ---- persistence ----; cat /var/persist-early; cat /var/persist-late; ls -l /var/persist-early /var/persist-late"
  auto "echo ---- host key ----; dropbearkey -y -f /var/lib/dropbear/dropbear_ed25519_host_key | tail -2"
  auto "echo ---- state-sync log ----; tail -3 /var/log/state-sync/current"
  auto "echo ---- store persistence ----; ls -ld /nix/store/*-dictyonos-build-test /nix/store/*-dictyonos-store-write.txt; cat /nix/store/*-dictyonos-build-test; cat /nix/store/*-dictyonos-store-write.txt"
  auto "echo ---- generation ----; echo nextboot=\$(readlink /nix/var/nix/profiles/nextboot); echo prevboot=\$(readlink /nix/var/nix/profiles/prevboot); ls -ld /nix/store/dictyonos-generation-2/boot/init"
  # The verdict is printed with its first word split off, so that this command
  # line -- which the tty echoes back -- does not itself contain the string the
  # host searches the transcript for.
  auto "set -- /nix/store/*-dictyonos-build-test; if [ \"\$(cat /var/persist-early 2>/dev/null)\" = early ] && [ \"\$(cat /var/persist-late 2>/dev/null)\" = late ] && [ -e \"\$1\" ]; then echo REBOOT-PERSISTENCE-\"OK\"; else echo REBOOT-PERSISTENCE-\"FAILED\"; fi"
  auto "echo DICTYONOS-DONE"
  sleep 1
  echo "poweroff -f"
  sleep 5
}

# The rollback boot: the same state disk the acceptance left behind, with
# dictyonos.rollback=1 on the kernel command line. Nothing here needs the full
# check list -- the question is which configuration the initramfs picked, and
# whether the machine still comes up on it.
auto_rollback() {
  if [ -n "$BOOT_IMAGE" ]; then
    # In image mode ROLLBACK=1 is a menu choice, not a host-supplied kernel
    # parameter: entry 1 boots nextboot and entry 2 is the same kernel with
    # dictyonos.rollback=1. Wait for the menu to appear in the transcript, then
    # send Down + Enter before Limine's timeout picks entry 1.
    local deadline=$((SECONDS + 30))
    while [ "$SECONDS" -lt "$deadline" ]; do
      if grep -qa "dictyonos (prevboot, rollback)" "$CURRENT_LOG" 2>/dev/null; then
        printf '\033[B'
        sleep 0.5
        printf '\r'
        break
      fi
      sleep 0.1
    done
    sleep 2
  fi
  sleep "${AUTO_WAIT:-30}"
  echo ""
  auto "echo ==== DICTYONOS ACCEPTANCE rollback boot, dictyonos.rollback=1 ===="
  auto "uname -a"
  auto "echo ---- generation ----; echo nextboot=\$(readlink /nix/var/nix/profiles/nextboot); echo prevboot=\$(readlink /nix/var/nix/profiles/prevboot); echo current=\$(readlink /run/current-system)"
  auto "echo DICTYONOS-DONE"
  sleep 1
  echo "poweroff -f"
  sleep 5
}

# --- automatic boot guard regression ---------------------------------------
# The setup boot leaves the state disk with booted-generation confirmed, then
# points nextboot at a copy of the running configuration whose bin/activate
# fails before s6-rc starts. The broken boot must count the unconfirmed attempt
# (and never confirm); the boot after it must find boot-attempts=1 and fall
# back to prevboot on its own, without dictyonos.rollback=1.
auto_guard_setup() {
  sleep "${AUTO_WAIT:-30}"
  echo ""
  auto "echo ==== DICTYONOS BOOT-GUARD setup ===="
  auto "i=0; while [ ! -s /var/lib/dictyonos/booted-generation ] && [ \$i -lt 60 ]; do sleep 1; i=\$((i+1)); done; echo ---- boot state ----; echo booted=\$(cat /var/lib/dictyonos/booted-generation 2>/dev/null); echo attempts=\$(cat /var/lib/dictyonos/boot-attempts 2>/dev/null); echo nextboot=\$(readlink /nix/var/nix/profiles/nextboot); echo prevboot=\$(readlink /nix/var/nix/profiles/prevboot); echo current=\$(readlink /run/current-system)"
  auto "echo ---- broken generation ----; rm -rf /nix/store/dictyonos-broken-generation; mkdir -p /nix/store/dictyonos-broken-generation; cp -a /run/current-system/. /nix/store/dictyonos-broken-generation/; echo copy-exit=\$?; chmod u+w /nix/store/dictyonos-broken-generation/bin /nix/store/dictyonos-broken-generation/bin/activate; head -1 /nix/store/dictyonos-broken-generation/bin/activate > /tmp/activate.broken; echo 'echo dictyonos-broken-generation: activate deliberately fails >&2; exit 1' >> /tmp/activate.broken; cp /tmp/activate.broken /nix/store/dictyonos-broken-generation/bin/activate; chmod +x /nix/store/dictyonos-broken-generation/bin/activate; head -2 /nix/store/dictyonos-broken-generation/bin/activate"
  auto "echo ---- switch to broken ----; dictyonos-switch /nix/store/dictyonos-broken-generation; echo switch-exit=\$?; echo nextboot=\$(readlink /nix/var/nix/profiles/nextboot); echo prevboot=\$(readlink /nix/var/nix/profiles/prevboot); echo booted=\$(cat /var/lib/dictyonos/booted-generation); echo attempts=\$(cat /var/lib/dictyonos/boot-attempts); sync -f /var"
  auto "echo DICTYONOS-DONE"
  sleep 1
  echo "poweroff -f"
  sleep 5
}

auto_guard_broken() {
  # No ssh and no services here: the broken generation fails before s6-rc. Wait
  # for its own failure message in the transcript, then stay idle; the host
  # stops the machine once the evidence is in.
  local deadline=$((SECONDS + ${GUARD_FAIL_WAIT:-120}))
  while [ "$SECONDS" -lt "$deadline" ]; do
    grep -qa "activate deliberately fails" "$CURRENT_LOG" 2>/dev/null && break
    sleep 0.5
  done
  sleep "${GUARD_BROKEN_SETTLE:-5}"
}

auto_guard_rollback() {
  sleep "${AUTO_WAIT:-30}"
  echo ""
  auto "echo ==== DICTYONOS BOOT-GUARD automatic rollback boot ===="
  auto "uname -a"
  auto "i=0; while [ \"\$(cat /var/lib/dictyonos/booted-generation 2>/dev/null)\" != \"\$(readlink /run/current-system)\" ] && [ \$i -lt 40 ]; do sleep 1; i=\$((i+1)); done; echo ---- boot state ----; echo booted=\$(cat /var/lib/dictyonos/booted-generation 2>/dev/null); echo attempts=\$(cat /var/lib/dictyonos/boot-attempts 2>/dev/null); echo nextboot=\$(readlink /nix/var/nix/profiles/nextboot); echo prevboot=\$(readlink /nix/var/nix/profiles/prevboot); echo current=\$(readlink /run/current-system)"
  auto "if [ \"\$(cat /var/lib/dictyonos/booted-generation 2>/dev/null)\" = \"\$(readlink /run/current-system)\" ] && [ \"\$(cat /var/lib/dictyonos/boot-attempts 2>/dev/null)\" = 0 ] && [ \"\$(readlink /nix/var/nix/profiles/nextboot)\" = \"\$(readlink /run/current-system)\" ]; then echo BOOT-GUARD-\"OK\"; else echo BOOT-GUARD-\"FAILED\"; fi"
  auto "echo DICTYONOS-DONE"
  sleep 1
  echo "poweroff -f"
  sleep 5
}

run_guard_broken() {
  local log="$1" rc=0
  CURRENT_LOG="$log"
  auto_guard_broken | run_qemu "$log" &
  VM_PID=$!
  remember_feeder_pid
  if wait_log "$log" "activate deliberately fails" "${GUARD_FAIL_WAIT:-120}"; then
    echo "==> guard broken boot: the broken generation failed before s6-rc, as expected" | tee -a "$HOST_LOG"
  else
    echo "==> guard broken boot: the broken generation never reported its failure" >&2
    rc=1
  fi
  sleep 3
  # The failed generation never reached a usable runlevel, so the host ends the
  # machine instead of waiting for a poweroff that can never happen. Stage1
  # already synced boot-attempts before the handoff, and timeout turns this
  # SIGTERM into an exit status report_stop would misread, so check stop_vm
  # itself (which also verifies the forwarded port is released).
  if stop_vm; then
    echo "==> guard broken boot: the host stopped the failed machine" | tee -a "$HOST_LOG"
  else
    echo "==> guard broken boot: the failed machine could not be stopped cleanly" >&2
    rc=1
  fi
  VM_PID=""
  FEEDER_PID=""
  return "$rc"
}

run_guard_regression() {
  local fail=0 good broken=/nix/store/dictyonos-broken-generation

  echo "==> boot-guard: setup boot (confirm a good generation, then switch nextboot to a broken copy)"
  if run_boot auto_guard_setup "$GLOG_SETUP" "$WORKDIR/hostkey.scan.guard-setup" "guard setup"; then :; else
    echo "==> boot-guard: setup boot failed" >&2
    fail=1
  fi

  good="$(state_cat /lib/dictyonos/booted-generation)"
  {
    echo
    echo "== boot-guard: state after setup =="
    echo "booted-generation: $good"
    echo "boot-attempts:     $(state_cat /lib/dictyonos/boot-attempts)"
    echo "nextboot:          $(state_link /nix-var/nix/profiles/nextboot)"
    echo "prevboot:          $(state_link /nix-var/nix/profiles/prevboot)"
  } | tee -a "$HOST_LOG"

  if [ -z "$good" ] || ! grep -q "boot-confirm: confirmed $good" "$GLOG_SETUP"; then
    echo "==> boot-guard: the setup boot did not confirm its generation" >&2
    fail=1
  fi
  if [ "$(state_cat /lib/dictyonos/boot-attempts)" != "0" ]; then
    echo "==> boot-guard: boot-attempts is not 0 after a confirmed boot" >&2
    fail=1
  fi
  if [ "$(state_link /nix-var/nix/profiles/nextboot)" != "$broken" ] \
     || [ "$(state_link /nix-var/nix/profiles/prevboot)" != "$good" ]; then
    echo "==> boot-guard: setup did not leave the expected nextboot/prevboot" >&2
    fail=1
  fi

  echo "==> boot-guard: broken boot (must count attempt 1 and never confirm)"
  run_guard_broken "$GLOG_BROKEN" || fail=1
  {
    echo
    echo "== boot-guard: state after the broken boot =="
    echo "booted-generation: $(state_cat /lib/dictyonos/booted-generation)"
    echo "boot-attempts:     $(state_cat /lib/dictyonos/boot-attempts)"
    echo "nextboot:          $(state_link /nix-var/nix/profiles/nextboot)"
    echo "prevboot:          $(state_link /nix-var/nix/profiles/prevboot)"
  } | tee -a "$HOST_LOG"

  if ! grep -q "boot-attempts: booting unconfirmed $broken (attempt 1)" "$GLOG_BROKEN"; then
    echo "==> boot-guard: the broken boot did not count attempt 1" >&2
    fail=1
  fi
  if ! grep -q "handing off to $broken/boot/init (from nextboot)" "$GLOG_BROKEN"; then
    echo "==> boot-guard: the broken boot did not select nextboot" >&2
    fail=1
  fi
  if ! grep -q "activate deliberately fails" "$GLOG_BROKEN"; then
    echo "==> boot-guard: the broken generation did not report its failure" >&2
    fail=1
  fi
  if grep -q "boot-confirm: confirmed" "$GLOG_BROKEN"; then
    echo "==> boot-guard: the broken generation confirmed itself" >&2
    fail=1
  fi
  if [ "$(state_cat /lib/dictyonos/boot-attempts)" != "1" ]; then
    echo "==> boot-guard: boot-attempts on disk is not 1 after the broken boot" >&2
    fail=1
  fi
  if [ "$(state_cat /lib/dictyonos/booted-generation)" != "$good" ]; then
    echo "==> boot-guard: the broken boot changed booted-generation" >&2
    fail=1
  fi

  echo "==> boot-guard: second boot (must fall back to prevboot automatically)"
  if run_boot auto_guard_rollback "$GLOG_ROLLBACK" "$WORKDIR/hostkey.scan.guard-rollback" "guard rollback"; then :; else
    echo "==> boot-guard: automatic rollback boot failed" >&2
    fail=1
  fi
  {
    echo
    echo "== boot-guard: state after the automatic rollback boot =="
    echo "booted-generation: $(state_cat /lib/dictyonos/booted-generation)"
    echo "boot-attempts:     $(state_cat /lib/dictyonos/boot-attempts)"
    echo "nextboot:          $(state_link /nix-var/nix/profiles/nextboot)"
    echo "prevboot:          $(state_link /nix-var/nix/profiles/prevboot)"
  } | tee -a "$HOST_LOG"

  if ! grep -q "boot-attempts: rolling back to prevboot" "$GLOG_ROLLBACK"; then
    echo "==> boot-guard: stage1 did not log the automatic rollback" >&2
    fail=1
  fi
  if ! grep -q "handing off to $good/boot/init (from prevboot)" "$GLOG_ROLLBACK"; then
    echo "==> boot-guard: the rollback boot did not hand off to prevboot" >&2
    fail=1
  fi
  if grep -q "handing off to $broken" "$GLOG_ROLLBACK"; then
    echo "==> boot-guard: the rollback boot handed off to the broken generation" >&2
    fail=1
  fi
  if ! grep -q "BOOT-GUARD-OK" "$GLOG_ROLLBACK"; then
    echo "==> boot-guard: the rollback boot did not report BOOT-GUARD-OK" >&2
    fail=1
  fi
  if grep -q "BOOT-GUARD-FAILED" "$GLOG_ROLLBACK"; then
    echo "==> boot-guard: the rollback boot reported BOOT-GUARD-FAILED" >&2
    fail=1
  fi
  if [ "$(state_cat /lib/dictyonos/boot-attempts)" != "0" ] \
     || [ "$(state_cat /lib/dictyonos/booted-generation)" != "$good" ] \
     || [ "$(state_link /nix-var/nix/profiles/nextboot)" != "$good" ]; then
    echo "==> boot-guard: final state is not the confirmed rolled-back generation" >&2
    fail=1
  fi

  if [ "$fail" = "0" ]; then
    echo "==> boot-guard: unconfirmed nextboot booted once, then automatically rolled back to prevboot" \
      | tee -a "$HOST_LOG"
  fi
  return "$fail"
}

# Run one boot: feed it the commands, verify ssh against it while it comes up,
# then wait for the machine to go away and report how it went away.
VM_PID=""
FEEDER_PID=""

# The command feeder and the QEMU launcher form one pipeline. `$!` is the last
# process (timeout/QEMU), while `jobs -p` reports the pipeline's leader, which
# is the feeder subshell; remember it so cleanup can stop the feeder too.
remember_feeder_pid() {
  local job
  FEEDER_PID=""
  for job in $(jobs -p); do
    if [ "$job" != "$VM_PID" ]; then
      FEEDER_PID="$job"
      break
    fi
  done
}

cleanup_auto_vm() {
  # Never block here: `wait "$VM_PID"` waits for the whole pipeline job,
  # including the feeder's guest-step sleeps (up to 35 s), which made a signal
  # look like a hang. Kill with a bounded grace, force-kill if still alive, and
  # stop the feeder too; this runs on the way out, so there is nothing to reap.
  if [ -n "${VM_PID:-}" ] && kill -0 "$VM_PID" 2>/dev/null; then
    kill -TERM "$VM_PID" 2>/dev/null || true
    for _ in $(seq 1 15); do
      kill -0 "$VM_PID" 2>/dev/null || break
      sleep 0.2
    done
    if kill -0 "$VM_PID" 2>/dev/null; then
      kill -KILL "$VM_PID" 2>/dev/null || true
    fi
  fi
  # Stop the feeder subshell and its current child (usually a guest-step
  # `sleep`) too, without waiting for either. The children file is a Linux
  # procfs convenience; when it is unavailable only the feeder is killed.
  if [ -n "${FEEDER_PID:-}" ] && kill -0 "$FEEDER_PID" 2>/dev/null; then
    local child children=""
    if [ -r "/proc/$FEEDER_PID/task/$FEEDER_PID/children" ]; then
      children="$(cat "/proc/$FEEDER_PID/task/$FEEDER_PID/children" 2>/dev/null || true)"
    fi
    for child in $children; do
      kill -TERM "$child" 2>/dev/null || true
      kill -KILL "$child" 2>/dev/null || true
    done
    kill -TERM "$FEEDER_PID" 2>/dev/null || true
    kill -KILL "$FEEDER_PID" 2>/dev/null || true
  fi
  VM_PID=""
  FEEDER_PID=""
}

check_step_timeouts() {
  if grep -q "DICTYONOS-STEP-TIMEOUT-" "$HOST_LOG" 2>/dev/null; then
    echo "==> one or more scripted guest steps timed out without answering" >&2
    return 1
  fi
  return 0
}

run_boot() {
  local feeder="$1" log="$2" keys="$3" label="$4" rc=0
  CURRENT_LOG="$log"
  "$feeder" | run_qemu "$log" &
  VM_PID=$!
  remember_feeder_pid
  if [ "$NET" != "0" ]; then
    verify_ssh "$keys" 2>&1 | tee -a "$HOST_LOG" || rc=$?
  fi
  if wait_for_halt "$log"; then
    stop_vm
  else
    echo "==> $label: the machine never stopped; waiting for TIMEOUT" >&2
    VM_STATUS=0
    wait "$VM_PID" || VM_STATUS=$?
  fi
  VM_PID=""
  FEEDER_PID=""
  report_stop "$label" || rc=$?
  return "$rc"
}

if [ "${AUTO:-0}" = "1" ]; then
  # EXIT cleans up; INT/TERM clean up and then exit with the conventional
  # 128+signal status instead of returning into the wait loop. cleanup_auto_vm
  # clears VM_PID so the EXIT trap that follows exit is a no-op.
  trap cleanup_auto_vm EXIT
  trap 'cleanup_auto_vm; exit 130' INT
  trap 'cleanup_auto_vm; exit 143' TERM
  : >"$HOST_LOG"
  FAIL=0
  CURRENT_LOG=""
  VM_PID=""
  FEEDER_PID=""
  VM_STATUS=""

  if [ "${GUARD:-0}" = "1" ]; then
    if run_guard_regression; then
      if check_step_timeouts; then
        echo "==> acceptance passed"
        echo
        echo "==> guard setup transcript:    $GLOG_SETUP"
        echo "==> guard broken transcript:   $GLOG_BROKEN"
        echo "==> guard rollback transcript: $GLOG_ROLLBACK"
        echo "==> host-side evidence:        $HOST_LOG"
        exit 0
      fi
    fi
    echo "==> boot-guard regression FAILED" >&2
    exit 1
  fi

  if [ "${ROLLBACK:-0}" = "1" ]; then
    # One boot, and the only question is which configuration it chose. The state
    # disk is the one the acceptance just left behind, where nextboot names the
    # newer generation and prevboot the one that was in use before it.
    BOOT2=0
    if run_boot auto_rollback "$LOG" "$WORKDIR/hostkey.scan.boot1" "rollback"; then :; else
      echo "==> rollback boot failed: see the lines above" >&2
      FAIL=1
    fi
    if grep -q "handing off to .* (from prevboot)" "$LOG" \
       && ! grep -q "handing off to /nix/store/dictyonos-generation-2" "$LOG"; then
      echo "==> rollback: the initramfs chose prevboot, the generation the last switch kept" \
        | tee -a "$HOST_LOG"
    else
      echo "==> rollback: the initramfs did not choose prevboot" >&2
      FAIL=1
    fi
  else
    if run_boot auto_boot1 "$LOG" "$WORKDIR/hostkey.scan.boot1" "boot 1"; then :; else
      echo "==> boot 1 failed: see the lines above" >&2
      FAIL=1
    fi
    for req in "^activation-completed" "^targeted-sync-exit=0" "^add-file-exit=0" \
               "^build-exit=0" "^switch-exit=0" "boot-confirm: confirmed"; do
      if ! grep -aq "$req" "$LOG"; then
        echo "==> boot 1 transcript is missing expected marker: $req" >&2
        FAIL=1
      fi
    done
    if grep -aq "^activation-FAILED" "$LOG"; then
      echo "==> boot 1 reported activation-FAILED" >&2
      FAIL=1
    fi
    dump_state boot1
  fi

  if [ "${BOOT2:-1}" = "1" ]; then
    if run_boot auto_boot2 "$LOG2" "$WORKDIR/hostkey.scan.boot2" "boot 2"; then :; else
      echo "==> boot 2 failed: see the lines above" >&2
      FAIL=1
    fi
    dump_state boot2
    compare_host_keys || FAIL=1
    compare_state || FAIL=1
    if ! grep -q "REBOOT-PERSISTENCE-OK" "$LOG2"; then
      echo "==> boot 2 did not report REBOOT-PERSISTENCE-OK" >&2
      FAIL=1
    fi
    if grep -q "REBOOT-PERSISTENCE-FAILED" "$LOG2"; then
      echo "==> boot 2 reported REBOOT-PERSISTENCE-FAILED" >&2
      FAIL=1
    fi
    # The boot-2 kernel command line still names the configuration baked into the
    # image; only the profiles written by dictyonos-switch on the state disk name
    # the second one. So this line in the initramfs output is the proof that the
    # recorded generation, not the command line, decided what booted.
    if grep -q "handing off to /nix/store/dictyonos-generation-2/boot/init (from nextboot)" "$LOG2"; then
      echo "==> generations: boot 2 started the configuration recorded on the state disk, not the one on the command line" \
        | tee -a "$HOST_LOG"
    else
      echo "==> generations: boot 2 did not follow the state disk's nextboot" >&2
      FAIL=1
    fi
  fi

  check_step_timeouts || FAIL=1
  if [ "$FAIL" != "0" ]; then
    echo "==> acceptance FAILED" >&2
    exit 1
  fi
  if [ "${BOOT2:-1}" = "1" ]; then
    echo "==> REBOOT-PERSISTENCE-OK"
  fi
  echo "==> acceptance passed"
else
  # Interactive: QEMU now exits on its own when the guest powers off, so translate
  # that status instead of letting `nix run` return 33 for a successful shutdown.
  # The subshell keeps the tee redirect from leaking into the lines printed below.
  rc=0
  ( run_qemu "$LOG" ) || rc=$?
  case "$rc" in
  33) echo; echo "==> the guest powered the machine off; QEMU exited by itself" ;;
  65) echo "==> the guest asked QEMU to exit with a failure status" >&2; exit 65 ;;
  124) echo "==> TIMEOUT expired while the machine was still running" >&2; exit 124 ;;
  0) : ;;
  # Anything else is QEMU refusing the machine outright (a kernel it cannot
  # load, a disc it cannot open). Passing that through as success would make a
  # launcher that never booted look like a clean shutdown.
  *) echo "==> QEMU exited $rc before the guest shut itself down" >&2; exit "$rc" ;;
  esac
fi

echo
echo "==> boot-1 transcript: $LOG"
if [ "${AUTO:-0}" = "1" ] && [ "${BOOT2:-1}" = "1" ]; then
  echo "==> boot-2 transcript: $LOG2"
fi
echo "==> host-side evidence: $HOST_LOG"
