#!/bin/sh
# dictyonos stage-1 init (initramfs, PID 1)
#
# Mounts the pseudo-filesystems, mounts the read-only ext2 system image that
# carries /nix/store plus the sixos "configuration", grafts the writable state
# disk over /var (and /nix/var), and then hands control over to the target s6-
# linux-init entry point.
#
# The split matters because the system image is content-addressed and shared:
# nothing in it may ever be written to. Everything mutable -- logs, /root, the
# Lix daemon socket -- lives on the separate, disposable state disk.
#
# Deliberately minimal: static busybox applets only, and nothing Asterinas does
# not implement (kexec, udev, systemd).

BB="@busybox@/bin/busybox"
export PATH="@busybox@/bin"

msg() { echo "[dictyonos-init] $*"; }
die() { echo "[dictyonos-init] FATAL: $*"; exec $BB sh; }

$BB mkdir -p /proc /sys /dev /sysroot

$BB mount -t proc     none     /proc || die "mounting /proc failed"
$BB mount -t sysfs    none     /sys  || die "mounting /sys failed"
$BB mount -t devtmpfs devtmpfs /dev  || die "mounting /dev failed"

# Asterinas' devpts exposes the multiplexing master as /dev/pts/ptmx and expects
# /dev/ptmx to be a symlink to it (see devpts/mod.rs). Without that symlink
# posix_openpt() answers ENOENT, so every program that wants a pty -- Lix among
# them, since it runs each builder under one -- dies with "opening
# pseudoterminal master: No such file or directory".
[ -e /dev/ptmx ] || $BB ln -s pts/ptmx /dev/ptmx

CMDLINE="$($BB cat /proc/cmdline)"
msg "kernel cmdline: $CMDLINE"

CONFIGURATION=""
ROOT_DEV=""
for x in $CMDLINE; do
    case "$x" in
        configuration=*) CONFIGURATION="${x#configuration=}" ;;
        root=*)          ROOT_DEV="${x#root=}" ;;
    esac
done
msg "configuration=$CONFIGURATION"
msg "root=$ROOT_DEV"

NEWROOT=/sysroot

# --- read-only system image ------------------------------------------------
# The system image is attached read-only. Mount it read-only regardless, so the
# system behaves the same whether or not the launcher remembered the flag.
#
# Two layouts are supported from the same initramfs:
#
#   direct QEMU boot  /dev/vda is the whole ext2 system image, root=/dev/vda
#   bootable image    /dev/vda is the raw disk: partition 1 is the FAT boot
#                     partition and partition 2 is the ext2 system image,
#                     root=/dev/vda2
#
# root= on the command line is authoritative and is tried first. If it is
# missing (or does not mount), fall back to the whole-disk and partition names
# the two layouts use, in order. /dev/vdb is deliberately never a candidate:
# that is the writable state disk and must not be mistaken for the system.
ROOT=""
try_root() {
    _dev="$1"
    [ -b "$_dev" ] || return 1
    if $BB mount -t ext2 -o ro "$_dev" "$NEWROOT"; then
        ROOT="$_dev"
        return 0
    fi
    return 1
}
if [ -n "$ROOT_DEV" ]; then
    try_root "$ROOT_DEV" || true
fi
if [ -z "$ROOT" ]; then
    for dev in /dev/vda2 /dev/vda1 /dev/vda /dev/sda2 /dev/sda1 /dev/sda; do
        try_root "$dev" && break
    done
fi
if [ -z "$ROOT" ]; then
    msg "block devices:"
    $BB ls -l /dev/vd* /dev/sd* 2>/dev/null || true
    die "could not mount the system image"
fi
msg "mounted read-only system image from $ROOT on $NEWROOT"

# Which configuration to boot is decided further down, after the state disk is
# mounted: the profiles directory lives in /nix/var, and a generation recorded
# there is invisible until that is in place. The configuration the launcher
# passed on the command line is the fallback.

# --- writable state ---------------------------------------------------------
# /dev/vdb holds everything mutable. Without it the machine still boots, with
# /var on a tmpfs -- useful for a throwaway run, but nothing is kept.
# Note that Asterinas never writes dirty pages back on its own, and that the
# 'sync' mount option is silently dropped (PerMountFlags has no SYNCHRONOUS
# bit), so durability is the state-sync service's job -- see default.nix.
if [ -b /dev/vdb ]; then
    if $BB mount -t ext2 -o rw /dev/vdb "$NEWROOT/var"; then
        msg "mounted writable state disk /dev/vdb on /var"
    else
        msg "WARNING: state disk /dev/vdb exists but failed to mount; falling back to ephemeral tmpfs on /var!"
        $BB mount -t tmpfs -o mode=0755 tmpfs "$NEWROOT/var"
    fi
