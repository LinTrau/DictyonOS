# dictyonos/default.nix
#
# Glue layer that fuses three independent upstream projects:
#
#   * the Asterinas kernel      (Safe-Rust framekernel, Linux-ABI compatible)
#   * sixos + infuse.nix        (s6 / s6-rc instead of systemd, infuse instead
#                                of the NixOS module system)
#   * Lix                       (the system-default package manager)
#
# into a bootable QEMU machine, deliberately bypassing sixos' ownerboot/kexec
# path (Asterinas does not implement kexec).
#
# Every source is an explicit argument: this file never reaches into a parent
# directory. flake.nix wires the flake inputs in; for a hand-rolled invocation
# see the "Without flakes" section of README.md.
{
  system ? "x86_64-linux",

  # nixpkgs used for sixos itself. Must be a revision whose s6-rc still accepts
  # sixos' patch series (see sixos/pkgs/patches/s6-rc).
  nixpkgs-src,

  # A package set that provides lixPackageSets.stable.lix. Kept separate because
  # the sixos nixpkgs predates Lix, and compiling Lix from source is expensive.
  lixPkgs,

  # sixos and infuse.nix sources (flake inputs declared with flake = false).
  sixos-src,
  infuse-src,

  # Optional yants source file (the default.nix of tvl's yants), passed by
  # flake.nix from the locked tvl-fyi/depot input; falls back to the pinned
  # fetchurl below when default.nix is evaluated without flakes.
  yants-src ? null,

  # The Asterinas kernel payload (packages.<system>.kernel), i.e.
  # <kernel>/asterinas-osdk-bin.elf.
  #
  # Optional only so that default.nix can still be evaluated on its own. Note
  # that this must be the *store path* of a derivation output, not a path on
  # disk: a derivation output does not exist yet at evaluation time, so probing
  # it with builtins.pathExists would wrongly conclude there is no kernel.
  kernelElf ? null,

  hostName ? "dictyonos",

  # Which flavour of the system to build:
  #   "minimal"  serial console only: no ssh, no DHCP, no Lix, no iproute2
  #   "rootfs"   the standard system: ssh + Lix daemon + DHCP
  #   "dev"      rootfs plus a GNU userland on PATH for interactive debugging
  profile ? "rootfs",
}:

let
  lib = import (nixpkgs-src + "/lib");

  infuse = ((import infuse-src) { inherit lib; }).v1.infuse;

  # Lix wraps every local build in a seccomp BPF filter, and 2.90 removed the
  # `filter-syscalls` option that used to switch it off.  Asterinas implements
  # no seccomp(2), so the first in-guest `nix build` dies with
  #   error: unable to load seccomp BPF program: Function not implemented
  # Lix' own meson switch is the documented way out.  It costs a Lix build
  # from source instead of a substitution: that is a deliberate price for
  # having a store the guest can actually write to.
  #
  # That build is not in any cache, so its test suite would run on every
  # rebuild of this flake.  It is long, and its functional tests want a
  # sandbox a CI container does not provide, so skip it here.  Nothing in the
  # image depends on the tests having run.
  # (The parentheses matter: Nix' grammar attaches `.overrideAttrs` to the
  # attribute set passed to `.override` unless the call is parenthesised.)
  lix = (lixPkgs.lixPackageSets.stable.lix.override { withLibseccomp = false; }).overrideAttrs (_: {
    doCheck = false;
    doInstallCheck = false;
  });

  # sixos patches busybox / s6-rc / abduco, so the packageset the services are
  # built against must carry those patches.
  sixosOverlays = (import (sixos-src + "/pkgs/overlays.nix")) { inherit lib infuse; };

  # The last overlay makes `nix` mean Lix everywhere in this package set.
  # sixos' mkConfiguration shell-quotes ${pkgs.nix}/bin/nix-env and
  # ${pkgs.nix}/bin/nix-store into the activation script it generates, so
  # without it those references point at nixpkgs' own nix (2.18.8 here):
  #
  #   * a second package manager ends up in the image closure, and
  #   * that nix has to be *built* on a cache miss, and it is a cache miss
  #     precisely because the busybox overlay above changes one of its check
  #     inputs.  Its checkPhase then fails on a machine with no sandbox
  #     (nix-2.18.8's tests/functional/build-remote-input-addressed.sh.test
  #     dies with "executing '<...>-busybox': No such file or directory"),
  #     which takes `nix build .#rootfs` down with it.
  #
  # Pointing `nix` at Lix removes nix-2.18.8 from the graph altogether, and
  # leaves one package manager in the image instead of two.
  pkgs = import nixpkgs-src {
    inherit system;
    overlays = sixosOverlays ++ [ (final: prev: { nix = lix; }) ];
  };

  # ---------------- profiles ------------------------------------------

  # sixos' generated bin/activate and bin/nextboot hard-code
  # ${pkgs.nix}/bin/nix-env and ${pkgs.nix}/bin/nix-store.  The minimal
  # profile has no package manager, and leaving Lix there would drag its
  # ~132 MiB closure into the image just to satisfy those two call sites.
  # Point `nix` at tiny shims instead: nix-env still records --set profile
  # links (which is how activate records the live configuration), gc is a
  # no-op, and the package manager itself is absent.
  nixShim = pkgs.runCommand "dictyonos-nix-shim" { } ''
    mkdir -p $out/bin
    cat > $out/bin/nix-env <<'SHIM'
    #!${pkgs.busybox}/bin/sh
    # Minimal-profile shim: no package manager.  Handle the one operation
    # sixos' activate/nextboot use (nix-env -p <profile> --set <path>).
    profile=""
    target=""
    while [ "$#" -gt 0 ]; do
      case "$1" in
        -p|--profile)
          [ "$#" -ge 2 ] || { echo "nix-env shim: $1 requires an argument" >&2; exit 2; }
          profile="$2"; shift 2 ;;
        --set)
          [ "$#" -ge 2 ] || { echo "nix-env shim: $1 requires an argument" >&2; exit 2; }
          target="$2"; shift 2 ;;
        --delete-generations)
          if [ "$#" -ge 2 ]; then shift 2; else shift; fi ;;
        *) shift ;;
      esac
    done
    if [ -n "$profile" ] && [ -n "$target" ]; then
      mkdir -p "$(dirname "$profile")"
      ln -sfn "$target" "$profile"
    fi
    exit 0
    SHIM
    cat > $out/bin/nix-store <<'SHIM'
    #!${pkgs.busybox}/bin/sh
    # Minimal-profile shim: garbage collection is a no-op.
    exit 0
    SHIM
    chmod +x $out/bin/nix-env $out/bin/nix-store
  '';

  pkgsMinimal = pkgs.extend (_final: _prev: { nix = nixShim; });

  profileSpec = {
    minimal = {
      hasSsh = false;
      hasLix = false;
      hasNetDhcp = false;
      hasIproute2 = false;
      extraPackages = [ ];
    };
    rootfs = {
      hasSsh = true;
      hasLix = true;
      hasNetDhcp = true;
      hasIproute2 = true;
      extraPackages = [ ];
    };
    dev = {
      hasSsh = true;
      hasLix = true;
      hasNetDhcp = true;
      hasIproute2 = true;
      # Most of these are already in the closure (sixos' activation and Lix pull
      # them in).  Because buildEnv links /share too, exposing them also drags
      # in the man pages and the curl binary: ~0.5 MiB, for a 344.1 MiB system
      # closure instead of 343.6 MiB.
      extraPackages = [
        pkgs.bash
        pkgs.coreutils
        pkgs.curl
        pkgs.gnugrep
        pkgs.gnutar
        pkgs.gzip
      ];
    };
  };

  profileAttrs =
    profileSpec.${profile} or (throw "dictyonos: unknown profile '${profile}' (expected minimal, rootfs or dev)");

  hostPkgs = if profile == "minimal" then pkgsMinimal else pkgs;

  # ---------------- kernel --------------------------------------------

  # Stands in for <configuration>/boot/kernel when no payload was supplied.
  # Nothing in the boot path reads it: QEMU gets the kernel via -kernel.
  kernelPlaceholder = pkgs.writeText "asterinas-kernel-placeholder" ''
    dictyonos: place-holder for the Asterinas kernel payload.

    This system boots with QEMU direct kernel boot, so the kernel is handed to
    the machine on the QEMU command line (-kernel) rather than read out of
    <configuration>/boot/kernel. flake.nix always passes the real payload, which
    is packages.<system>.kernel.
  '';

  haveKernel = kernelElf != null;

  kernelPayload = if haveKernel then kernelElf else kernelPlaceholder;

  # ---------------- initramfs -----------------------------------------

  initramfs = import ./initramfs.nix { inherit pkgs; };

  # ---------------- /etc bits -----------------------------------------

  # Asterinas does not implement the full namespace set a strict Nix sandbox
  # needs, and it has no page-cache pressure reclaim yet, so the sandbox has to
  # stay off. (Lix 2.94 removed filter-syscalls entirely, so that knob no longer
  # exists and setting it would only produce an "unknown setting" warning.)
  nixConf = pkgs.writeText "dictyonos-nix.conf" ''
    sandbox = false
    build-users-group =
    # Signature checking stays on: everything this machine evaluates comes from
    # cache.nixos.org, whose key is pinned just below.  Comment the
    # require-sigs line in only to read from a local, unsigned store.
    # require-sigs = false
    experimental-features = nix-command flakes
    # The cache this repository's CI writes (see flake.nix). Substituting from it
    # is what keeps a guest build from compiling the kernel or Lix again.
    substituters = https://cache.nixos.org/ https://dictyonos.cachix.org
    trusted-public-keys = cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY= dictyonos.cachix.org-1:IRpGeZZJpVtQ7uPSCYKHbhz012v62JVyFwFH5ZSbSh8=
    # Without this Lix finds no trust store: a substitution from
    # cache.nixos.org fails with "unable to get local issuer certificate".
    ssl-cert-file = ${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt
  '';

  shellProfile = pkgs.writeText "dictyonos-profile" ''
    export PATH=/run/current-system/sw/bin
    export EDITOR=vi
  '';

  # ---------------- services ------------------------------------------

  # The Lix daemon, so that multi-store access works the way nix expects.
  lixDaemonRun = pkgs.writeScript "lix-daemon-run" ''
    #!${pkgs.busybox}/bin/sh
    exec 2>&1
    mkdir -p /nix/var/nix/daemon-socket
    exec ${lix}/bin/nix-daemon
  '';

  # Called by udhcpc once a lease arrives.
  udhcpcScript = pkgs.writeScript "dictyonos-udhcpc" ''
    #!${pkgs.busybox}/bin/sh
    case "$1" in
      deconfig)
        ${pkgs.busybox}/bin/ip addr flush dev "$interface" 2>/dev/null || true
        ;;
      bound|renew)
        ${pkgs.busybox}/bin/ip addr flush dev "$interface" 2>/dev/null || true
        ${pkgs.busybox}/bin/ip addr add "$ip/$mask" dev "$interface" 2>/dev/null || true
        if [ -n "''${router:-}" ]; then
          ${pkgs.busybox}/bin/ip route del default dev "$interface" 2>/dev/null || true
          for gw in $router; do
            ${pkgs.busybox}/bin/ip route add default via "$gw" dev "$interface" 2>/dev/null && break
          done
        fi
        if [ -n "''${dns:-}" ]; then
          # /etc/resolv.conf is a symlink to /run/resolv.conf; write one
          # nameserver line per server and replace /run/resolv.conf atomically.
          tmp=/run/resolv.conf.tmp
          : > "$tmp"
          for ns in $dns; do
            printf 'nameserver %s\n' "$ns" >> "$tmp"
          done
          ${pkgs.busybox}/bin/mv -Tf "$tmp" /run/resolv.conf
        fi
        ;;
    esac
    exit 0
  '';

  # Best-effort DHCP for the QEMU user-mode NIC. It must never block boot, so
  # every step is guarded, total wait stays well inside s6-rc's 60s timeout-up
  # even with multiple NICs, and the script always exits 0.
  netScript = pkgs.writeScript "dictyonos-net-dhcp" ''
    #!${pkgs.busybox}/bin/sh
    set +e

    # /etc/resolv.conf points into /run and does not exist on a fresh boot. Seed
    # the QEMU user-mode resolver so name resolution works before (and even
    # without) a DHCP lease.
    [ -s /etc/resolv.conf ] || printf 'nameserver 10.0.2.3\n' > /run/resolv.conf

    start_ts="$(${pkgs.busybox}/bin/date +%s 2>/dev/null || echo 0)"
    for path in /sys/class/net/*; do
      [ -e "$path" ] || continue
      iface="''${path##*/}"
      [ "$iface" = "lo" ] && continue
      now_ts="$(${pkgs.busybox}/bin/date +%s 2>/dev/null || echo 0)"
      elapsed=$((now_ts - start_ts))
      [ "$elapsed" -ge 45 ] && { echo "net-dhcp: DHCP time budget reached; skipping remaining interfaces"; break; }
      rem=$((45 - elapsed))
      [ "$rem" -gt 20 ] && rem=20
      echo "net-dhcp: bringing up $iface"
      ${pkgs.busybox}/bin/ip link set "$iface" up
      ${pkgs.busybox}/bin/timeout "$rem" ${pkgs.busybox}/bin/udhcpc \
        -n -q -t 3 -T 3 -i "$iface" -s ${udhcpcScript} || true
    done
    echo "net-dhcp: done"
    exit 0
  '';

  # Asterinas has no background writeback: dirty pages leave the guest only when
  # something calls syncfs() on the filesystem that owns them.  The system-wide
  # sync(2) is not usable for this -- it logs
  #   block: failed to do Write on the device with error status: IoError
  # against the read-only system disk and does not reliably get around to the
  # state disk -- while syncfs() on /var works and returns 0.  Without this
  # timer everything written under /var would evaporate when the VM dies, i.e.
  # the state disk would not actually be reusable.
  stateSyncRun = pkgs.writeScript "dictyonos-state-sync" ''
    #!${pkgs.busybox}/bin/sh
    exec 2>&1
    while :; do
      ${pkgs.busybox}/bin/sleep 30
      echo "state-sync: committing /var"
      ${pkgs.busybox}/bin/sync -f /var || echo "state-sync: syncfs /var failed"
    done
  '';

  # User-space half of the automatic boot guard (stage1-init.sh). stage1
  # counts a boot of an unconfirmed generation and persists the count on the
  # state disk before handing off; this oneshot rewrites booted-generation to
  # the configuration that actually booted and resets boot-attempts once the
  # normal runlevel has come up. It is ordered after the services the
  # acceptance checks (state-sync, lix-daemon, ssh), and because it is an
  # s6-rc oneshot it never runs at all when activation fails before s6-rc
  # starts -- a broken generation cannot confirm itself.
  bootConfirmRun = pkgs.writeScript "dictyonos-boot-confirm" ''
    #!${pkgs.busybox}/bin/sh
    exec 2>&1
    PATH=${pkgs.busybox}/bin:$PATH
    STATE=/var/lib/dictyonos
    mkdir -p "$STATE" || { echo "boot-confirm: cannot create $STATE"; exit 1; }

    # stage1 recorded the generation it handed off to; fall back to what
    # activate linked only when that record is missing.
    gen="$(cat "$STATE/boot-candidate" 2>/dev/null || true)"
    if [ -z "$gen" ]; then
      gen="$(readlink /run/current-system 2>/dev/null || true)"
    fi
    # Same validity rules as usable() in stage1-init.sh and is_valid_cfg() in
    # dictyonos-switch: a sixos configuration directly under /nix/store, with
    # no '..' traversal, boot/init and an executable bin/activate.
    case "$gen" in
      /nix/store/*) ;;
      *)
        echo "boot-confirm: configuration path is not under /nix/store (got '$gen')"
        exit 1
        ;;
    esac
    case "$gen" in
      */../*|*/..)
        echo "boot-confirm: configuration path contains '..' (got '$gen')"
        exit 1
        ;;
    esac
    if [ ! -d "$gen" ]; then
      echo "boot-confirm: $gen is not a directory under /nix/store"
      exit 1
    fi
    if [ ! -e "$gen/boot/init" ] && [ ! -L "$gen/boot/init" ]; then
      echo "boot-confirm: $gen has no boot/init"
      exit 1
    fi
    if [ ! -x "$gen/bin/activate" ]; then
      echo "boot-confirm: $gen has no executable bin/activate"
      exit 1
    fi
    if [ ! -e /run/current-system ]; then
      echo "boot-confirm: /run/current-system does not exist; activation did not complete"
      exit 1
    fi

    # Verify the state-sync longrun is still up. s6-rc considers a longrun
    # without notification-fd "up" the moment s6-svc spawns ./run, so ordering
    # alone does not prove it stayed alive.
    if [ "$(${pkgs.s6}/bin/s6-svstat -o up /run/service/state-sync 2>/dev/null || true)" != "true" ]; then
      echo "boot-confirm: state-sync service is not up"
      exit 1
    fi

    # Prove both the writable store AND the Lix daemon socket work when Lix is
    # part of the profile (Lix is absent from the minimal profile). Both
    # probes are time-bounded so a wedged daemon or store cannot eat the whole
    # oneshot timeout-up budget (180000 ms, see the boot-confirm target).
    if [ -x /run/current-system/sw/bin/nix ]; then
      if [ -d /run/service/lix-daemon ]; then
        daemon_ok=0
        daemon_deadline=$(( $(${pkgs.busybox}/bin/date +%s) + 30 ))
        while [ "$(${pkgs.busybox}/bin/date +%s)" -lt "$daemon_deadline" ]; do
          if [ "$(${pkgs.s6}/bin/s6-svstat -o up /run/service/lix-daemon 2>/dev/null || true)" = "true" ] \
             && [ -S /nix/var/nix/daemon-socket/socket ] \
             && ${pkgs.busybox}/bin/timeout 5 /run/current-system/sw/bin/nix store ping --store daemon >/dev/null 2>&1; then
            daemon_ok=1
            break
          fi
          sleep 1
        done
        if [ "$daemon_ok" != 1 ]; then
          echo "boot-confirm: lix-daemon failed readiness probe within 30s"
          exit 1
        fi
      fi
      out="$(${pkgs.busybox}/bin/timeout 10 /run/current-system/sw/bin/nix eval --expr '1 + 1' 2>&1)" || {
        echo "boot-confirm: nix eval failed or timed out: $out"
        exit 1
      }
      if [ "$out" != 2 ]; then
        echo "boot-confirm: nix eval printed '$out', expected 2"
        exit 1
      fi
    fi

    # When ssh is part of the profile, wait for the readiness marker sshRun
    # writes right before it execs dropbear (after its IPv4 address wait and
    # host-key setup), then confirm dropbear is the running process and
    # answers a real TCP banner handshake over loopback (sshRun binds
    # 127.0.0.1:22 alongside the NIC address because Asterinas does not
    # hairpin connections sent to a non-loopback local IP).
    #
    # Waiting for the marker is what keeps a no-NIC or DHCP-failure boot (60s
    # wait inside sshRun) from tripping this readiness probe. The 120s budget
    # starts after the Lix probes above, so the worst case (30s + 10s + 120s)
    # stays inside the oneshot's timeout-up = 180000 ms.
    if [ -d /run/service/ssh ]; then
      ssh_ok=0
      ssh_deadline=$(( $(${pkgs.busybox}/bin/date +%s) + 120 ))
      while [ "$(${pkgs.busybox}/bin/date +%s)" -lt "$ssh_deadline" ]; do
        if [ -e /run/dropbear.ready ]; then
          ssh_pid="$(${pkgs.s6}/bin/s6-svstat -o pid /run/service/ssh 2>/dev/null || true)"
          ssh_comm="$(cat "/proc/$ssh_pid/comm" 2>/dev/null || true)"
          # Pass -s 127.0.0.1: busybox nc calls bind(0.0.0.0:0) when -s is omitted,
          # which Asterinas rejects with EADDRNOTAVAIL (gotcha 8).
          if [ "$(${pkgs.s6}/bin/s6-svstat -o up /run/service/ssh 2>/dev/null || true)" = "true" ] \
             && [ "$ssh_comm" = "dropbear" ] \
             && ${pkgs.busybox}/bin/nc -n -s 127.0.0.1 -w 2 127.0.0.1 22 </dev/null 2>/dev/null \
                  | ${pkgs.busybox}/bin/grep -q '^SSH-2[.]0-'; then
            ssh_ok=1
            break
          fi
        fi
        sleep 1
      done
      if [ "$ssh_ok" != 1 ]; then
        echo "boot-confirm: ssh (dropbear) did not become ready within 120s"
        exit 1
      fi
    fi

    # Persist the confirmation on the state disk. The explicit syncfs is what
    # makes it survive a crash right after this point, instead of waiting for
    # the 30 s state-sync timer.
    printf '%s\n' "$gen" > "$STATE/booted-generation.tmp" || exit 1
    mv -Tf "$STATE/booted-generation.tmp" "$STATE/booted-generation" || exit 1
    printf '0\n' > "$STATE/boot-attempts.tmp" || exit 1
    mv -Tf "$STATE/boot-attempts.tmp" "$STATE/boot-attempts" || exit 1
    rm -f "$STATE/boot-attempts-for" "$STATE/boot-attempts-for.tmp"
    sync -f /var 2>/dev/null || sync 2>/dev/null || true
    echo "boot-confirm: confirmed $gen; boot-attempts reset to 0"
  '';

  # The generation switch, installed as an ordinary command. linkFarm makes it a
  # symlink into the store rather than a copy built by a stdenv derivation, so
  # what the image ships is exactly scripts/dictyonos-switch.
  #
  # It writes nextboot/prevboot into /nix/var/nix/profiles, which stage1-init
  # reads on the way up (see stage1-init.sh): that is the only thing that makes
  # a second configuration selectable without editing the launcher.
  dictyonos-switch = pkgs.linkFarm "dictyonos-switch" [
    {
      name = "bin/dictyonos-switch";
      path = ./scripts/dictyonos-switch;
    }
  ];

  # Minimal SSH: dropbear, public-key only. The launcher generates a throwaway
  # keypair on the host and passes the public half on the kernel command line as
  #   dictyonos.ssh_key_type=ssh-ed25519 dictyonos.ssh_key=<base64 blob>
  # The blob carries no whitespace, which is what makes it survive the kernel
  # splitting /proc/cmdline on spaces.
  sshRun = pkgs.writeScript "dropbear-run" ''
    #!${pkgs.busybox}/bin/sh
    exec 2>&1

    # /run is a tmpfs recreated every boot. Remove any readiness marker left
    # behind by a previous run of this service (s6-supervise restart); it is
    # written again just before dropbear is exec'd.
    ${pkgs.busybox}/bin/rm -f /run/dropbear.ready /run/dropbear.ready.tmp

    KEYDIR=/var/lib/dropbear
    AUTH=/root/.ssh/authorized_keys
    AUTH_DIR="$(dirname "$AUTH")"
    mkdir -p "$KEYDIR" "$AUTH_DIR"
    chmod 0700 "$KEYDIR" "$AUTH_DIR"

    ktype=""
    kblob=""
    for x in $(cat /proc/cmdline); do
      case "$x" in
        dictyonos.ssh_key_type=*) ktype="''${x#dictyonos.ssh_key_type=}" ;;
        dictyonos.ssh_key=*)      kblob="''${x#dictyonos.ssh_key=}" ;;
      esac
    done

    if [ -n "$kblob" ]; then
      ktype="''${ktype:-ssh-ed25519}"
      case "$ktype" in
        ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp256|ecdsa-sha2-nistp384|ecdsa-sha2-nistp521|sk-ssh-ed25519@openssh.com|sk-ecdsa-sha2-nistp256@openssh.com)
          ;;
        *)
          echo "dropbear: ignoring unsupported dictyonos.ssh_key_type '$ktype'"
          kblob=""
          ;;
      esac
      case "$kblob" in
        ""|*[!A-Za-z0-9+/=]*)
          if [ -n "$kblob" ]; then
            echo "dropbear: ignoring malformed base64 dictyonos.ssh_key blob"
            kblob=""
          fi
          ;;
      esac
    fi

    if [ -n "$kblob" ]; then
      # Preserve user-managed keys on the state disk while replacing only the
      # launcher-managed entries: the current comment tag 'dictyonos-managed'
      # (written here and seeded by image mode in scripts/run-vm.sh) and the
      # legacy 'dictyonos' tag. The replacement is atomic with mode 0600.
      {
        if [ -f "$AUTH" ]; then
          ${pkgs.busybox}/bin/grep -v -e ' dictyonos-managed$' -e ' dictyonos$' "$AUTH" 2>/dev/null || true
        fi
        printf '%s %s dictyonos-managed\n' "$ktype" "$kblob"
      } > "$AUTH.tmp"
      chmod 0600 "$AUTH.tmp"
      ${pkgs.busybox}/bin/mv -Tf "$AUTH.tmp" "$AUTH"
      echo "dropbear: installed the authorized key from the kernel command line"
    elif [ ! -s "$AUTH" ]; then
      echo "dropbear: no authorized key; pass dictyonos.ssh_key=... or write $AUTH"
    else
      chmod 0600 "$AUTH" 2>/dev/null || true
    fi

    # Bind the interface's own address, not the wildcard.  Asterinas resolves
    # bind() addresses in its local routing table (route::lookup_local_iface)
    # and rejects anything that is not a local address, so both bind(0.0.0.0:22)
    # and bind(::) fail with EADDRNOTAVAIL ("Cannot assign requested address").
    # Plain "-p 22" is worse still: dropbear would take the IPv6 wildcard from
    # getaddrinfo, fail, and give up with "No listening ports available" without
    # ever trying IPv4.
    #
    # The address is not known until the DHCP client has a lease, and this
    # service may well start first, so wait for it -- a few seconds of waiting
    # in a longrun costs nothing.
    addr=""
    tries=0
    while [ "$tries" -lt 60 ]; do
      addr="$(${pkgs.busybox}/bin/ip -4 addr show 2>/dev/null | ${pkgs.busybox}/bin/awk '/inet /{print $2}' | ${pkgs.busybox}/bin/cut -d/ -f1 | ${pkgs.busybox}/bin/grep -v '^127[.]' | ${pkgs.busybox}/bin/head -1)"
      [ -n "$addr" ] && break
      sleep 1
      tries=$((tries + 1))
    done
    if [ -z "$addr" ]; then
      echo "dropbear: no IPv4 address after 60s; listening on loopback only"
      addr=127.0.0.1
    fi
    echo "dropbear: listening on $addr:22"
    set -- -F -E -s -p "$addr:22"
    if [ "$addr" != "127.0.0.1" ]; then
      set -- "$@" -p 127.0.0.1:22
    fi

    # A host key on the state disk survives reboots; without one, fall back to
    # ephemeral in-memory keys.
    if [ ! -s "$KEYDIR/dropbear_ed25519_host_key" ]; then
      ${pkgs.dropbear}/bin/dropbearkey -t ed25519 -f "$KEYDIR/dropbear_ed25519_host_key" >/dev/null 2>&1 || true
    fi
    if [ -s "$KEYDIR/dropbear_ed25519_host_key" ]; then
      set -- "$@" -r "$KEYDIR/dropbear_ed25519_host_key"
    else
      set -- "$@" -R
    fi

    # Signal boot-confirm that this run script is done waiting for an IPv4
    # address and about to exec dropbear. Written atomically; boot-confirm
    # still requires dropbear's process name and a real SSH banner before it
    # confirms, and /run is a tmpfs recreated every boot, so the marker can
    # never be stale across boots. Failing to write it is not fatal here:
    # dropbear itself is still started.
    ${pkgs.busybox}/bin/rm -f /run/dropbear.ready.tmp
    if printf 'ready\n' > /run/dropbear.ready.tmp \
       && ${pkgs.busybox}/bin/mv -Tf /run/dropbear.ready.tmp /run/dropbear.ready; then
      :
    else
      ${pkgs.busybox}/bin/rm -f /run/dropbear.ready.tmp
      echo "dropbear: warning: could not write /run/dropbear.ready"
    fi

    exec ${pkgs.dropbear}/bin/dropbear "$@"
  '';

  # ---------------- log rotation --------------------------------------

  # sixos' add-loggers pipes every longrun's stdout into a per-service
  # s6-log longrun at /var/log/<service>.  Its default policy (s1000000 n20 t)
  # has no total-size cap, so this explicit policy bounds what one service can
  # hold on the 512 MiB state disk:
  #
  #   s1000000   rotate current at ~1 MB (998 KB effective, 2 KB tolerance)
  #   n5         keep at most 5 archived files
  #   S5000000   and at most 5 MiB of archives in total
  #   t          prepend a TAI64N timestamp to every line
  #
  # current (<= 1 MiB) + archives (<= 5 MiB) = at most 6 MiB per service,
  # 18 MiB across ssh, lix-daemon and state-sync.  Deliberately no -b: a full
  # state disk must never block the producer (ssh or the console).  s6-log
  # reports write errors on stderr, which mkFunnel wires to stdout and thus to
  # the console/catch-all logger.
  logRotate = "s1000000 n5 S5000000 t";

  mkLogRun = service: pkgs.writeScript "dictyonos-log-${service}" ''
    #!${pkgs.busybox}/bin/sh
    logdir=/var/log/${service}
    # Probe the logdir before exec'ing s6-log.  Without a usable logdir (no
    # /var, or a full state disk) s6-log would exit and be restarted in a loop
    # while the service's stdout pipe has no reader.  Fall back to s6-cat --
    # the same console logger sixos uses for uncaughtLogs -- so the service
    # and the console/ssh entry points stay usable.
    if ${pkgs.busybox}/bin/mkdir -p "$logdir" 2>/dev/null \
       && ${pkgs.busybox}/bin/touch "$logdir/.write-test" 2>/dev/null; then
      ${pkgs.busybox}/bin/rm -f "$logdir/.write-test" 2>/dev/null
    else
      echo "dictyonos-logger: $logdir is not writable; forwarding ${service} output to console" >&2
      exec ${pkgs.s6-portable-utils}/bin/s6-cat
    fi
    exec ${pkgs.s6}/bin/s6-log ${logRotate} "$logdir"
  '';
  # ---------------- sixos site ----------------------------------------

  siteDir = {
    globals = { };

    # sixos apply-tags starts from an empty attrset when no tag overlay is
    # active (lib.composeManyExtensions [] evaluates to (_: _: {})), which
    # collapses the whole host down to nothing. This always-on tag carries an
    # identity overlay so the host survives the tag pass. The tag set is
    # otherwise left empty on purpose: every upstream tag drags in
    # kexec/ownerboot/initrd machinery we do not want on Asterinas.
    tags.dictyonos = {
      overlays = [ (final: prev: prev) ];
      implies = { };
    };

    subnets = { };
    overlay = [ ];

    hosts.${hostName} = hostFinal: hostPrev:
      let
        # sixos' add-loggers calls passthru.logger with (spath, service) for
        # every longrun.  Replace its unbounded default s6-log invocation with
        # the bounded policy above, and keep the same after-dependencies the
        # default logger uses (the state disk is mounted before it starts).
        rotatingLogger = service: _spath: _service: hostFinal.six.mkLogger {
          run = mkLogRun service;
          passthru.after = [
            hostFinal.targets.set-hostname
            hostFinal.targets.mounts.""
          ];
        };
      in
      {
      canonical = "x86_64-linux-gnu";
      pkgs = hostPkgs;

      tags = hostPrev.tags // {
        dictyonos = true;
        has-initrd = false;
        has-initrd-abduco = false;
        has-initrd-lvm = false;
        has-initrd-mount-root = false;
        has-initrd-switch-root = false;
        is-bootloader-grub = false;
        # "The machine has a hardware clock."  Asterinas has no RTC driver, so
        # that is not literally true, but the tag's only two effects here are
        # both wanted:
        #   * it stops sixos from installing its *file-backed* fake hwclock
        #     (hwclock-fake + hwclock-fake-updater, which redirfd a state file
        #     into /etc).  On a read-only root that dies immediately and
        #     s6-supervise restarts it about once a second, forever -- taking
        #     the whole console with it, since every death also runs sixos'
        #     generated finish.user, which prints "execlineb: fatal: ...".
        #   * it installs the real hwclock oneshot instead, whose scripts end in
        #     "|| true" and therefore cannot fail or spin.
        # Either way the clock at boot comes from the kernel.
        has-hwclock = true;
        system-isx86_64 = false;
      };

      boot = hostPrev.boot // {
        rootfs = {
          label = "dictyonos";
          parameter = "/dev/vda";
          first-mount-is-readonly = false;
        };

        kernel = hostPrev.boot.kernel // {
          # sixos only needs payload (what the bootloader consumes) and params;
          # there is no Linux module tree underneath Asterinas.
          package = pkgs.runCommand "dictyonos-kernel-pkg" { } "mkdir -p $out";
          modules = null;
          modules-blacklist = [ ];
          firmware = [ ];
          image = kernelPayload;
          payload = kernelPayload;
          params = [
            "root=/dev/vda"
            # Asterinas' ROOT_MOUNT_READ_ONLY defaults to true (kernel/core/src/fs/rootfs.rs);
            # "rw" keeps the initial initramfs root writable so stage1-init can create
            # mountpoints, while stage1-init itself explicitly mounts /dev/vda(2) -o ro.
            "rw"
            "console=ttyS0"
            "loglevel=warn"
            "earlycon"
            "panic=1"
          ];
          console = {
            device = "ttyS0";
            baud = 115200;
          };
        };

        # We supply our own initramfs and drive the handoff ourselves, but sixos
        # reads boot.initrd.image when writing boot/kernel-params, so point it at
        # the real thing.
        initrd = {
          image = "${initramfs}/initrd";
          contents = { };
          ttys = { };
          mount-root = [ ];
        };
      };

      # Global userland. Lix replaces Nix as the default package manager.
      sw = pkgs.buildEnv {
        name = "dictyonos-sw";
        paths = [
          pkgs.busybox
          pkgs.s6
          pkgs.s6-rc
          pkgs.s6-portable-utils
          pkgs.doas
          dictyonos-switch
        ] ++ lib.optionals profileAttrs.hasSsh [
          pkgs.dropbear
        ] ++ lib.optionals profileAttrs.hasLix [
          # Lix verifies TLS with libcurl, and the image would otherwise ship no
          # trust store at all: every https:// substitution (and any other
          # https client in the guest) fails with "unable to get local issuer
          # certificate". nix.conf points Lix straight at this bundle.
          pkgs.cacert
          lix
        ] ++ profileAttrs.extraPackages;
        pathsToLink = [
          "/bin"
          "/sbin"
          "/share"
        ];
        ignoreCollisions = true;
      };

      # Extra symlinks that mkConfiguration plants inside the configuration tree.
      extra-configuration-links =
        lib.optionalAttrs profileAttrs.hasLix {
          "etc/nix/nix.conf" = nixConf;
        } // {
          "etc/profile" = shellProfile;
        };

      # iproute2's routing-table names. sixos' activation links
      # /etc/iproute2 -> /run/current-system/etc/iproute2 on first boot, and on a
      # read-only root that `ln` cannot succeed -- under `set -e` it would kill
      # activation before s6-rc-init. Baking the file into the configuration makes
      # the link rootfs.nix creates valid, so the linkify pass is skipped
      # entirely. hostPrev.etc has to be carried over by hand because extension
      # sets are merged shallowly (same reason as `tags` and `boot` above).
      etc = (hostPrev.etc or { hosts = { }; })
        // lib.optionalAttrs profileAttrs.hasIproute2 {
          iproute2.rt_tables = {
            local = 255;
            main = 254;
            default = 253;
            unspec = 0;
          };
        };

      doas-conf = [ "permit nopass root" ];

      # Deliberately minimal target set: no mdevd (Asterinas has no netlink
      # hotplug daemon), no dnscache, no syslog.
      targets = {
        default = hostFinal.six.mkBundle { };
        global.mounts = hostFinal.six.mkBundle { passthru.before = [ hostFinal.targets.default ]; };
        global.coldplug = hostFinal.six.mkBundle { };
        global.set-hostname = hostFinal.six.mkBundle { };
        global.hwclock = hostFinal.six.mkBundle { };

        set-hostname = hostFinal.services.set-hostname { hostname = hostFinal.name; };

        mounts = {
          # The initramfs already moved a live /proc and /sys into the new root;
          # re-mounting them would fail with EBUSY, so these stay empty bundles
          # while still satisfying the after references other targets make.
          proc = hostFinal.six.mkBundle { };
          sys = hostFinal.six.mkBundle { };
          dev.pts = hostFinal.services.mount { where = "/dev/pts"; };
          dev.shm = hostFinal.services.mount { where = "/dev/shm"; };
          tmp = hostFinal.services.mount {
            where = "/tmp";
            fstype = "tmpfs";
            options = [
              "nodev"
              "nosuid"
              "mode=1777"
              # Generous, because a guest-side Lix build unpacks and
              # assembles its output under TMPDIR.
              "size=1g"
            ];
          };
          # The root filesystem is attached read-only on purpose: the system
          # image is a shared artifact, and everything mutable lives on the
          # state disk that stage1 grafts over /var. Remounting / read-write
          # would both fail (EROFS) and defeat the design. The one part of the
          # image that has to be writable -- /nix/store -- is handled there
          # instead, as an overlay with its upper layer under /var; see
          # stage1-init.sh. So like proc/sys this is an empty bundle that exists
          # only to satisfy the after-references other targets make.
          "" = hostFinal.six.mkBundle { };
        };

        # Long-running services must go through mkFunnel: it is the sixos helper
        # that produces the ./run script s6-rc-compile expects, and it also wires
        # up the per-service logger.
        #
        # There is deliberately no getty target here: s6-linux-init-maker is
        # invoked with -G (see sixos/mkConfiguration/default.nix, which derives
        # it from boot.kernel.console), so it already supervises an "early
        # getty" on ttyS0. A second getty cannot take the controlling terminal
        # and just fails with TIOCSCTTY.
        # Periodically commit the state disk (see stateSyncRun).
        state-sync = hostFinal.six.mkFunnel {
          run = stateSyncRun;
          passthru.after = [ hostFinal.targets.mounts."" ];
          passthru.logger = rotatingLogger "state-sync";
        };
        # Record a successful boot (see bootConfirmRun). Part of the default
        # runlevel like every other target here; the after list orders it after
        # the longruns that make the system useful.
        boot-confirm = hostFinal.six.mkOneshot {
          up = bootConfirmRun;
          # 180 s: up to 30 s for the Lix daemon probe, 10 s for nix eval and
          # 120 s for ssh readiness (sshRun may itself wait 60 s for an IPv4
          # address before it signals readiness).
          timeout-up = 180000;
          passthru.after = [ hostFinal.targets.state-sync ]
            ++ lib.optionals profileAttrs.hasSsh [ hostFinal.targets.ssh ]
            ++ lib.optionals profileAttrs.hasLix [ hostFinal.targets.lix-daemon ];
        };
      } // lib.optionalAttrs profileAttrs.hasNetDhcp {
        # Best-effort DHCP; guarded so a missing or unsupported NIC cannot stall
        # the boot.
        net-dhcp = hostFinal.six.mkOneshot {
          up = netScript;
          timeout-up = 60000;
          passthru.after = [ hostFinal.targets.mounts."" ];
        };
      } // lib.optionalAttrs profileAttrs.hasLix {
        lix-daemon = hostFinal.six.mkFunnel {
          run = lixDaemonRun;
          passthru.after = [ hostFinal.targets.mounts."" ];
          passthru.logger = rotatingLogger "lix-daemon";
        };
      } // lib.optionalAttrs profileAttrs.hasSsh {
        # Remote access, so the serial console is not the only way in.
        # Ordered after net-dhcp when present so the interface normally already
        # has its IPv4 lease before dropbear looks up a local bind address.
        ssh = hostFinal.six.mkFunnel {
          run = sshRun;
          passthru.after = [ hostFinal.targets.mounts."" ]
            ++ lib.optionals profileAttrs.hasNetDhcp [ hostFinal.targets.net-dhcp ];
          passthru.logger = rotatingLogger "ssh";
        };
      };
    };
  };

  sixos = import sixos-src {
    nixpkgs-path = nixpkgs-src;
    inherit infuse;
    # sixos' default fetches yants from code.tvl.fyi, which now answers the
    # fetch with a Cloudflare challenge (403). flake.nix passes the yants
    # source file from the locked tvl-fyi/depot input; keep the same
    # content-addressed fetchurl fallback for non-flake evaluation.
    yants = import (
      if yants-src != null then
        yants-src
      else
        builtins.fetchurl {
          url = "https://raw.githubusercontent.com/tvl-fyi/depot/aa122cbae78ce97d60c0c98ba14df753d97e40b1/nix/yants/default.nix";
          sha256 = "026j3a02gnynv2r95sm9cx0avwhpgcamryyw9rijkmc278lxix8j";
        }
    );
    # The upstream yants types lag behind the host attribute set (they still
    # describe boot.rootfs as a string); the runtime shape is checked by sixos
    # itself, so skip the stale static check.
    check-types = false;
    site-dir = siteDir;
  };

  host = sixos.hosts.${hostName};

  # Everything that has to end up inside the root filesystem image.
  closureInfo = pkgs.closureInfo { rootPaths = [ host.configuration ]; };
in
{
  inherit
    lib
    lix
    lixPkgs
    infuse
    system
    ;
  # The package set of the selected profile (minimal swaps `nix` for the shim).
  pkgs = hostPkgs;
  inherit profile profileSpec profileAttrs;
  inherit
    initramfs
    kernelPayload
    haveKernel
    closureInfo
    ;
  inherit (host) configuration;
  inherit host;

  configurationPath = "${host.configuration}";
  kernelParamsFile = "${host.configuration}/boot/kernel-params";
}