else
    msg "no state disk; /var will be a tmpfs and nothing will persist"
    $BB mount -t tmpfs -o mode=0755 tmpfs "$NEWROOT/var"
fi
$BB mkdir -p "$NEWROOT/var/log" "$NEWROOT/var/root" "$NEWROOT/var/nix-var"

# /nix/var is mutable too (daemon socket, profiles, gcroots) while /nix/store
# stays with the read-only image. The image's own profiles are hidden by this
# bind, so remember what it says about itself first: on a state disk that has
# never carried a generation, that is what nextboot is seeded with.
# Test -L as well as -e: the symlink points to /nix/store/..., an absolute path
# that only resolves after switch_root, so [ ! -e ] alone is true on every boot.
IMAGE_NEXTBOOT="$($BB readlink "$NEWROOT/nix/var/nix/profiles/nextboot" 2>/dev/null || true)"
$BB mount --bind "$NEWROOT/var/nix-var" "$NEWROOT/nix/var"
PROFILES="$NEWROOT/nix/var/nix/profiles"
$BB mkdir -p "$PROFILES"
if [ -n "$IMAGE_NEXTBOOT" ] && [ ! -L "$PROFILES/nextboot" ] && [ ! -e "$PROFILES/nextboot" ]; then
    $BB ln -s "$IMAGE_NEXTBOOT" "$PROFILES/nextboot" \
        && msg "seeded nextboot from the system image: $IMAGE_NEXTBOOT"
fi

# --- a writable /nix/store --------------------------------------------------
# On the read-only system image the store is read-only with it, so Lix can
# evaluate but never build or substitute anything into it. Asterinas 0.19
# implements overlayfs, so the store becomes a merged view: the image is the
# lower layer, and two directories on the writable /var are the upper layer and
# the work directory overlayfs needs beside it. Whatever a build or a
# substitution writes lands in /var/nix-store-upper, which lives on /dev/vdb,
# so the state-sync service commits it and it survives a reboot. Without a
# state disk /var is a tmpfs and the overlay is writable but ephemeral, which
# is still better than failing.
#
# Nothing here may keep the machine from booting: if the overlay cannot be
# mounted (an older kernel without overlayfs, an upper filesystem without the
# xattrs overlayfs wants), fall back to the read-only self-bind below.
OVERLAY=0
$BB mkdir -p "$NEWROOT/var/nix-store-upper" "$NEWROOT/var/nix-store-work"
if $BB mount -t overlay overlay \
        -o "lowerdir=$NEWROOT/nix/store,upperdir=$NEWROOT/var/nix-store-upper,workdir=$NEWROOT/var/nix-store-work" \
        "$NEWROOT/nix/store"; then
    OVERLAY=1
    msg "mounted a writable overlay on /nix/store (upper layer under /var)"
else
    msg "warning: could not mount an overlay on /nix/store; the store stays read-only"
fi

# Lix insists on making its store writable before it opens the store database
# (LocalStore::makeStoreWritable in libstore/local-store.cc):
#
#     mount("", /nix/store, "none", MS_REMOUNT | MS_BIND, 0)
#
# The kernel only accepts that when the target is the root of a mount, otherwise
# it is EINVAL -- and Lix then refuses to run at all ("remounting /nix/store
# writable: Invalid argument"), including for pure evaluations such as
# `nix eval --expr '1 + 1'`. The overlay above is a mount of its own, so
# only the fallback path still needs one. A self-bind does not make the image
# writable: the superblock stays read-only because the disk is, so it only
# clears the per-mount flag.
if [ "$OVERLAY" = 0 ]; then
    $BB mount --bind "$NEWROOT/nix/store" "$NEWROOT/nix/store" \
        || msg "warning: could not bind-mount /nix/store onto itself; Lix may refuse to run"
fi

# --- which configuration to boot --------------------------------------------
# Now that the overlay is on, everything the store contains is visible, including
# a generation that lives in the writable upper layer rather than in the image.
# On a normal boot the order is nextboot, then the configuration= the launcher
# passed. With dictyonos.rollback=1 the order is prevboot, then
# booted-generation, then nextboot, and finally the configuration=. A candidate
# is used only if it is really present under the mounted store, so a stale
# symlink -- /nix/store rebuilt, the path garbage-collected, a state disk from
# a different image -- falls through to the next one instead of bricking the
# boot.
#
# Automatic boot guard: the state disk (/var/lib/dictyonos) remembers
#
#   booted-generation  the configuration a user-space stage last confirmed as
#                      having booted successfully (the boot-confirm oneshot in
#                      default.nix)
#   boot-attempts      how many consecutive boots of an *unconfirmed* candidate
#                      have been started without a confirmation
#   boot-attempts-for  the candidate path boot-attempts is bound to
#
# A confirmed generation (candidate == booted-generation) boots normally and is
# never counted. An unconfirmed candidate gets one try; if it fails to reach the
# confirmation oneshot, boot-attempts is still 1 on the next boot and stage1
# falls back automatically -- prevboot, then confirmed booted-generation, then
# the configuration= on the kernel command line -- logging the decision on the
# serial console. The selected fallback is written to nextboot FIRST, and only
# when that atomic symlink rewrite succeeds is boot-attempts cleared and
# boot-attempts-for removed. A power loss in between therefore leaves nextboot
# already naming the fallback (with the stale count forcing the rollback branch
# again), never the broken candidate with attempts 0. If the nextboot rewrite
# fails, the count is kept so the broken candidate is still routed through
# rollback instead of being retried on every other boot.
#
# The count is bound to its candidate: when the candidate selected for this
# boot differs from boot-attempts-for (for example dictyonos-switch selected a
# new generation), a non-zero count is reset to 0 before it is interpreted. A
# manual dictyonos.rollback=1 keeps its unconditional order and does not touch
# the counters.
ROLLBACK=""
for x in $CMDLINE; do
    case "$x" in
        dictyonos.rollback=*) ROLLBACK="${x#dictyonos.rollback=}" ;;
    esac
done

STATE_DIR="$NEWROOT/var/lib/dictyonos"
$BB mkdir -p "$STATE_DIR"
BOOTED="$($BB cat "$STATE_DIR/booted-generation" 2>/dev/null || true)"
ATTEMPTS="$($BB cat "$STATE_DIR/boot-attempts" 2>/dev/null || true)"
ATTEMPTS_FOR="$($BB cat "$STATE_DIR/boot-attempts-for" 2>/dev/null || true)"
case "$ATTEMPTS" in ''|*[!0-9]*) ATTEMPTS=0 ;; esac
NEXTBOOT="$($BB readlink "$PROFILES/nextboot" 2>/dev/null || true)"
PREVBOOT="$($BB readlink "$PROFILES/prevboot" 2>/dev/null || true)"
msg "boot state: booted-generation=${BOOTED:-none} boot-attempts=$ATTEMPTS"
msg "boot state: nextboot=${NEXTBOOT:-none} prevboot=${PREVBOOT:-none}"

FOUND=""
FROM=""
usable() {
    # usable <path>: true when it is a sixos configuration under the mounted
    # /nix/store (no '..' traversal) with boot/init and an executable
    # bin/activate. boot/init is a symlink into /nix/store whose absolute target
    # only resolves after switch_root, so test -L as well as -e for it.
    # bin/activate is a regular executable script in a sixos configuration and
    # is tested with -x, matching is_valid_cfg() in dictyonos-switch and the
    # boot-confirm validation in default.nix.
    case "$1" in
        /nix/store/*) ;;
        *) return 1 ;;
    esac
    case "$1" in
        */../*|*/..) return 1 ;;
    esac
    [ -d "$NEWROOT$1" ] &&
        { [ -L "$NEWROOT$1/boot/init" ] || [ -e "$NEWROOT$1/boot/init" ]; } &&
        [ -x "$NEWROOT$1/bin/activate" ]
}

try() {
    # try <what named it> <path>; sets FOUND/FROM and returns 0 when it is usable.
    if usable "$2"; then
        FOUND="$2"
        FROM="$1"
        return 0
    fi
    if [ -n "$2" ]; then
        msg "$1 names $2, which is not a usable configuration"
    fi
    return 1
}
set_attempts() {
    # Atomic replace of both the attempt count and the candidate path it applies
    # to, so a power loss cannot leave a half-written count and a new switch
    # cannot inherit a stale count from an earlier failed candidate.
    printf '%s\n' "$1" > "$STATE_DIR/boot-attempts.tmp" \
        && $BB mv -Tf "$STATE_DIR/boot-attempts.tmp" "$STATE_DIR/boot-attempts"
    if [ -n "${2:-}" ]; then
        printf '%s\n' "$2" > "$STATE_DIR/boot-attempts-for.tmp" \
            && $BB mv -Tf "$STATE_DIR/boot-attempts-for.tmp" "$STATE_DIR/boot-attempts-for"
    else
        $BB rm -f "$STATE_DIR/boot-attempts-for" "$STATE_DIR/boot-attempts-for.tmp"
    fi
}
save_nextboot() {
    # Record the automatic rollback in the profiles atomically (mv -Tf replaces
    # a symlink to a directory in a single rename(2) with no missing-link gap).
    # Returns 0 only when nextboot now names $1, so callers can refuse to clear
    # boot-attempts when the rewrite failed.
    $BB rm -f "$PROFILES/nextboot.new"
    if $BB ln -s "$1" "$PROFILES/nextboot.new" \
        && $BB mv -Tf "$PROFILES/nextboot.new" "$PROFILES/nextboot"; then
        msg "boot-attempts: nextboot now points at $1"
        return 0
    fi
    $BB rm -f "$PROFILES/nextboot.new"
    msg "warning: could not record the automatic rollback in nextboot"
    return 1
}

if [ -n "$ROLLBACK" ] && [ "$ROLLBACK" != 0 ]; then
    msg "dictyonos.rollback=$ROLLBACK: prevboot before nextboot"
    try "prevboot" "$PREVBOOT" || true
    [ -n "$FOUND" ] || try "booted-generation" "$BOOTED" || true
    [ -n "$FOUND" ] || try "nextboot" "$NEXTBOOT" || true
else
    # The candidate the launcher asked for: nextboot when it is usable,
    # otherwise the configuration= from the command line.
    CANDIDATE=""
    CANDIDATE_LABEL=""
    if usable "$NEXTBOOT"; then
        CANDIDATE="$NEXTBOOT"
        CANDIDATE_LABEL="nextboot"
    elif usable "$CONFIGURATION"; then
        CANDIDATE="$CONFIGURATION"
        CANDIDATE_LABEL="the kernel command line"
    fi

    if [ -n "$CANDIDATE" ] && [ -n "$ATTEMPTS_FOR" ] && [ "$ATTEMPTS_FOR" != "$CANDIDATE" ] && [ "$ATTEMPTS" != 0 ]; then
        msg "boot-attempts: candidate changed from $ATTEMPTS_FOR to $CANDIDATE; resetting count from $ATTEMPTS to 0"
        ATTEMPTS=0
    fi

    if [ -z "$CANDIDATE" ]; then
        # Let the final try() print the diagnostics below.
        msg "no usable candidate: nextboot=${NEXTBOOT:-none} configuration=${CONFIGURATION:-none}"
    elif [ -n "$BOOTED" ] && [ "$CANDIDATE" = "$BOOTED" ]; then
        # A generation confirmed before: never counted and never rolled back.
        # Reset any leftover attempt count from an interrupted switch.
        if [ "$ATTEMPTS" != 0 ] || [ -n "$ATTEMPTS_FOR" ]; then
            set_attempts 0 ""
            msg "boot-attempts: $CANDIDATE was confirmed before; reset boot-attempts to 0"
        else
            msg "boot-attempts: $CANDIDATE was confirmed before; booting it"
        fi
        try "$CANDIDATE_LABEL" "$CANDIDATE" || true
    elif [ "$ATTEMPTS" -ge 1 ]; then
        # The previous boot of this unconfirmed candidate never reached the
        # confirmation stage. Do not try it again: fall back to prevboot, or
        # failing that to booted-generation, or finally to the factory image
        # configuration= on the kernel command line. nextboot is rewritten
        # before the attempt count is cleared, so a crash in between cannot
        # leave the broken candidate selected with attempts 0.
        msg "boot-attempts: rolling back to prevboot (previous boot of $CANDIDATE was not confirmed)"
        if [ -n "$PREVBOOT" ] && [ "$PREVBOOT" != "$CANDIDATE" ] && try "prevboot" "$PREVBOOT"; then
            if save_nextboot "$PREVBOOT"; then
                set_attempts 0 ""
            else
                msg "boot-attempts: keeping boot-attempts=$ATTEMPTS for $CANDIDATE; the rollback will be retried next boot"
            fi
        elif [ -n "$BOOTED" ] && [ "$BOOTED" != "$CANDIDATE" ] && try "booted-generation" "$BOOTED"; then
            msg "boot-attempts: prevboot unusable; rolled back to confirmed booted-generation $BOOTED"
            if save_nextboot "$BOOTED"; then
                set_attempts 0 ""
            else
                msg "boot-attempts: keeping boot-attempts=$ATTEMPTS for $CANDIDATE; the rollback will be retried next boot"
            fi
        elif [ -n "$CONFIGURATION" ] && [ "$CONFIGURATION" != "$CANDIDATE" ] && try "the kernel command line" "$CONFIGURATION"; then
            msg "boot-attempts: prevboot unusable; rolled back to image configuration $CONFIGURATION"
            if save_nextboot "$CONFIGURATION"; then
                set_attempts 0 ""
            else
                msg "boot-attempts: keeping boot-attempts=$ATTEMPTS for $CANDIDATE; the rollback will be retried next boot"
            fi
        else
            # No usable fallback distinct from the candidate: keep trying the
            # candidate so the error stays visible instead of leaving nothing to boot.
            ATTEMPTS=$((ATTEMPTS + 1))
            set_attempts "$ATTEMPTS" "$CANDIDATE"
            msg "boot-attempts: no usable prevboot; retrying $CANDIDATE (attempt $ATTEMPTS)"
            try "$CANDIDATE_LABEL" "$CANDIDATE" || true
        fi
    else
        # First boot of an unconfirmed candidate. Persist the incremented count
        # before handing off, so a boot that dies in user space still leaves it
        # behind for the next stage1 (the state disk is synced at the end).
        ATTEMPTS=$((ATTEMPTS + 1))
        set_attempts "$ATTEMPTS" "$CANDIDATE"
        msg "boot-attempts: booting unconfirmed $CANDIDATE (attempt $ATTEMPTS)"
        try "$CANDIDATE_LABEL" "$CANDIDATE" || true
    fi
fi
[ -n "$FOUND" ] || try "the kernel command line" "$CONFIGURATION" || true

if [ -z "$FOUND" ]; then
    msg "no usable sixos configuration found under $NEWROOT/nix/store"
    msg "  nextboot: $($BB readlink "$PROFILES/nextboot" 2>/dev/null || true)"
    msg "  prevboot: $($BB readlink "$PROFILES/prevboot" 2>/dev/null || true)"
    die "cannot continue"
fi
msg "handing off to $FOUND/boot/init (from $FROM)"

# Record which configuration this boot is trying, so the user-space
# boot-confirm stage records the generation stage1 actually selected even when
# that configuration's own bin/activate happens to link a different path.
# Clear any stale record on write failure so boot-confirm never confirms a
# leftover path from an earlier boot.
$BB rm -f "$STATE_DIR/boot-candidate.tmp"
if printf '%s\n' "$FOUND" > "$STATE_DIR/boot-candidate.tmp" \
    && $BB mv -Tf "$STATE_DIR/boot-candidate.tmp" "$STATE_DIR/boot-candidate"; then
    :
else
    msg "warning: could not record boot-candidate ($FOUND); clearing stale record"
    $BB rm -f "$STATE_DIR/boot-candidate" "$STATE_DIR/boot-candidate.tmp"
fi

# s6-linux-init dumps its environment into /run/boot, and sixos' rc.init reads
# /run/boot/{init,configuration} to choose which configuration's bin/activate
# to exec. The kernel command line still names whatever configuration was baked
# in, so without overriding both here a nextboot/prevboot choice would only
# change which boot/init script stage1 execs -- the same shared s6-linux-init
# script -- while userspace kept activating the command-line configuration.
# Exporting the chosen generation makes the selection real. A "command line"
# fallback is usually the same path, so this is a no-op on a plain boot.
export init="$FOUND/boot/init"
export configuration="$FOUND"

# --- hand the pseudo filesystems over ---------------------------------------
$BB mkdir -p "$NEWROOT/proc" "$NEWROOT/sys" "$NEWROOT/dev" "$NEWROOT/run"

# sixos' mount targets for /proc and /sys are intentionally no-ops because the
# handoff happens here (s6-linux-init itself needs a working /proc).
$BB mount --move /proc "$NEWROOT/proc"
$BB mount --move /sys  "$NEWROOT/sys"
$BB mount --move /dev  "$NEWROOT/dev"

# Commit the state disk only. A system-wide sync(2) also walks the read-only
# system disk and logs "block: failed to do Write on the device with error
# status: IoError" for it, without reliably reaching /dev/vdb at all (gotcha
# 11). syncfs on /var covers the state disk, and with it the overlay's upper
# layer, which lives there.
$BB sync -f "$NEWROOT/var" 2>/dev/null || true

exec $BB switch_root "$NEWROOT" "$FOUND/boot/init"
