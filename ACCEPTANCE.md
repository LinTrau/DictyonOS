# dictyonos: acceptance transcript

This is the acceptance record for this tree. Everything below was captured on a
stock, non-interactive boot: there is no manual step of any kind. Six command
runs (twelve boots in total) were recorded on 27 December 2026, all on the same
tree and all exiting 0:

* **Direct kernel boot**, `AUTO=1 EPHEMERAL=1 nix run` (the default): QEMU gets the
  kernel with `-kernel`, the initramfs with `-initrd` and the ext2 rootfs as
  `/dev/vda`. The run boots the machine **twice against the same state disk**:
  the first boot has to bring the system up, and the second has to show that what
  the first one wrote is still there.
* **Direct rollback**, `AUTO=1 ROLLBACK=1 nix run`: a **separate** command run on
  the state disk the two-boot run left behind (where `nextboot` names the newer
  generation and `prevboot` the generation that was in use before it). It boots
  the machine once with `dictyonos.rollback=1` on the kernel command line and has
  to come up on `prevboot`.
* **Image boot**, `AUTO=1 EPHEMERAL=1 nix run .#boot-image`: QEMU gets no
  `-kernel`, `-initrd` or `-append` at all. SeaBIOS boots the raw disk image
  (`packages.bootImage`), Limine 12.5.2 reads `limine.conf` and loads the
  multiboot2 kernel copy and initramfs, and stage1-init mounts partition 2 of
  that image as `/dev/vda2`. The same two-boot acceptance passes.
* **Image rollback**, `AUTO=1 ROLLBACK=1 nix run .#boot-image`: a **separate**
  command run on the image run's state disk; it selects Limine's
  `dictyonos (prevboot, rollback)` entry and comes up on `prevboot`.
* **Automatic rollback (direct)**, `AUTO=1 GUARD=1 nix run`: starts from a fresh
  state disk, confirms a good generation, switches `nextboot` to a copy whose
  `bin/activate` deliberately fails before s6-rc, boots that broken generation
  once (it must count attempt 1 and must not confirm), and then boots again;
  stage1 has to fall back to `prevboot` on its own, rewrite `nextboot`, confirm
  the good generation and pass ssh.
* **Automatic rollback (image)**, `AUTO=1 GUARD=1 nix run .#boot-image`: the same
  three-boot regression from the self-bootable image, with its own fresh state
  disk.

This record was captured on 27 December 2026 between 12:13:24 and 12:25:18 CST
(UTC+8), against the asterinas pin `2912c5390` and the flake.lock in this tree,
at `git HEAD` `088369c` plus the uncommitted working-tree fixes present in this
tree. The command
`nix build --no-link --print-out-paths .#bootImage .#rootfs .#kernel .#initramfs .#system`
produced:

* kernel: `/nix/store/yw7z4xcmmaz1xpvgdb4k6zkjg43p37ri-asterinas-kernel-0.19.0/asterinas-osdk-bin.elf`
* initramfs: `/nix/store/3caq59403rbl0n1cpi7474bqgkkc0ga8-initrd/initrd`
* rootfs: `/nix/store/rk6qdf1s90z9phhl2cl66wlrx0bra772-dictyonos-rootfs-1`
* system configuration: `/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version`
* boot image: `/nix/store/6gqy9mxfwpv8jg2dzd6igvbig86lz1fz-dictyonos-bootable-image-1/dictyonos-bootable.img`

The runs were executed from the working directories below so that each command
keeps its own state disk and transcripts, and with distinct forwarded SSH ports.
The exact commands, exit statuses and host-measured durations were:

| # | run | working directory | command | exit | duration |
| --- | --- | --- | --- | --- | --- |
| 1 | Direct kernel boot (two boots) | `/tmp/accept-final3/direct` | `AUTO=1 EPHEMERAL=1 SSH_PORT=2241 nix run /home/scil/项目/dictyonos/dictyonos` | 0 | 169 s |
| 2 | Direct rollback (one boot) | `/tmp/accept-final3/direct` | `AUTO=1 ROLLBACK=1 SSH_PORT=2243 SERIAL_LOG=/tmp/accept-final3/direct/serial-rollback.log nix run /home/scil/项目/dictyonos/dictyonos` | 0 | 44 s |
| 3 | Image boot (two boots) | `/tmp/accept-final3/image` | `AUTO=1 EPHEMERAL=1 SSH_PORT=2242 nix run /home/scil/项目/dictyonos/dictyonos#boot-image` | 0 | 201 s |
| 4 | Image rollback (one boot) | `/tmp/accept-final3/image` | `AUTO=1 ROLLBACK=1 SSH_PORT=2244 SERIAL_LOG=/tmp/accept-final3/image/serial-rollback.log nix run /home/scil/项目/dictyonos/dictyonos#boot-image` | 0 | 62 s |
| 5 | Automatic rollback (direct, three boots) | `/tmp/accept-final3/guard-direct` | `AUTO=1 GUARD=1 SSH_PORT=2245 nix run /home/scil/项目/dictyonos/dictyonos` | 0 | 101 s |
| 6 | Automatic rollback (image, three boots) | `/tmp/accept-final3/guard-image` | `AUTO=1 GUARD=1 SSH_PORT=2246 nix run /home/scil/项目/dictyonos/dictyonos#boot-image` | 0 | 137 s |

Total host-measured time for all six runs: 714 s (11 min 54 s).

The state disks were:

| state disk | used by |
| --- | --- |
| `/tmp/accept-final3/direct/.dictyonos-vm/state.ext2` | runs 1 and 2 (run 2 reuses run 1's disk) |
| `/tmp/accept-final3/image/.dictyonos-vm/state.ext2` | runs 3 and 4 (run 4 reuses run 3's disk) |
| `/tmp/accept-final3/guard-direct/.dictyonos-vm/state.ext2` | run 5 (recreated from scratch because `GUARD=1` always starts fresh) |
| `/tmp/accept-final3/guard-image/.dictyonos-vm/state.ext2` | run 6 (recreated from scratch because `GUARD=1` always starts fresh) |

Runs 2 and 4 also set `SERIAL_LOG` because they start in the same working
directory as runs 1 and 3 and must not overwrite the boot-1 capture.

The equivalent commands from a checkout of this repository are:

```sh
AUTO=1 EPHEMERAL=1 nix run
AUTO=1 ROLLBACK=1 nix run
AUTO=1 EPHEMERAL=1 nix run .#boot-image
AUTO=1 ROLLBACK=1 nix run .#boot-image
AUTO=1 GUARD=1 nix run
AUTO=1 GUARD=1 nix run .#boot-image
```

or, for just the first of the two direct boots:

```sh
AUTO=1 BOOT2=0 nix run
```

No artifact overrides (`DICTYONOS_*`) are used. In direct mode the kernel, the
initramfs, the root filesystem, the state disk and the kernel command line all
come straight out of the flake. In image mode the kernel copy, the initramfs,
the command line and the root filesystem come out of `packages.bootImage`, and
only the state disk and host-side launcher are added. The launcher types the
commands below into the serial console itself and waits for each one to answer
before typing the next, so the transcript is in the order it happened. The step
that writes `/var/persist-late` deliberately sleeps 35 s in the middle. The
`GUARD=1` runs only change the guest's own writable store: they copy the running
configuration to `/nix/store/dictyonos-broken-generation`, replace that copy's
`bin/activate` with a script that prints
`dictyonos-broken-generation: activate deliberately fails` and exits 1, and then
let stage1's selection logic run across two more boots.

Every serial transcript below is extracted mechanically from the raw capture of
its run: ANSI escape sequences, carriage returns, terminal line padding and
trailing whitespace are stripped; blank lines are removed; kernel log lines
(including the `[ time] WARN/ERROR` lines and the read-only-disk writeback
`ERROR` burst after `poweroff -f`) and the Asterinas banner are dropped; and
`...` marks every other elision (the bootloader/kernel preamble before
`[dictyonos-init]`, and lines elided inside the guard excerpts). s6-rc service
startup lines and the `boot-confirm` lines of each boot are kept in the boot
transcripts. The raw serial captures are the `serial*.log` files in the
directories listed above.

## Boot 1, from the serial console

The filtered transcript starts at the initramfs handoff (`...` marks the dropped
bootloader/kernel preamble) and runs through the launcher's `poweroff -f`. It
includes the s6-rc service startup lines, the `boot-confirm` oneshot and the
interactive acceptance session.

```text
...
[dictyonos-init] kernel cmdline: /nix/store/yw7z4xcmmaz1xpvgdb4k6zkjg43p37ri-asterinas-kernel-0.19.0/asterinas-osdk-bin.elf root=/dev/vda rw console=ttyS0 loglevel=warn earlycon panic=1 init=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version/boot/init configuration=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version dictyonos.ssh_key_type=ssh-ed25519 dictyonos.ssh_key=AAAAC3NzaC1lZDI1NTE5AAAAIBAHwpJ1qjoYJoY0OU/TwlqwiX4yiyKyIMbyDrsuNJjn
[dictyonos-init] configuration=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] root=/dev/vda
[dictyonos-init] mounted read-only system image from /dev/vda on /sysroot
[dictyonos-init] mounted writable state disk /dev/vdb on /var
[dictyonos-init] seeded nextboot from the system image: /nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] mounted a writable overlay on /nix/store (upper layer under /var)
[dictyonos-init] boot state: booted-generation=none boot-attempts=0
[dictyonos-init] boot state: nextboot=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version prevboot=none
[dictyonos-init] boot-attempts: booting unconfirmed /nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version (attempt 1)
[dictyonos-init] handing off to /nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version/boot/init (from nextboot)
24 blocks
  s6-linux-init version 1.1.2.0
s6-linux-init: warning: unable to ioctl KDSIGACCEPT on tty0 (kbrequest will not be handled): Inappropriate ioctl for device
s6-linux-init: warning: unable to trap ctrl-alt-del: Invalid argument
/run/service/s6-linux-init-early-getty #
s6-rc: info: service s6rc-fdholder: starting
s6-rc: info: service s6rc-oneshot-runner: starting
s6-rc: info: service s6rc-oneshot-runner successfully started
s6-rc: info: service set-hostname: starting
s6-rc: info: service net-dhcp: starting
s6-rc: info: service mounts.tmp: starting
s6-rc: info: service mounts.dev.shm: starting
s6-rc: info: service mounts.dev.pts: starting
s6-rc: info: service hwclock: starting
kernel.hostname = dictyonos
s6-rc: info: service set-hostname successfully started
s6-rc: info: service s6rc-fdholder successfully started
s6-rc: info: service state-sync-log: starting
net-dhcp: done
s6-rc: info: service ssh-log: starting
s6-rc: info: service lix-daemon-log: starting
s6-rc: info: service net-dhcp successfully started
hwclock: Cannot access the Hardware Clock via any known method.
hwclock: Use the --verbose option to see the details of our search for an access method.
s6-rc: info: service hwclock successfully started
s6-rc: info: service mounts.dev.pts successfully started
s6-rc: info: service mounts.tmp successfully started
s6-rc: info: service mounts.dev.shm successfully started
s6-rc: info: service ssh-log successfully started
s6-rc: info: service ssh: starting
s6-rc: info: service state-sync-log successfully started
s6-rc: info: service state-sync: starting
s6-rc: info: service lix-daemon-log successfully started
s6-rc: info: service lix-daemon: starting
s6-rc: info: service ssh successfully started
s6-rc: info: service state-sync successfully started
s6-rc: info: service lix-daemon successfully started
s6-rc: info: service boot-confirm: starting
boot-confirm: confirmed /nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version; boot-attempts reset to 0
s6-rc: info: service boot-confirm successfully started
/run/service/s6-linux-init-early-getty # echo ==== DICTYONOS ACCEPTANCE boot 1 =
===; echo DICTYONOS-OK-"01"
==== DICTYONOS ACCEPTANCE boot 1 ====
DICTYONOS-OK-01
/run/service/s6-linux-init-early-getty # uname -a; echo DICTYONOS-OK-"02"
Linux dictyonos 5.13.0 #1 SMP Thu Jan  1 00:00:00 UTC 1970 x86_64 GNU/Linux
DICTYONOS-OK-02
/run/service/s6-linux-init-early-getty #
cat /proc/version 2>/dev/null; cat /pro
c/1/comm 2>/dev/null; echo DICTYONOS-OK-"03"
Linux version 5.13.0 (dictyonos@builder) (rustc 1.102.0-nightly) #1 SMP Thu Jan  1 00:00:00 UTC 1970
s6-svscan
DICTYONOS-OK-03
/run/service/s6-linux-init-early-getty # echo ---- PID 1 ----; readlink /proc/1/
exe; ps aux 2>/dev/null; echo DICTYONOS-OK-"04"
---- PID 1 ----
/nix/store/fqbzpslyx0mfwmiwpn7vbdar39g756dx-s6-2.12.0.4/bin/s6-svscan
PID   USER     TIME  COMMAND
    1 root      0:00 /nix/store/fqbzpslyx0mfwmiwpn7vbdar39g756dx-s6-2.12.0.4/bi
   44 root      0:00 s6-supervise s6-svscan-log
   45 root      0:00 /nix/store/fqbzpslyx0mfwmiwpn7vbdar39g756dx-s6-2.12.0.4/bi
   46 root      0:00 s6-supervise s6-linux-init-runleveld
   47 root      0:00 s6-supervise s6-linux-init-shutdownd
   48 root      0:00 s6-supervise s6-linux-init-early-getty
   49 root      0:00 /nix/store/fqbzpslyx0mfwmiwpn7vbdar39g756dx-s6-2.12.0.4/bi
   50 root      0:00 /nix/store/js0jfqxgrlb7bwk8lr1qa4h3cb4cd0fm-s6-linux-init-
   51 root      0:00 /nix/store/v9835pqvwavkylzv7a5jlvq2m0jd4ddz-busybox-1.36.1
   66 root      0:00 s6-supervise lix-daemon
   67 root      0:00 s6-supervise lix-daemon-log
   68 root      0:00 s6-supervise s6rc-fdholder
   69 root      0:00 s6-supervise s6rc-oneshot-runner
   70 root      0:00 s6-supervise ssh
   71 root      0:00 s6-supervise ssh-log
   72 root      0:00 s6-supervise state-sync
   73 root      0:00 s6-supervise state-sync-log
   79 root      0:00 /nix/store/fqbzpslyx0mfwmiwpn7vbdar39g756dx-s6-2.12.0.4/bi
   81 root      0:00 /nix/store/fqbzpslyx0mfwmiwpn7vbdar39g756dx-s6-2.12.0.4/bi
  123 root      0:00 /nix/store/fqbzpslyx0mfwmiwpn7vbdar39g756dx-s6-2.12.0.4/bi
  125 root      0:00 /nix/store/fqbzpslyx0mfwmiwpn7vbdar39g756dx-s6-2.12.0.4/bi
  126 root      0:00 /nix/store/fqbzpslyx0mfwmiwpn7vbdar39g756dx-s6-2.12.0.4/bi
  134 root      0:00 /nix/store/50gf8bygvm8cv7gw73w6w5injdrcpzhk-dropbear-2022.
  136 root      0:00 {yqqw32lw56s9plm} /nix/store/v9835pqvwavkylzv7a5jlvq2m0jd4
  137 root      0:04 /nix/store/23i45j5xlngp9hwwj0l9y4x9rq5j6i6r-lix-2.94.2/bin
  217 root      0:00 /nix/store/v9835pqvwavkylzv7a5jlvq2m0jd4ddz-busybox-1.36.1
  221 root      0:00 ps aux
DICTYONOS-OK-04
/run/service/s6-linux-init-early-getty # echo ---- s6 ----; if [ -d /run/s6-rc ]
; then echo activation-completed; else echo activation-FAILED; fi; ls /run/servi
ce; echo DICTYONOS-OK-"05"
---- s6 ----
activation-completed
lix-daemon                 s6rc-fdholder
lix-daemon-log             s6rc-oneshot-runner
s6-linux-init-early-getty  ssh
s6-linux-init-runleveld    ssh-log
s6-linux-init-shutdownd    state-sync
s6-svscan-log              state-sync-log
DICTYONOS-OK-05
/run/service/s6-linux-init-early-getty # echo ---- svstat ----; for s in ssh ssh
-log lix-daemon lix-daemon-log state-sync s6rc-oneshot-runner; do s6-svstat /run
/service/$s; done 2>&1; echo DICTYONOS-OK-"06"
---- svstat ----
up (pid 134) 36 seconds
up (pid 123) 36 seconds
up (pid 137) 36 seconds
up (pid 126) 36 seconds
up (pid 136) 36 seconds
up (pid 79) 37 seconds, ready 37 seconds
DICTYONOS-OK-06
/run/service/s6-linux-init-early-getty # echo ---- svclogs ----; echo '== ssh';
tail -25 /var/log/ssh/current 2>&1; echo '== lix-daemon'; tail -8 /var/log/lix-d
aemon/current 2>&1; echo '== state-sync'; tail -8 /var/log/state-sync/current 2>
&1; echo DICTYONOS-OK-"07"
---- svclogs ----
== ssh
@400000006b30908d2b2e7e69 dropbear: installed the authorized key from the kernel command line
@400000006b30908d2db2c38d dropbear: listening on 10.0.2.15:22
@400000006b30908d3126d313 [134] Dec 26 21:13:28 Not backgrounding
@400000006b30908f2f95b1a7 [202] Dec 26 21:13:30 Child connection from 127.0.0.1:32768
@400000006b30908f2fd6f6a9 [202] Dec 26 21:13:30 Exit before auth from <127.0.0.1:32768>: Exited normally
@400000006b3090920831f988 [207] Dec 26 21:13:33 Child connection from 10.0.2.2:46106
@400000006b3090920dcbc543 [207] Dec 26 21:13:33 Pubkey auth succeeded for 'root' with ssh-ed25519 key SHA256:hXZmZww8WKDeqANip7jti+JYYc9kedbhGpGC5LZz4Cw from 10.0.2.2:46106
@400000006b3090920e5f5ddd [207] Dec 26 21:13:33 Exit (root) from <10.0.2.2:46106>: Disconnect received
@400000006b3090920fbc144b [209] Dec 26 21:13:33 Child connection from 10.0.2.2:46122
@400000006b30909215233553 [209] Dec 26 21:13:33 Pubkey auth succeeded for 'root' with ssh-ed25519 key SHA256:hXZmZww8WKDeqANip7jti+JYYc9kedbhGpGC5LZz4Cw from 10.0.2.2:46122
@400000006b309092169ebb88 [209] Dec 26 21:13:33 Exit (root) from <10.0.2.2:46122>: Disconnect received
@400000006b30909216f20e03 [213] Dec 26 21:13:33 Child connection from 10.0.2.2:46136
@400000006b30909217622175 [213] Dec 26 21:13:33 Exit before auth from <10.0.2.2:46136>: Exited normally
@400000006b30909302d229f8 [214] Dec 26 21:13:34 Child connection from 10.0.2.2:46102
@400000006b30909302f12a5f [214] Dec 26 21:13:34 Exit before auth from <10.0.2.2:46102>: Error reading: Connection reset by peer
== lix-daemon
@400000006b30908f026dbdc0 accepted connection from pid 181
@400000006b30908f14239bee remote pid 181 is user root (trusted)
== state-sync
@400000006b3090ab26a4273d state-sync: committing /var
DICTYONOS-OK-07
/run/service/s6-linux-init-early-getty # echo ---- persist ----; echo early > /v
ar/persist-early; sync -f /var/persist-early; echo targeted-sync-exit=$?; cat /v
ar/persist-early; echo DICTYONOS-OK-"08"
---- persist ----
targeted-sync-exit=0
early
DICTYONOS-OK-08
/run/service/s6-linux-init-early-getty # echo ---- disks ----; mount | grep -E '
vda|vdb|nix/store|/var'; echo DICTYONOS-OK-"09"
---- disks ----
/dev/vda on / type ext2 (ro,relatime)
overlay on /nix/store type overlay (rw,relatime,lowerdir=/sysroot/nix/store,upperdir=/sysroot/var/nix-store-upper,workdir=/sysroot/var/nix-store-work,uuid=on)
/dev/vdb on /nix/var type ext2 (rw,relatime)
/dev/vdb on /var type ext2 (rw,relatime)
DICTYONOS-OK-09
/run/service/s6-linux-init-early-getty # echo ---- ptmx ----; ls -l /dev/ptmx /d
ev/pts/ptmx 2>&1; ls /dev/pts 2>&1 | head -5; echo DICTYONOS-OK-"10"
---- ptmx ----
lrwxrwxrwx    1 root     root             8 Dec 26 21:13 /dev/ptmx -> pts/ptmx
crw-rw-rw-    1 root     root        5,   2 Dec 26 21:13 /dev/pts/ptmx
ptmx
DICTYONOS-OK-10
/run/service/s6-linux-init-early-getty # echo ---- net ----; ip -o addr 2>/dev/n
ull | head -4; cat /etc/resolv.conf 2>/dev/null; netstat -ltn 2>/dev/null | grep
 :22; echo DICTYONOS-OK-"11"
---- net ----
1: lo    inet 127.0.0.1/8 scope host lo
1: lo    inet6 ::1/128 scope host
2: eth0    inet 10.0.2.15/24 brd 10.0.2.255 scope global eth0
nameserver 10.0.2.3
DICTYONOS-OK-11
/run/service/s6-linux-init-early-getty # echo ---- LIX ----; nix --version; echo
 DICTYONOS-OK-"12"
---- LIX ----
nix (Lix, like Nix) 2.94.2
System type: x86_64-linux
Additional system types: i686-linux, x86_64-v1-linux, x86_64-v2-linux, x86_64-v3-linux
Features: gc, signed-caches
System configuration file: /etc/nix/nix.conf
User configuration files: /root/.config/nix/nix.conf:/etc/xdg/nix/nix.conf
Store directory: /nix/store
State directory: /nix/var/nix
Data directory: /nix/store/23i45j5xlngp9hwwj0l9y4x9rq5j6i6r-lix-2.94.2/share
DICTYONOS-OK-12
/run/service/s6-linux-init-early-getty # nix eval --expr '1 + 1'; echo DICTYONOS
-OK-"13"
2
DICTYONOS-OK-13
/run/service/s6-linux-init-early-getty # echo ---- store write ----; echo built-
in-the-guest > /tmp/dictyonos-store-write.txt; nix store add-file /tmp/dictyonos
-store-write.txt; echo add-file-exit=$?; sync -f /var; echo DICTYONOS-OK-"14"
---- store write ----
/nix/store/caardw9r23xgi40d2ymsbjr9mncb2lm1-dictyonos-store-write.txt
add-file-exit=0
DICTYONOS-OK-14
/run/service/s6-linux-init-early-getty #
echo ---- build ----; nix build --no-li
nk --print-out-paths --expr "derivation { name = ''dictyonos-build-test''; syste
m = ''x86_64-linux''; builder = ''/bin/sh''; args = [ ''-c'' ''echo built-in-the
-guest > \$out'' ]; }"; echo build-exit=$?; sync -f /var; echo DICTYONOS-OK-"15"
---- build ----
warning: error: unable to download 'https://cache.nixos.org/nix-cache-info': Resolving timed out after 5045 milliseconds (curl error code=28); retrying in 525ms ms (attempt 1/5)
/nix/store/kfvsv78kfdskj96m3bm50v0dhnrbhkgh-dictyonos-build-test
build-exit=0
DICTYONOS-OK-15
/run/service/s6-linux-init-early-getty #
echo ---- built content ----; ls -ld /n
ix/store/*-dictyonos-build-test /nix/store/*-dictyonos-store-write.txt; cat /nix
/store/*-dictyonos-build-test; cat /nix/store/*-dictyonos-store-write.txt; echo
DICTYONOS-OK-"16"
---- built content ----
-r--r--r--    1 root     root            19 Dec 31  1969 /nix/store/caardw9r23xgi40d2ymsbjr9mncb2lm1-dictyonos-store-write.txt
-r--r--r--    1 root     root            19 Dec 31  1969 /nix/store/kfvsv78kfdskj96m3bm50v0dhnrbhkgh-dictyonos-build-test
built-in-the-guest
built-in-the-guest
DICTYONOS-OK-16
/run/service/s6-linux-init-early-getty # echo ---- generations ----; mkdir -p /n
ix/store/dictyonos-generation-2; cp -a /run/current-system/. /nix/store/dictyono
s-generation-2/; echo copy-exit=$?; dictyonos-switch /nix/store/dictyonos-genera
tion-2; echo switch-exit=$?; echo nextboot=$(readlink /nix/var/nix/profiles/next
boot); echo prevboot=$(readlink /nix/var/nix/profiles/prevboot); sync -f /var; e
cho DICTYONOS-OK-"17"
---- generations ----
copy-exit=0
next boot: /nix/store/dictyonos-generation-2
go back : boot with dictyonos.rollback=1 (/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version)
switch-exit=0
nextboot=/nix/store/dictyonos-generation-2
prevboot=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
DICTYONOS-OK-17
/run/service/s6-linux-init-early-getty # echo ---- persist2 ----; echo late > /v
ar/persist-late; sleep 35; cat /var/persist-late; ls -l /var/persist-late /var/p
ersist-early; tail -3 /var/log/state-sync/current; echo DICTYONOS-OK-"18"
---- persist2 ----
late
-rw-r--r--    1 root     root             6 Dec 26 21:14 /var/persist-early
-rw-r--r--    1 root     root             5 Dec 26 21:14 /var/persist-late
@400000006b3090ab26a4273d state-sync: committing /var
@400000006b3090c92825b572 state-sync: committing /var
@400000006b3090e729f5eba2 state-sync: committing /var
DICTYONOS-OK-18
/run/service/s6-linux-init-early-getty # echo DICTYONOS-DONE; echo DICTYONOS-OK-
"19"
DICTYONOS-DONE
DICTYONOS-OK-19
/run/service/s6-linux-init-early-getty # poweroff -f
```

## The ssh check, from the host

The launcher does not take the console's word for anything: it opens a real ssh
connection through the forwarded port, runs a command through it, and reads the
result back. The same check runs again on the second boot.

```text
==> waiting for sshd on 127.0.0.1:2241
==> ssh handshake succeeded; running a remote command
Warning: Permanently added '[127.0.0.1]:2241' (ED25519) to the list of known hosts.
Linux dictyonos 5.13.0 #1 SMP Thu Jan  1 00:00:00 UTC 1970 x86_64 GNU/Linux
s6-svscan
SSH-REMOTE-OK

==> waiting for sshd on 127.0.0.1:2241
==> ssh handshake succeeded; running a remote command
Warning: Permanently added '[127.0.0.1]:2241' (ED25519) to the list of known hosts.
Linux dictyonos 5.13.0 #1 SMP Thu Jan  1 00:00:00 UTC 1970 x86_64 GNU/Linux
s6-svscan
SSH-REMOTE-OK
```

## Boot 2, from the serial console, on the same state disk

The first machine powers itself off, and the launcher starts QEMU again with the
very same `state.ext2`. Between the two boots the disk is not mounted on the host
at all: it is only read with debugfs, so nothing but the guest can have written
to it. The transcript again begins at `[dictyonos-init]`; `...` marks the dropped
bootloader/kernel preamble.

```text
...
[dictyonos-init] kernel cmdline: /nix/store/yw7z4xcmmaz1xpvgdb4k6zkjg43p37ri-asterinas-kernel-0.19.0/asterinas-osdk-bin.elf root=/dev/vda rw console=ttyS0 loglevel=warn earlycon panic=1 init=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version/boot/init configuration=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version dictyonos.ssh_key_type=ssh-ed25519 dictyonos.ssh_key=AAAAC3NzaC1lZDI1NTE5AAAAIBAHwpJ1qjoYJoY0OU/TwlqwiX4yiyKyIMbyDrsuNJjn
[dictyonos-init] configuration=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] root=/dev/vda
[dictyonos-init] mounted read-only system image from /dev/vda on /sysroot
[dictyonos-init] mounted writable state disk /dev/vdb on /var
[dictyonos-init] mounted a writable overlay on /nix/store (upper layer under /var)
[dictyonos-init] boot state: booted-generation=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version boot-attempts=0
[dictyonos-init] boot state: nextboot=/nix/store/dictyonos-generation-2 prevboot=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] boot-attempts: booting unconfirmed /nix/store/dictyonos-generation-2 (attempt 1)
[dictyonos-init] handing off to /nix/store/dictyonos-generation-2/boot/init (from nextboot)
24 blocks
  s6-linux-init version 1.1.2.0
s6-linux-init: warning: unable to ioctl KDSIGACCEPT on tty0 (kbrequest will not be handled): Inappropriate ioctl for device
s6-linux-init: warning: unable to trap ctrl-alt-del: Invalid argument
/run/service/s6-linux-init-early-getty #
s6-rc: info: service s6rc-fdholder: starting
s6-rc: info: service s6rc-oneshot-runner: starting
s6-rc: info: service s6rc-oneshot-runner successfully started
s6-rc: info: service set-hostname: starting
s6-rc: info: service net-dhcp: starting
s6-rc: info: service mounts.tmp: starting
s6-rc: info: service mounts.dev.shm: starting
s6-rc: info: service mounts.dev.pts: starting
s6-rc: info: service hwclock: starting
kernel.hostname = dictyonos
s6-rc: info: service set-hostname successfully started
net-dhcp: done
s6-rc: info: service net-dhcp successfully started
s6-rc: info: service s6rc-fdholder successfully started
hwclock: Cannot access the Hardware Clock via any known method.
hwclock: Use the --verbose option to see the details of our search for an access method.
s6-rc: info: service state-sync-log: starting
s6-rc: info: service ssh-log: starting
s6-rc: info: service lix-daemon-log: starting
s6-rc: info: service hwclock successfully started
s6-rc: info: service mounts.tmp successfully started
s6-rc: info: service mounts.dev.shm successfully started
s6-rc: info: service mounts.dev.pts successfully started
s6-rc: info: service state-sync-log successfully started
s6-rc: info: service state-sync: starting
s6-rc: info: service lix-daemon-log successfully started
s6-rc: info: service lix-daemon: starting
s6-rc: info: service ssh-log successfully started
s6-rc: info: service ssh: starting
s6-rc: info: service state-sync successfully started
s6-rc: info: service ssh successfully started
s6-rc: info: service lix-daemon successfully started
s6-rc: info: service boot-confirm: starting
boot-confirm: confirmed /nix/store/dictyonos-generation-2; boot-attempts reset to 0
s6-rc: info: service boot-confirm successfully started
/run/service/s6-linux-init-early-getty # echo ==== DICTYONOS ACCEPTANCE boot 2,
same state disk ====; echo DICTYONOS-OK-"01"
==== DICTYONOS ACCEPTANCE boot 2, same state disk ====
DICTYONOS-OK-01
/run/service/s6-linux-init-early-getty # echo ---- persistence ----; cat /var/pe
rsist-early; cat /var/persist-late; ls -l /var/persist-early /var/persist-late;
echo DICTYONOS-OK-"02"
---- persistence ----
early
late
-rw-r--r--    1 root     root             6 Dec 26 21:14 /var/persist-early
-rw-r--r--    1 root     root             5 Dec 26 21:14 /var/persist-late
DICTYONOS-OK-02
/run/service/s6-linux-init-early-getty #
echo ---- host key ----; dropbearkey -y
 -f /var/lib/dropbear/dropbear_ed25519_host_key | tail -2; echo DICTYONOS-OK-"03
"
---- host key ----
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDFsfpNRGuq7N2HTaKwpFdzmwdqB/+vTT2309EPnIfNH root@dictyonos
Fingerprint: SHA256:ONskADCsOWfJsXrNLn3LgaKvE8d4Wn0fSIwHE8K3J34
DICTYONOS-OK-03
/run/service/s6-linux-init-early-getty # echo ---- state-sync log ----; tail -3
/var/log/state-sync/current; echo DICTYONOS-OK-"04"
---- state-sync log ----
@400000006b30911f02dd6af0 state-sync: committing /var
DICTYONOS-OK-04
/run/service/s6-linux-init-early-getty # echo ---- store persistence ----; ls -l
d /nix/store/*-dictyonos-build-test /nix/store/*-dictyonos-store-write.txt; cat
/nix/store/*-dictyonos-build-test; cat /nix/store/*-dictyonos-store-write.txt; e
cho DICTYONOS-OK-"05"
---- store persistence ----
-r--r--r--    1 root     root            19 Dec 31  1969 /nix/store/caardw9r23xgi40d2ymsbjr9mncb2lm1-dictyonos-store-write.txt
-r--r--r--    1 root     root            19 Dec 31  1969 /nix/store/kfvsv78kfdskj96m3bm50v0dhnrbhkgh-dictyonos-build-test
built-in-the-guest
built-in-the-guest
DICTYONOS-OK-05
/run/service/s6-linux-init-early-getty # echo ---- generation ----; echo nextboo
t=$(readlink /nix/var/nix/profiles/nextboot); echo prevboot=$(readlink /nix/var/
nix/profiles/prevboot); ls -ld /nix/store/dictyonos-generation-2/boot/init; echo
 DICTYONOS-OK-"06"
---- generation ----
nextboot=/nix/store/dictyonos-generation-2
prevboot=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
lrwxrwxrwx    1 1000     100             80 Dec 26 21:14 /nix/store/dictyonos-generation-2/boot/init -> /nix/store/m5j4gp00czqmg4qfg3msbz1j095jav75-six-s6-linux-init-unstable/boot/init
DICTYONOS-OK-06
/run/service/s6-linux-init-early-getty # set -- /nix/store/*-dictyonos-build-tes
t; if [ "$(cat /var/persist-early 2>/dev/null)" = early ] && [ "$(cat /var/persi
st-late 2>/dev/null)" = late ] && [ -e "$1" ]; then echo REBOOT-PERSISTENCE-"OK"
; else echo REBOOT-PERSISTENCE-"FAILED"; fi; echo DICTYONOS-OK-"07"
REBOOT-PERSISTENCE-OK
DICTYONOS-OK-07
/run/service/s6-linux-init-early-getty # echo DICTYONOS-DONE; echo DICTYONOS-OK-
"08"
DICTYONOS-DONE
DICTYONOS-OK-08
/run/service/s6-linux-init-early-getty # poweroff -f
```

## Rolling back, from a separate run

Boot 2 started the generation recorded in nextboot. Going back is one word added
to the kernel command line the configuration carries: `dictyonos.rollback=1`.
This is a **separate command run** (run 2 in the table at the top,
`AUTO=1 ROLLBACK=1 SSH_PORT=2243 ...`), not a third boot inside the two-boot
acceptance: it reuses `/tmp/accept-final3/direct/.dictyonos-vm/state.ext2` that
runs 1 and 2 left behind and starts QEMU once with `dictyonos.rollback=1`
appended to the kernel command line. Same launcher, same state disk, and the
initramfs says which side of the profile pair it took; the `boot-confirm` oneshot
then records that generation as the one that booted.

```text
...
[dictyonos-init] kernel cmdline: /nix/store/yw7z4xcmmaz1xpvgdb4k6zkjg43p37ri-asterinas-kernel-0.19.0/asterinas-osdk-bin.elf root=/dev/vda rw console=ttyS0 loglevel=warn earlycon panic=1 init=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version/boot/init configuration=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version dictyonos.ssh_key_type=ssh-ed25519 dictyonos.ssh_key=AAAAC3NzaC1lZDI1NTE5AAAAIBAHwpJ1qjoYJoY0OU/TwlqwiX4yiyKyIMbyDrsuNJjn dictyonos.rollback=1
[dictyonos-init] configuration=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] root=/dev/vda
[dictyonos-init] mounted read-only system image from /dev/vda on /sysroot
[dictyonos-init] mounted writable state disk /dev/vdb on /var
[dictyonos-init] mounted a writable overlay on /nix/store (upper layer under /var)
[dictyonos-init] boot state: booted-generation=/nix/store/dictyonos-generation-2 boot-attempts=0
[dictyonos-init] boot state: nextboot=/nix/store/dictyonos-generation-2 prevboot=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] dictyonos.rollback=1: prevboot before nextboot
[dictyonos-init] handing off to /nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version/boot/init (from prevboot)
24 blocks
  s6-linux-init version 1.1.2.0
s6-linux-init: warning: unable to ioctl KDSIGACCEPT on tty0 (kbrequest will not be handled): Inappropriate ioctl for device
s6-linux-init: warning: unable to trap ctrl-alt-del: Invalid argument
/run/service/s6-linux-init-early-getty #
s6-rc: info: service s6rc-fdholder: starting
s6-rc: info: service s6rc-oneshot-runner: starting
s6-rc: info: service s6rc-oneshot-runner successfully started
s6-rc: info: service set-hostname: starting
s6-rc: info: service net-dhcp: starting
s6-rc: info: service mounts.tmp: starting
s6-rc: info: service mounts.dev.shm: starting
s6-rc: info: service mounts.dev.pts: starting
s6-rc: info: service hwclock: starting
s6-rc: info: service s6rc-fdholder successfully started
kernel.hostname = dictyonos
s6-rc: info: service set-hostname successfully started
s6-rc: info: service state-sync-log: starting
s6-rc: info: service ssh-log: starting
s6-rc: info: service lix-daemon-log: starting
net-dhcp: done
s6-rc: info: service net-dhcp successfully started
hwclock: Cannot access the Hardware Clock via any known method.
hwclock: Use the --verbose option to see the details of our search for an access method.
s6-rc: info: service hwclock successfully started
s6-rc: info: service mounts.dev.shm successfully started
s6-rc: info: service mounts.tmp successfully started
s6-rc: info: service mounts.dev.pts successfully started
s6-rc: info: service state-sync-log successfully started
s6-rc: info: service state-sync: starting
s6-rc: info: service ssh-log successfully started
s6-rc: info: service ssh: starting
s6-rc: info: service lix-daemon-log successfully started
s6-rc: info: service lix-daemon: starting
s6-rc: info: service state-sync successfully started
s6-rc: info: service lix-daemon successfully started
s6-rc: info: service ssh successfully started
s6-rc: info: service boot-confirm: starting
boot-confirm: confirmed /nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version; boot-attempts reset to 0
s6-rc: info: service boot-confirm successfully started
/run/service/s6-linux-init-early-getty # echo ==== DICTYONOS ACCEPTANCE rollback
 boot, dictyonos.rollback=1 ====; echo DICTYONOS-OK-"01"
==== DICTYONOS ACCEPTANCE rollback boot, dictyonos.rollback=1 ====
DICTYONOS-OK-01
/run/service/s6-linux-init-early-getty # uname -a; echo DICTYONOS-OK-"02"
Linux dictyonos 5.13.0 #1 SMP Thu Jan  1 00:00:00 UTC 1970 x86_64 GNU/Linux
DICTYONOS-OK-02
/run/service/s6-linux-init-early-getty #
echo ---- generation ----; echo nextboo
t=$(readlink /nix/var/nix/profiles/nextboot); echo prevboot=$(readlink /nix/var/
nix/profiles/prevboot); echo current=$(readlink /run/current-system); echo DICTY
ONOS-OK-"03"
---- generation ----
nextboot=/nix/store/dictyonos-generation-2
prevboot=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
current=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
DICTYONOS-OK-03
/run/service/s6-linux-init-early-getty # echo DICTYONOS-DONE; echo DICTYONOS-OK-
"04"
DICTYONOS-DONE
DICTYONOS-OK-04
/run/service/s6-linux-init-early-getty # poweroff -f
```

nextboot still named `/nix/store/dictyonos-generation-2` at that point, so the
machine deliberately did not start it: prevboot is the configuration the switch
kept when it recorded the newer one. `dictyonos.rollback=1` takes priority over
the automatic boot guard and does not consult `boot-attempts`. In image mode the
same flag is carried by Limine's second menu entry instead of the host command
line; see the image section below.

The host reports:

```text
==> waiting for sshd on 127.0.0.1:2243
==> ssh handshake succeeded; running a remote command
Warning: Permanently added '[127.0.0.1]:2243' (ED25519) to the list of known hosts.
Linux dictyonos 5.13.0 #1 SMP Thu Jan  1 00:00:00 UTC 1970 x86_64 GNU/Linux
s6-svscan
SSH-REMOTE-OK
==> rollback: the guest powered the machine off; QEMU exited by itself with 33 (isa-debug-exit 0x10, no timeout)
==> rollback: the initramfs chose prevboot, the generation the last switch kept
==> acceptance passed

==> boot-1 transcript: /tmp/accept-final3/direct/serial-rollback.log
==> host-side evidence: /tmp/accept-final3/direct/serial-rollback.host.log
```

## The state disk, and how each boot ended, from the host

debugfs reads the files out of it without mounting it, and the host key dropbear
presented to the ssh client is compared across the two boots. e2fsck runs with
-n, so it only looks: it reports the extended attributes Asterinas wrote for the
overlay's upper layer as damaged. See the last note. The isa-debug-exit lines are
the launcher's verdict on how QEMU ended: by itself, with status 33, because the
guest asked it to.

```text
==> waiting for sshd on 127.0.0.1:2241
==> ssh handshake succeeded; running a remote command
Warning: Permanently added '[127.0.0.1]:2241' (ED25519) to the list of known hosts.
Linux dictyonos 5.13.0 #1 SMP Thu Jan  1 00:00:00 UTC 1970 x86_64 GNU/Linux
s6-svscan
SSH-REMOTE-OK
==> boot 1: the guest powered the machine off; QEMU exited by itself with 33 (isa-debug-exit 0x10, no timeout)

== boot1: e2fsck -fn state.ext2 ==
e2fsck 1.47.0 (5-Feb-2023)
Pass 1: Checking inodes, blocks, and sizes
Extended attribute in inode 18 has a hash (0) which is invalid
Clear? no

Inode 18, i_blocks is 8, should be 16.  Fix? no

Pass 2: Checking directory structure
Pass 3: Checking directory connectivity
Pass 4: Checking reference counts
Pass 5: Checking group summary information

state.ext2: ********** WARNING: Filesystem still has errors **********

state.ext2: 200/32768 files (2.0% non-contiguous), 4414/131072 blocks
e2fsck exit status: 4
== /persist-early ==
early
== /persist-late ==
late
== /log/state-sync/current ==
@400000006b3090ab26a4273d state-sync: committing /var
@400000006b3090c92825b572 state-sync: committing /var
@400000006b3090e729f5eba2 state-sync: committing /var
== /lib/dropbear ==
     39   40700 (2)      0      0    4096 27-Dec-2026 12:13 .
     22   40755 (2)      0      0    4096 27-Dec-2026 12:13 ..
     43  100600 (1)      0      0      83 27-Dec-2026 12:13 dropbear_ed25519_host_key

==> waiting for sshd on 127.0.0.1:2241
==> ssh handshake succeeded; running a remote command
Warning: Permanently added '[127.0.0.1]:2241' (ED25519) to the list of known hosts.
Linux dictyonos 5.13.0 #1 SMP Thu Jan  1 00:00:00 UTC 1970 x86_64 GNU/Linux
s6-svscan
SSH-REMOTE-OK
==> boot 2: the guest powered the machine off; QEMU exited by itself with 33 (isa-debug-exit 0x10, no timeout)

== boot2: e2fsck -fn state.ext2 ==
e2fsck 1.47.0 (5-Feb-2023)
Pass 1: Checking inodes, blocks, and sizes
Extended attribute in inode 18 has a hash (0) which is invalid
Clear? no

Inode 18, i_blocks is 8, should be 16.  Fix? no

Pass 2: Checking directory structure
Pass 3: Checking directory connectivity
Pass 4: Checking reference counts
Pass 5: Checking group summary information

state.ext2: ********** WARNING: Filesystem still has errors **********

state.ext2: 203/32768 files (2.0% non-contiguous), 4417/131072 blocks
e2fsck exit status: 4
== /persist-early ==
early
== /persist-late ==
late
== /log/state-sync/current ==
@400000006b30911f02dd6af0 state-sync: committing /var
== /lib/dropbear ==
     39   40700 (2)      0      0    4096 27-Dec-2026 12:13 .
     22   40755 (2)      0      0    4096 27-Dec-2026 12:13 ..
     43  100600 (1)      0      0      83 27-Dec-2026 12:13 dropbear_ed25519_host_key

== dropbear host key, as a client sees it ==
both boots presented the same key:
[127.0.0.1]:2241 ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDFsfpNRGuq7N2HTaKwpFdzmwdqB/+vTT2309EPnIfNH

== after boot 2, read from the state disk ==
persist-early: 'early'
persist-late:  'late'
host key:      byte-identical to boot 1
==> generations: boot 2 started the configuration recorded on the state disk, not the one on the command line
==> REBOOT-PERSISTENCE-OK
==> acceptance passed
==> boot-1 transcript: /tmp/accept-final3/direct/serial.log
==> boot-2 transcript: /tmp/accept-final3/direct/serial-boot2.log
==> host-side evidence: /tmp/accept-final3/direct/serial.host.log
```

After the runs, debugfs reads of the four state disks
(`/tmp/accept-final3/state-inspection.log`) show the settled state:

* direct (after the rollback run): `booted-generation` and `boot-candidate` name
  the original configuration, `boot-attempts` is 0, `boot-attempts-for` is absent
  (removed when the count was reset), `nextboot` is `/nix/store/dictyonos-generation-2`
  and `prevboot` is the original configuration;
* image: the same;
* guard-direct and guard-image (after the automatic rollback boot): `nextboot`
  and `prevboot` both point at the original confirmed configuration,
  `booted-generation` and `boot-candidate` name it, `boot-attempts` is 0 and
  `boot-attempts-for` is absent.

At rest the directory therefore holds three files: `booted-generation`,
`boot-attempts` (0) and `boot-candidate`; `boot-attempts-for` is transient
(stage1 writes it only while an unconfirmed candidate is being tried, and
removes it when the count is cleared), so it is absent from all four settled
disks.

The same debugfs reads cover `/root/.ssh/authorized_keys` on all four state
disks: each is mode 0600 and holds the single launcher-managed entry
`ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAA... dictyonos-managed` (the throwaway
public key `sshRun` installed from the kernel command line in direct mode, or
that `run-vm.sh` seeded with debugfs before boot in image mode). The trailing
`dictyonos-managed` comment is the tag the launcher and `sshRun` use to replace
only launcher-managed entries on later runs (older `dictyonos` tags are also
recognized); any operator-added key is left alone. The full lines and modes
are in `/tmp/accept-final3/state-inspection.log`.

## Boot from the self-bootable disk image (Limine + multiboot2)

`AUTO=1 EPHEMERAL=1 nix run .#boot-image` runs the same two-boot acceptance with
QEMU in image mode: there is no `-kernel`, `-initrd` or `-append`. The whole disk
image is attached read-only as `/dev/vda`; SeaBIOS boots it, Limine 12.5.2 reads
`limine.conf` from the FAT boot partition and loads the multiboot2 kernel copy and
the initramfs. The image is built by `packages.bootImage` (`boot-image.nix`);
this run used
`/nix/store/6gqy9mxfwpv8jg2dzd6igvbig86lz1fz-dictyonos-bootable-image-1/dictyonos-bootable.img`.

Boot 1, from the image, on the serial console (the Limine preamble is quoted;
everything from `[dictyonos-init]` to `poweroff -f` is included, including the
s6-rc and `boot-confirm` lines):

```text
Booting from Hard Disk...
Limine 12.5.2 (x86-64, BIOS)
                         dictyonos (nextboot)
                         dictyonos (prevboot, rollback)
ARROWS Select    ENTER Boot
Booting automatically in 5...Booting automatically in 4...Booting automatically in 3...Booting automatically in 2...Booting automatically in 1...multiboot2: Loading executable `boot():/boot/kernel.elf`...
multiboot2: Loading module `boot():/boot/initrd`...
WARN: IOMMU initialization error: NoIommu
...
[dictyonos-init] kernel cmdline: root=/dev/vda2 rw console=ttyS0 loglevel=warn earlycon panic=1 init=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version/boot/init configuration=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] configuration=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] root=/dev/vda2
[dictyonos-init] mounted read-only system image from /dev/vda2 on /sysroot
[dictyonos-init] mounted writable state disk /dev/vdb on /var
[dictyonos-init] seeded nextboot from the system image: /nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] mounted a writable overlay on /nix/store (upper layer under /var)
[dictyonos-init] boot state: booted-generation=none boot-attempts=0
[dictyonos-init] boot state: nextboot=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version prevboot=none
[dictyonos-init] boot-attempts: booting unconfirmed /nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version (attempt 1)
[dictyonos-init] handing off to /nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version/boot/init (from nextboot)
24 blocks
  s6-linux-init version 1.1.2.0
s6-linux-init: warning: unable to ioctl KDSIGACCEPT on tty0 (kbrequest will not be handled): Inappropriate ioctl for device
s6-linux-init: warning: unable to trap ctrl-alt-del: Invalid argument
/run/service/s6-linux-init-early-getty #
s6-rc: info: service s6rc-fdholder: starting
s6-rc: info: service s6rc-oneshot-runner: starting
s6-rc: info: service s6rc-oneshot-runner successfully started
s6-rc: info: service set-hostname: starting
s6-rc: info: service net-dhcp: starting
s6-rc: info: service mounts.tmp: starting
s6-rc: info: service mounts.dev.shm: starting
s6-rc: info: service mounts.dev.pts: starting
s6-rc: info: service hwclock: starting
s6-rc: info: service s6rc-fdholder successfully started
kernel.hostname = dictyonos
s6-rc: info: service set-hostname successfully started
s6-rc: info: service state-sync-log: starting
s6-rc: info: service ssh-log: starting
s6-rc: info: service lix-daemon-log: starting
net-dhcp: done
s6-rc: info: service net-dhcp successfully started
s6-rc: info: service mounts.tmp successfully started
s6-rc: info: service mounts.dev.shm successfully started
hwclock: Cannot access the Hardware Clock via any known method.
hwclock: Use the --verbose option to see the details of our search for an access method.
s6-rc: info: service hwclock successfully started
s6-rc: info: service mounts.dev.pts successfully started
s6-rc: info: service state-sync-log successfully started
s6-rc: info: service state-sync: starting
s6-rc: info: service lix-daemon-log successfully started
s6-rc: info: service lix-daemon: starting
s6-rc: info: service ssh-log successfully started
s6-rc: info: service ssh: starting
s6-rc: info: service state-sync successfully started
s6-rc: info: service lix-daemon successfully started
s6-rc: info: service ssh successfully started
s6-rc: info: service boot-confirm: starting
boot-confirm: confirmed /nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version; boot-attempts reset to 0
s6-rc: info: service boot-confirm successfully started
/run/service/s6-linux-init-early-getty # echo ==== DICTYONOS ACCEPTANCE boot 1 =
===; echo DICTYONOS-OK-"01"
==== DICTYONOS ACCEPTANCE boot 1 ====
DICTYONOS-OK-01
/run/service/s6-linux-init-early-getty # uname -a; echo DICTYONOS-OK-"02"
Linux dictyonos 5.13.0 #1 SMP Thu Jan  1 00:00:00 UTC 1970 x86_64 GNU/Linux
DICTYONOS-OK-02
/run/service/s6-linux-init-early-getty # cat /proc/version 2>/dev/null; cat /pro
c/1/comm 2>/dev/null; echo DICTYONOS-OK-"03"
Linux version 5.13.0 (dictyonos@builder) (rustc 1.102.0-nightly) #1 SMP Thu Jan  1 00:00:00 UTC 1970
s6-svscan
DICTYONOS-OK-03
/run/service/s6-linux-init-early-getty # echo ---- PID 1 ----; readlink /proc/1/
exe; ps aux 2>/dev/null; echo DICTYONOS-OK-"04"
---- PID 1 ----
/nix/store/fqbzpslyx0mfwmiwpn7vbdar39g756dx-s6-2.12.0.4/bin/s6-svscan
PID   USER     TIME  COMMAND
    1 root      0:00 /nix/store/fqbzpslyx0mfwmiwpn7vbdar39g756dx-s6-2.12.0.4/bi
   44 root      0:00 s6-supervise s6-svscan-log
   45 root      0:00 /nix/store/fqbzpslyx0mfwmiwpn7vbdar39g756dx-s6-2.12.0.4/bi
   46 root      0:00 s6-supervise s6-linux-init-runleveld
   47 root      0:00 s6-supervise s6-linux-init-shutdownd
   48 root      0:00 s6-supervise s6-linux-init-early-getty
   49 root      0:00 /nix/store/fqbzpslyx0mfwmiwpn7vbdar39g756dx-s6-2.12.0.4/bi
   50 root      0:00 /nix/store/v9835pqvwavkylzv7a5jlvq2m0jd4ddz-busybox-1.36.1
   51 root      0:00 /nix/store/js0jfqxgrlb7bwk8lr1qa4h3cb4cd0fm-s6-linux-init-
   66 root      0:00 s6-supervise lix-daemon
   67 root      0:00 s6-supervise lix-daemon-log
   68 root      0:00 s6-supervise s6rc-fdholder
   69 root      0:00 s6-supervise s6rc-oneshot-runner
   70 root      0:00 s6-supervise ssh
   71 root      0:00 s6-supervise ssh-log
   72 root      0:00 s6-supervise state-sync
   73 root      0:00 s6-supervise state-sync-log
   80 root      0:00 /nix/store/fqbzpslyx0mfwmiwpn7vbdar39g756dx-s6-2.12.0.4/bi
   81 root      0:00 /nix/store/fqbzpslyx0mfwmiwpn7vbdar39g756dx-s6-2.12.0.4/bi
  123 root      0:00 /nix/store/fqbzpslyx0mfwmiwpn7vbdar39g756dx-s6-2.12.0.4/bi
  125 root      0:00 /nix/store/fqbzpslyx0mfwmiwpn7vbdar39g756dx-s6-2.12.0.4/bi
  126 root      0:00 /nix/store/fqbzpslyx0mfwmiwpn7vbdar39g756dx-s6-2.12.0.4/bi
  135 root      0:00 {yqqw32lw56s9plm} /nix/store/v9835pqvwavkylzv7a5jlvq2m0jd4
  136 root      0:04 /nix/store/23i45j5xlngp9hwwj0l9y4x9rq5j6i6r-lix-2.94.2/bin
  137 root      0:00 /nix/store/50gf8bygvm8cv7gw73w6w5injdrcpzhk-dropbear-2022.
  216 root      0:00 /nix/store/v9835pqvwavkylzv7a5jlvq2m0jd4ddz-busybox-1.36.1
  221 root      0:00 ps aux
DICTYONOS-OK-04
/run/service/s6-linux-init-early-getty # echo ---- s6 ----; if [ -d /run/s6-rc ]
; then echo activation-completed; else echo activation-FAILED; fi; ls /run/servi
ce; echo DICTYONOS-OK-"05"
---- s6 ----
activation-completed
lix-daemon                 s6rc-fdholder
lix-daemon-log             s6rc-oneshot-runner
s6-linux-init-early-getty  ssh
s6-linux-init-runleveld    ssh-log
s6-linux-init-shutdownd    state-sync
s6-svscan-log              state-sync-log
DICTYONOS-OK-05
/run/service/s6-linux-init-early-getty # echo ---- svstat ----; for s in ssh ssh
-log lix-daemon lix-daemon-log state-sync s6rc-oneshot-runner; do s6-svstat /run
/service/$s; done 2>&1; echo DICTYONOS-OK-"06"
---- svstat ----
up (pid 137) 47 seconds
up (pid 126) 47 seconds
up (pid 136) 47 seconds
up (pid 125) 47 seconds
up (pid 135) 47 seconds
up (pid 81) 48 seconds, ready 48 seconds
DICTYONOS-OK-06
/run/service/s6-linux-init-early-getty # echo ---- svclogs ----; echo '== ssh';
tail -25 /var/log/ssh/current 2>&1; echo '== lix-daemon'; tail -8 /var/log/lix-d
aemon/current 2>&1; echo '== state-sync'; tail -8 /var/log/state-sync/current 2>
&1; echo DICTYONOS-OK-"07"
---- svclogs ----
== ssh
@400000006b309168206681a4 dropbear: listening on 10.0.2.15:22
@400000006b30916823ffecd0 [137] Dec 26 21:17:07 Not backgrounding
@400000006b3091682c7b6c63 [176] Dec 26 21:17:07 Child connection from 10.0.2.2:56212
@400000006b3091682cdb10d4 [176] Dec 26 21:17:07 Exit before auth from <10.0.2.2:56212>: Error reading: Connection reset by peer
@400000006b30916a20a3603f [202] Dec 26 21:17:09 Child connection from 127.0.0.1:32768
@400000006b30916a20cadd3a [202] Dec 26 21:17:09 Exit before auth from <127.0.0.1:32768>: Exited normally
@400000006b30916c30351651 [207] Dec 26 21:17:11 Child connection from 10.0.2.2:47984
@400000006b30916c35bbd579 [207] Dec 26 21:17:11 Pubkey auth succeeded for 'root' with ssh-ed25519 key SHA256:m/gUuTzImwxt0jlYcyrO1DJTejQhIIajSe4nNZ6asGU from 10.0.2.2:47984
@400000006b30916c3667626f [207] Dec 26 21:17:11 Exit (root) from <10.0.2.2:47984>: Disconnect received
@400000006b30916c380ea6c8 [209] Dec 26 21:17:11 Child connection from 10.0.2.2:47998
@400000006b30916d01e10065 [209] Dec 26 21:17:12 Pubkey auth succeeded for 'root' with ssh-ed25519 key SHA256:m/gUuTzImwxt0jlYcyrO1DJTejQhIIajSe4nNZ6asGU from 10.0.2.2:47998
@400000006b30916d0372e093 [209] Dec 26 21:17:12 Exit (root) from <10.0.2.2:47998>: Disconnect received
@400000006b30916d03c498ce [213] Dec 26 21:17:12 Child connection from 10.0.2.2:48006
@400000006b30916d04479520 [213] Dec 26 21:17:12 Exit before auth from <10.0.2.2:48006>: Exited normally
@400000006b30916e06097ea6 [214] Dec 26 21:17:13 Child connection from 10.0.2.2:47974
@400000006b30916e06528ad5 [214] Dec 26 21:17:13 Exit before auth from <10.0.2.2:47974>: Error reading: Connection reset by peer
== lix-daemon
@400000006b3091692f9747d6 accepted connection from pid 181
@400000006b30916a05956804 remote pid 181 is user root (trusted)
== state-sync
@400000006b30918618836579 state-sync: committing /var
DICTYONOS-OK-07
/run/service/s6-linux-init-early-getty # echo ---- persist ----; echo early > /v
ar/persist-early; sync -f /var/persist-early; echo targeted-sync-exit=$?; cat /v
ar/persist-early; echo DICTYONOS-OK-"08"
---- persist ----
targeted-sync-exit=0
early
DICTYONOS-OK-08
/run/service/s6-linux-init-early-getty # echo ---- disks ----; mount | grep -E '
vda|vdb|nix/store|/var'; echo DICTYONOS-OK-"09"
---- disks ----
/dev/vda2 on / type ext2 (ro,relatime)
overlay on /nix/store type overlay (rw,relatime,lowerdir=/sysroot/nix/store,upperdir=/sysroot/var/nix-store-upper,workdir=/sysroot/var/nix-store-work,uuid=on)
/dev/vdb on /var type ext2 (rw,relatime)
/dev/vdb on /nix/var type ext2 (rw,relatime)
DICTYONOS-OK-09
/run/service/s6-linux-init-early-getty # echo ---- ptmx ----; ls -l /dev/ptmx /d
ev/pts/ptmx 2>&1; ls /dev/pts 2>&1 | head -5; echo DICTYONOS-OK-"10"
---- ptmx ----
lrwxrwxrwx    1 root     root             8 Dec 26 21:17 /dev/ptmx -> pts/ptmx
crw-rw-rw-    1 root     root        5,   2 Dec 26 21:17 /dev/pts/ptmx
ptmx
DICTYONOS-OK-10
/run/service/s6-linux-init-early-getty # echo ---- net ----; ip -o addr 2>/dev/n
ull | head -4; cat /etc/resolv.conf 2>/dev/null; netstat -ltn 2>/dev/null | grep
 :22; echo DICTYONOS-OK-"11"
---- net ----
1: lo    inet 127.0.0.1/8 scope host lo
1: lo    inet6 ::1/128 scope host
2: eth0    inet 10.0.2.15/24 brd 10.0.2.255 scope global eth0
nameserver 10.0.2.3
DICTYONOS-OK-11
/run/service/s6-linux-init-early-getty # echo ---- LIX ----; nix --version; echo
 DICTYONOS-OK-"12"
---- LIX ----
nix (Lix, like Nix) 2.94.2
System type: x86_64-linux
Additional system types: i686-linux, x86_64-v1-linux, x86_64-v2-linux, x86_64-v3-linux
Features: gc, signed-caches
System configuration file: /etc/nix/nix.conf
User configuration files: /root/.config/nix/nix.conf:/etc/xdg/nix/nix.conf
Store directory: /nix/store
State directory: /nix/var/nix
Data directory: /nix/store/23i45j5xlngp9hwwj0l9y4x9rq5j6i6r-lix-2.94.2/share
DICTYONOS-OK-12
/run/service/s6-linux-init-early-getty #
nix eval --expr '1 + 1'; echo DICTYONOS
-OK-"13"
2
DICTYONOS-OK-13
/run/service/s6-linux-init-early-getty # echo ---- store write ----; echo built-
in-the-guest > /tmp/dictyonos-store-write.txt; nix store add-file /tmp/dictyonos
-store-write.txt; echo add-file-exit=$?; sync -f /var; echo DICTYONOS-OK-"14"
---- store write ----
/nix/store/caardw9r23xgi40d2ymsbjr9mncb2lm1-dictyonos-store-write.txt
add-file-exit=0
DICTYONOS-OK-14
/run/service/s6-linux-init-early-getty #
echo ---- build ----; nix build --no-li
nk --print-out-paths --expr "derivation { name = ''dictyonos-build-test''; syste
m = ''x86_64-linux''; builder = ''/bin/sh''; args = [ ''-c'' ''echo built-in-the
-guest > \$out'' ]; }"; echo build-exit=$?; sync -f /var; echo DICTYONOS-OK-"15"
---- build ----
warning: error: unable to download 'https://cache.nixos.org/nix-cache-info': Resolving timed out after 5062 milliseconds (curl error code=28); retrying in 390ms ms (attempt 1/5)
/nix/store/kfvsv78kfdskj96m3bm50v0dhnrbhkgh-dictyonos-build-test
build-exit=0
DICTYONOS-OK-15
/run/service/s6-linux-init-early-getty #
echo ---- built content ----; ls -ld /n
ix/store/*-dictyonos-build-test /nix/store/*-dictyonos-store-write.txt; cat /nix
/store/*-dictyonos-build-test; cat /nix/store/*-dictyonos-store-write.txt; echo
DICTYONOS-OK-"16"
---- built content ----
-r--r--r--    1 root     root            19 Dec 31  1969 /nix/store/caardw9r23xgi40d2ymsbjr9mncb2lm1-dictyonos-store-write.txt
-r--r--r--    1 root     root            19 Dec 31  1969 /nix/store/kfvsv78kfdskj96m3bm50v0dhnrbhkgh-dictyonos-build-test
built-in-the-guest
built-in-the-guest
DICTYONOS-OK-16
/run/service/s6-linux-init-early-getty # echo ---- generations ----; mkdir -p /n
ix/store/dictyonos-generation-2; cp -a /run/current-system/. /nix/store/dictyono
s-generation-2/; echo copy-exit=$?; dictyonos-switch /nix/store/dictyonos-genera
tion-2; echo switch-exit=$?; echo nextboot=$(readlink /nix/var/nix/profiles/next
boot); echo prevboot=$(readlink /nix/var/nix/profiles/prevboot); sync -f /var; e
cho DICTYONOS-OK-"17"
---- generations ----
copy-exit=0
next boot: /nix/store/dictyonos-generation-2
go back : boot with dictyonos.rollback=1 (/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version)
switch-exit=0
nextboot=/nix/store/dictyonos-generation-2
prevboot=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
DICTYONOS-OK-17
/run/service/s6-linux-init-early-getty # echo ---- persist2 ----; echo late > /v
ar/persist-late; sleep 35; cat /var/persist-late; ls -l /var/persist-late /var/p
ersist-early; tail -3 /var/log/state-sync/current; echo DICTYONOS-OK-"18"
---- persist2 ----
late
-rw-r--r--    1 root     root             6 Dec 26 21:17 /var/persist-early
-rw-r--r--    1 root     root             5 Dec 26 21:18 /var/persist-late
@400000006b30918618836579 state-sync: committing /var
@400000006b3091a41a231d49 state-sync: committing /var
@400000006b3091c21bb1089b state-sync: committing /var
DICTYONOS-OK-18
/run/service/s6-linux-init-early-getty # echo DICTYONOS-DONE; echo DICTYONOS-OK-
"19"
DICTYONOS-DONE
DICTYONOS-OK-19
/run/service/s6-linux-init-early-getty # poweroff -f
```

The guest's own mount list in the transcript shows the root mounted from partition
2 (`/dev/vda2 on / type ext2 (ro,relatime)`), while the state disk is still
`/dev/vdb`.

Boot 2 on the same state disk starts the generation recorded by `nextboot` and
ends with the guest's own `REBOOT-PERSISTENCE-OK`:

```text
Booting from Hard Disk...
Limine 12.5.2 (x86-64, BIOS)
                         dictyonos (nextboot)
                         dictyonos (prevboot, rollback)
ARROWS Select    ENTER Boot
Booting automatically in 5...Booting automatically in 4...Booting automatically in 3...Booting automatically in 2...Booting automatically in 1...multiboot2: Loading executable `boot():/boot/kernel.elf`...
multiboot2: Loading module `boot():/boot/initrd`...
WARN: IOMMU initialization error: NoIommu
...
[dictyonos-init] kernel cmdline: root=/dev/vda2 rw console=ttyS0 loglevel=warn earlycon panic=1 init=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version/boot/init configuration=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] configuration=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] root=/dev/vda2
[dictyonos-init] mounted read-only system image from /dev/vda2 on /sysroot
[dictyonos-init] mounted writable state disk /dev/vdb on /var
[dictyonos-init] mounted a writable overlay on /nix/store (upper layer under /var)
[dictyonos-init] boot state: booted-generation=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version boot-attempts=0
[dictyonos-init] boot state: nextboot=/nix/store/dictyonos-generation-2 prevboot=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] boot-attempts: booting unconfirmed /nix/store/dictyonos-generation-2 (attempt 1)
[dictyonos-init] handing off to /nix/store/dictyonos-generation-2/boot/init (from nextboot)
24 blocks
  s6-linux-init version 1.1.2.0
s6-linux-init: warning: unable to ioctl KDSIGACCEPT on tty0 (kbrequest will not be handled): Inappropriate ioctl for device
s6-linux-init: warning: unable to trap ctrl-alt-del: Invalid argument
/run/service/s6-linux-init-early-getty #
s6-rc: info: service s6rc-fdholder: starting
s6-rc: info: service s6rc-oneshot-runner: starting
s6-rc: info: service s6rc-oneshot-runner successfully started
s6-rc: info: service set-hostname: starting
s6-rc: info: service net-dhcp: starting
s6-rc: info: service mounts.tmp: starting
s6-rc: info: service mounts.dev.shm: starting
s6-rc: info: service mounts.dev.pts: starting
s6-rc: info: service hwclock: starting
s6-rc: info: service s6rc-fdholder successfully started
kernel.hostname = dictyonos
s6-rc: info: service set-hostname successfully started
s6-rc: info: service state-sync-log: starting
s6-rc: info: service ssh-log: starting
s6-rc: info: service lix-daemon-log: starting
net-dhcp: done
s6-rc: info: service net-dhcp successfully started
hwclock: Cannot access the Hardware Clock via any known method.
hwclock: Use the --verbose option to see the details of our search for an access method.
s6-rc: info: service hwclock successfully started
s6-rc: info: service mounts.dev.shm successfully started
s6-rc: info: service mounts.tmp successfully started
s6-rc: info: service mounts.dev.pts successfully started
s6-rc: info: service state-sync-log successfully started
s6-rc: info: service state-sync: starting
s6-rc: info: service ssh-log successfully started
s6-rc: info: service ssh: starting
s6-rc: info: service lix-daemon-log successfully started
s6-rc: info: service lix-daemon: starting
s6-rc: info: service state-sync successfully started
s6-rc: info: service ssh successfully started
s6-rc: info: service lix-daemon successfully started
s6-rc: info: service boot-confirm: starting
boot-confirm: confirmed /nix/store/dictyonos-generation-2; boot-attempts reset to 0
s6-rc: info: service boot-confirm successfully started
/run/service/s6-linux-init-early-getty # echo ==== DICTYONOS ACCEPTANCE boot 2,
same state disk ====; echo DICTYONOS-OK-"01"
==== DICTYONOS ACCEPTANCE boot 2, same state disk ====
DICTYONOS-OK-01
/run/service/s6-linux-init-early-getty # echo ---- persistence ----; cat /var/pe
rsist-early; cat /var/persist-late; ls -l /var/persist-early /var/persist-late;
echo DICTYONOS-OK-"02"
---- persistence ----
early
late
-rw-r--r--    1 root     root             6 Dec 26 21:17 /var/persist-early
-rw-r--r--    1 root     root             5 Dec 26 21:18 /var/persist-late
DICTYONOS-OK-02
/run/service/s6-linux-init-early-getty # echo ---- host key ----; dropbearkey -y
 -f /var/lib/dropbear/dropbear_ed25519_host_key | tail -2; echo DICTYONOS-OK-"03
"
---- host key ----
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINABsGbC5O3yZbzlNnoSApMFy782aOzs+Nf5gHJzhjXs root@dictyonos
Fingerprint: SHA256:OJU8N96bSrE4DEk4LqpfzYdf7HStdQaTRbcw+WvPtYc
DICTYONOS-OK-03
/run/service/s6-linux-init-early-getty # echo ---- state-sync log ----; tail -3
/var/log/state-sync/current; echo DICTYONOS-OK-"04"
---- state-sync log ----
@400000006b30920938ab8f2d state-sync: committing /var
DICTYONOS-OK-04
/run/service/s6-linux-init-early-getty # echo ---- store persistence ----; ls -l
d /nix/store/*-dictyonos-build-test /nix/store/*-dictyonos-store-write.txt; cat
/nix/store/*-dictyonos-build-test; cat /nix/store/*-dictyonos-store-write.txt; e
cho DICTYONOS-OK-"05"
---- store persistence ----
-r--r--r--    1 root     root            19 Dec 31  1969 /nix/store/caardw9r23xgi40d2ymsbjr9mncb2lm1-dictyonos-store-write.txt
-r--r--r--    1 root     root            19 Dec 31  1969 /nix/store/kfvsv78kfdskj96m3bm50v0dhnrbhkgh-dictyonos-build-test
built-in-the-guest
built-in-the-guest
DICTYONOS-OK-05
/run/service/s6-linux-init-early-getty # echo ---- generation ----; echo nextboo
t=$(readlink /nix/var/nix/profiles/nextboot); echo prevboot=$(readlink /nix/var/
nix/profiles/prevboot); ls -ld /nix/store/dictyonos-generation-2/boot/init; echo
 DICTYONOS-OK-"06"
---- generation ----
nextboot=/nix/store/dictyonos-generation-2
prevboot=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
lrwxrwxrwx    1 1000     100             80 Dec 26 21:18 /nix/store/dictyonos-generation-2/boot/init -> /nix/store/m5j4gp00czqmg4qfg3msbz1j095jav75-six-s6-linux-init-unstable/boot/init
DICTYONOS-OK-06
/run/service/s6-linux-init-early-getty # set -- /nix/store/*-dictyonos-build-tes
t; if [ "$(cat /var/persist-early 2>/dev/null)" = early ] && [ "$(cat /var/persi
st-late 2>/dev/null)" = late ] && [ -e "$1" ]; then echo REBOOT-PERSISTENCE-"OK"
; else echo REBOOT-PERSISTENCE-"FAILED"; fi; echo DICTYONOS-OK-"07"
REBOOT-PERSISTENCE-OK
DICTYONOS-OK-07
/run/service/s6-linux-init-early-getty # echo DICTYONOS-DONE; echo DICTYONOS-OK-
"08"
DICTYONOS-DONE
DICTYONOS-OK-08
/run/service/s6-linux-init-early-getty # poweroff -f
```

The host side passed too, including the ssh check on both boots:

```text
==> creating a 512 MiB state disk at /tmp/accept-final3/image/.dictyonos-vm/state.ext2
==> seeding the ssh public key into /tmp/accept-final3/image/.dictyonos-vm/state.ext2:/root/.ssh/authorized_keys
==> dictyonos (image boot: Limine + multiboot2, no host -kernel/-initrd/-append)
    image  : /nix/store/6gqy9mxfwpv8jg2dzd6igvbig86lz1fz-dictyonos-bootable-image-1/dictyonos-bootable.img (read-only vda; FAT boot p1 + ext2 root p2)
    state  : /tmp/accept-final3/image/.dictyonos-vm/state.ext2 (writable vdb)
    net    : 1
    ssh    : ssh -i /tmp/accept-final3/image/.dictyonos-vm/id_ed25519 -p 2242 root@127.0.0.1
    poweroff: isa-debug-exit on port 0xf4; the guest stops the machine itself
    cmdline: (from the image's limine.conf; root=/dev/vda2)
...
==> boot 1: the guest powered the machine off; QEMU exited by itself with 33 (isa-debug-exit 0x10, no timeout)
...
==> boot 2: the guest powered the machine off; QEMU exited by itself with 33 (isa-debug-exit 0x10, no timeout)
==> generations: boot 2 started the configuration recorded on the state disk, not the one on the command line
==> REBOOT-PERSISTENCE-OK
==> acceptance passed
==> boot-1 transcript: /tmp/accept-final3/image/serial.log
==> boot-2 transcript: /tmp/accept-final3/image/serial-boot2.log
==> host-side evidence: /tmp/accept-final3/image/serial.host.log
```

The client-visible host key is the same on both boots, and the key file read
back from the state disk is byte-identical:

```text
== dropbear host key, as a client sees it ==
both boots presented the same key:
[127.0.0.1]:2242 ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINABsGbC5O3yZbzlNnoSApMFy782aOzs+Nf5gHJzhjXs
== after boot 2, read from the state disk ==
persist-early: 'early'
persist-late:  'late'
host key:      byte-identical to boot 1
==> generations: boot 2 started the configuration recorded on the state disk, not the one on the command line
```

Because the image's command line is baked into `limine.conf`, the launcher's
throwaway SSH key cannot be passed on it. In image mode the launcher writes the
key into `/root/.ssh/authorized_keys` on the state disk with `debugfs` before
QEMU starts; stage1 mounts that disk at `/var`, `/root` is `/var/root`, and
dropbear reads the key there (`Pubkey auth succeeded`).

Rolling back from the image on the same state disk (`AUTO=1 ROLLBACK=1` with
`SSH_PORT=2244` and `nix run .#boot-image`) selects the second Limine entry; the
launcher sends Down + Enter once the menu text reaches the transcript. The kernel
command line then ends in `dictyonos.rollback=1`, and the initramfs hands off to
prevboot:

```text
Booting from Hard Disk...
Limine 12.5.2 (x86-64, BIOS)
                         dictyonos (nextboot)
                         dictyonos (prevboot, rollback)
ARROWS Select    ENTER Boot
...
ARROWS Select    ENTER Bootmultiboot2: Loading executable `boot():/boot/kernel.elf`...
multiboot2: Loading module `boot():/boot/initrd`...
...
[dictyonos-init] kernel cmdline: root=/dev/vda2 rw console=ttyS0 loglevel=warn earlycon panic=1 init=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version/boot/init configuration=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version dictyonos.rollback=1
[dictyonos-init] configuration=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] root=/dev/vda2
[dictyonos-init] mounted read-only system image from /dev/vda2 on /sysroot
[dictyonos-init] mounted writable state disk /dev/vdb on /var
[dictyonos-init] mounted a writable overlay on /nix/store (upper layer under /var)
[dictyonos-init] boot state: booted-generation=/nix/store/dictyonos-generation-2 boot-attempts=0
[dictyonos-init] boot state: nextboot=/nix/store/dictyonos-generation-2 prevboot=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] dictyonos.rollback=1: prevboot before nextboot
[dictyonos-init] handing off to /nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version/boot/init (from prevboot)
24 blocks
  s6-linux-init version 1.1.2.0
s6-linux-init: warning: unable to ioctl KDSIGACCEPT on tty0 (kbrequest will not be handled): Inappropriate ioctl for device
s6-linux-init: warning: unable to trap ctrl-alt-del: Invalid argument
/run/service/s6-linux-init-early-getty #
s6-rc: info: service s6rc-fdholder: starting
s6-rc: info: service s6rc-oneshot-runner: starting
s6-rc: info: service s6rc-oneshot-runner successfully started
s6-rc: info: service set-hostname: starting
s6-rc: info: service net-dhcp: starting
s6-rc: info: service mounts.tmp: starting
s6-rc: info: service mounts.dev.shm: starting
s6-rc: info: service mounts.dev.pts: starting
s6-rc: info: service hwclock: starting
kernel.hostname = dictyonos
s6-rc: info: service set-hostname successfully started
net-dhcp: done
s6-rc: info: service net-dhcp successfully started
hwclock: Cannot access the Hardware Clock via any known method.
hwclock: Use the --verbose option to see the details of our search for an access method.
s6-rc: info: service hwclock successfully started
s6-rc: info: service mounts.tmp successfully started
s6-rc: info: service mounts.dev.shm successfully started
s6-rc: info: service mounts.dev.pts successfully started
s6-rc: info: service s6rc-fdholder successfully started
s6-rc: info: service state-sync-log: starting
s6-rc: info: service ssh-log: starting
s6-rc: info: service lix-daemon-log: starting
s6-rc: info: service state-sync-log successfully started
s6-rc: info: service state-sync: starting
s6-rc: info: service ssh-log successfully started
s6-rc: info: service ssh: starting
s6-rc: info: service lix-daemon-log successfully started
s6-rc: info: service lix-daemon: starting
s6-rc: info: service state-sync successfully started
s6-rc: info: service ssh successfully started
s6-rc: info: service lix-daemon successfully started
s6-rc: info: service boot-confirm: starting
boot-confirm: confirmed /nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version; boot-attempts reset to 0
s6-rc: info: service boot-confirm successfully started
/run/service/s6-linux-init-early-getty # echo ==== DICTYONOS ACCEPTANCE rollback
 boot, dictyonos.rollback=1 ====; echo DICTYONOS-OK-"01"
==== DICTYONOS ACCEPTANCE rollback boot, dictyonos.rollback=1 ====
DICTYONOS-OK-01
/run/service/s6-linux-init-early-getty # uname -a; echo DICTYONOS-OK-"02"
Linux dictyonos 5.13.0 #1 SMP Thu Jan  1 00:00:00 UTC 1970 x86_64 GNU/Linux
DICTYONOS-OK-02
/run/service/s6-linux-init-early-getty # echo ---- generation ----; echo nextboo
t=$(readlink /nix/var/nix/profiles/nextboot); echo prevboot=$(readlink /nix/var/
nix/profiles/prevboot); echo current=$(readlink /run/current-system); echo DICTY
ONOS-OK-"03"
---- generation ----
nextboot=/nix/store/dictyonos-generation-2
prevboot=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
current=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
DICTYONOS-OK-03
/run/service/s6-linux-init-early-getty # echo DICTYONOS-DONE; echo DICTYONOS-OK-
"04"
DICTYONOS-DONE
DICTYONOS-OK-04
/run/service/s6-linux-init-early-getty # poweroff -f
```

and the host reports:

```text
==> waiting for sshd on 127.0.0.1:2244
==> ssh handshake succeeded; running a remote command
Warning: Permanently added '[127.0.0.1]:2244' (ED25519) to the list of known hosts.
Linux dictyonos 5.13.0 #1 SMP Thu Jan  1 00:00:00 UTC 1970 x86_64 GNU/Linux
s6-svscan
SSH-REMOTE-OK
==> rollback: the guest powered the machine off; QEMU exited by itself with 33 (isa-debug-exit 0x10, no timeout)
==> rollback: the initramfs chose prevboot, the generation the last switch kept
==> acceptance passed

==> boot-1 transcript: /tmp/accept-final3/image/serial-rollback.log
==> host-side evidence: /tmp/accept-final3/image/serial-rollback.host.log
```

## Automatic rollback after an unconfirmed boot

The `GUARD=1` runs exercise the boot guard from both boot paths. Stage1 counts an
unconfirmed boot in `/var/lib/dictyonos/boot-attempts`, bound to the candidate
path in `/var/lib/dictyonos/boot-attempts-for`; the `boot-confirm` oneshot writes
`booted-generation` after the normal runlevel and its readiness probes have
passed, including the `/run/dropbear.ready` marker written by the ssh service
just before it execs dropbear and the 30 s / 10 s / 120 s Lix and ssh probe
budgets inside the oneshot's 180000 ms (180 s) timeout-up; and a second boot after ONE
unconfirmed attempt has to choose `prevboot`. The broken boot has written
`boot-attempts=1` together with
`boot-attempts-for=/nix/store/dictyonos-broken-generation`; the rollback boot
uses that count, rewrites `nextboot` to the good generation, and clears
`boot-attempts-for` as it resets the count. In direct mode
(`AUTO=1 GUARD=1 nix run`) the setup boot first confirmed its own configuration
and then pointed `nextboot` at `/nix/store/dictyonos-broken-generation`, a copy
of the running configuration whose `bin/activate` prints
`dictyonos-broken-generation: activate deliberately fails` and exits 1 before
s6-rc.

The broken copy's replacement `bin/activate` is marked executable (`chmod +x`),
so it is still a usable configuration under the rules stage1 and
`dictyonos-switch` share; stage1 therefore selects it and hands off, and the
failure happens inside activation, before s6-rc. (A non-executable
`bin/activate` would instead be rejected as unusable.)

The initramfs and confirmation lines of the three direct boots (excerpts from
`/tmp/accept-final3/guard-direct/serial-guard-*.log`; `...` marks elided boot
and service output):

Setup boot (confirmed, then switched nextboot to the broken copy):

```text
[dictyonos-init] kernel cmdline: /nix/store/yw7z4xcmmaz1xpvgdb4k6zkjg43p37ri-asterinas-kernel-0.19.0/asterinas-osdk-bin.elf root=/dev/vda rw console=ttyS0 loglevel=warn earlycon panic=1 init=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version/boot/init configuration=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version dictyonos.ssh_key_type=ssh-ed25519 dictyonos.ssh_key=AAAAC3NzaC1lZDI1NTE5AAAAINAOe2YrBDQQIoo7+AaTV0GpoVBrGdlSDUn7beA5YDxO
[dictyonos-init] configuration=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] root=/dev/vda
[dictyonos-init] mounted read-only system image from /dev/vda on /sysroot
[dictyonos-init] mounted writable state disk /dev/vdb on /var
[dictyonos-init] seeded nextboot from the system image: /nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] mounted a writable overlay on /nix/store (upper layer under /var)
[dictyonos-init] boot state: booted-generation=none boot-attempts=0
[dictyonos-init] boot state: nextboot=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version prevboot=none
[dictyonos-init] boot-attempts: booting unconfirmed /nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version (attempt 1)
[dictyonos-init] handing off to /nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version/boot/init (from nextboot)
...
s6-rc: info: service boot-confirm: starting
boot-confirm: confirmed /nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version; boot-attempts reset to 0
s6-rc: info: service boot-confirm successfully started
...
---- boot state ----
booted=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
attempts=0
nextboot=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
prevboot=
current=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
...
next boot: /nix/store/dictyonos-broken-generation
go back : boot with dictyonos.rollback=1 (/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version)
switch-exit=0
nextboot=/nix/store/dictyonos-broken-generation
prevboot=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
booted=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
attempts=0
```

The broken boot (attempt 1, no confirmation; the host stops the failed machine after the failure line):

```text
[dictyonos-init] kernel cmdline: /nix/store/yw7z4xcmmaz1xpvgdb4k6zkjg43p37ri-asterinas-kernel-0.19.0/asterinas-osdk-bin.elf root=/dev/vda rw console=ttyS0 loglevel=warn earlycon panic=1 init=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version/boot/init configuration=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version dictyonos.ssh_key_type=ssh-ed25519 dictyonos.ssh_key=AAAAC3NzaC1lZDI1NTE5AAAAINAOe2YrBDQQIoo7+AaTV0GpoVBrGdlSDUn7beA5YDxO
[dictyonos-init] configuration=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] root=/dev/vda
[dictyonos-init] mounted read-only system image from /dev/vda on /sysroot
[dictyonos-init] mounted writable state disk /dev/vdb on /var
[dictyonos-init] mounted a writable overlay on /nix/store (upper layer under /var)
[dictyonos-init] boot state: booted-generation=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version boot-attempts=0
[dictyonos-init] boot state: nextboot=/nix/store/dictyonos-broken-generation prevboot=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] boot-attempts: booting unconfirmed /nix/store/dictyonos-broken-generation (attempt 1)
[dictyonos-init] handing off to /nix/store/dictyonos-broken-generation/boot/init (from nextboot)
...
dictyonos-broken-generation: activate deliberately fails
...
```

The next boot (boot-attempts=1, automatic fallback to prevboot):

```text
[dictyonos-init] kernel cmdline: /nix/store/yw7z4xcmmaz1xpvgdb4k6zkjg43p37ri-asterinas-kernel-0.19.0/asterinas-osdk-bin.elf root=/dev/vda rw console=ttyS0 loglevel=warn earlycon panic=1 init=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version/boot/init configuration=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version dictyonos.ssh_key_type=ssh-ed25519 dictyonos.ssh_key=AAAAC3NzaC1lZDI1NTE5AAAAINAOe2YrBDQQIoo7+AaTV0GpoVBrGdlSDUn7beA5YDxO
[dictyonos-init] configuration=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] root=/dev/vda
[dictyonos-init] mounted read-only system image from /dev/vda on /sysroot
[dictyonos-init] mounted writable state disk /dev/vdb on /var
[dictyonos-init] mounted a writable overlay on /nix/store (upper layer under /var)
[dictyonos-init] boot state: booted-generation=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version boot-attempts=1
[dictyonos-init] boot state: nextboot=/nix/store/dictyonos-broken-generation prevboot=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] boot-attempts: rolling back to prevboot (previous boot of /nix/store/dictyonos-broken-generation was not confirmed)
[dictyonos-init] boot-attempts: nextboot now points at /nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] handing off to /nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version/boot/init (from prevboot)
...
s6-rc: info: service boot-confirm: starting
boot-confirm: confirmed /nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version; boot-attempts reset to 0
s6-rc: info: service boot-confirm successfully started
...
---- boot state ----
booted=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
attempts=0
nextboot=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
prevboot=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
current=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
...
BOOT-GUARD-OK
```

The host side asserts the logs and reads the state disk with debugfs after each
boot:

```text
==> waiting for sshd on 127.0.0.1:2245
==> ssh handshake succeeded; running a remote command
Warning: Permanently added '[127.0.0.1]:2245' (ED25519) to the list of known hosts.
Linux dictyonos 5.13.0 #1 SMP Thu Jan  1 00:00:00 UTC 1970 x86_64 GNU/Linux
s6-svscan
SSH-REMOTE-OK
==> guard setup: the guest powered the machine off; QEMU exited by itself with 33 (isa-debug-exit 0x10, no timeout)

== boot-guard: state after setup ==
booted-generation: /nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
boot-attempts:     0
nextboot:          /nix/store/dictyonos-broken-generation
prevboot:          /nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
==> guard broken boot: the broken generation failed before s6-rc, as expected
==> guard broken boot: the host stopped the failed machine

== boot-guard: state after the broken boot ==
booted-generation: /nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
boot-attempts:     1
nextboot:          /nix/store/dictyonos-broken-generation
prevboot:          /nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
==> waiting for sshd on 127.0.0.1:2245
==> ssh handshake succeeded; running a remote command
Warning: Permanently added '[127.0.0.1]:2245' (ED25519) to the list of known hosts.
Linux dictyonos 5.13.0 #1 SMP Thu Jan  1 00:00:00 UTC 1970 x86_64 GNU/Linux
s6-svscan
SSH-REMOTE-OK
==> guard rollback: the guest powered the machine off; QEMU exited by itself with 33 (isa-debug-exit 0x10, no timeout)

== boot-guard: state after the automatic rollback boot ==
booted-generation: /nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
boot-attempts:     0
nextboot:          /nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
prevboot:          /nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
==> boot-guard: unconfirmed nextboot booted once, then automatically rolled back to prevboot
==> acceptance passed
==> guard setup transcript:    /tmp/accept-final3/guard-direct/serial-guard-setup.log
==> guard broken transcript:   /tmp/accept-final3/guard-direct/serial-guard-broken.log
==> guard rollback transcript: /tmp/accept-final3/guard-direct/serial-guard-rollback.log
==> host-side evidence:        /tmp/accept-final3/guard-direct/serial.host.log
```

The image-mode run (`AUTO=1 GUARD=1 SSH_PORT=2246 ... nix run .#boot-image`)
starts from its own fresh state disk and produces the same three-boot result. Its
serial logs show `root=/dev/vda2`, the same attempt and rollback messages, and
`BOOT-GUARD-OK`:

Setup boot:

```text
[dictyonos-init] kernel cmdline: root=/dev/vda2 rw console=ttyS0 loglevel=warn earlycon panic=1 init=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version/boot/init configuration=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] configuration=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] root=/dev/vda2
[dictyonos-init] mounted read-only system image from /dev/vda2 on /sysroot
[dictyonos-init] mounted writable state disk /dev/vdb on /var
[dictyonos-init] seeded nextboot from the system image: /nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] mounted a writable overlay on /nix/store (upper layer under /var)
[dictyonos-init] boot state: booted-generation=none boot-attempts=0
[dictyonos-init] boot state: nextboot=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version prevboot=none
[dictyonos-init] boot-attempts: booting unconfirmed /nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version (attempt 1)
[dictyonos-init] handing off to /nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version/boot/init (from nextboot)
...
s6-rc: info: service boot-confirm: starting
boot-confirm: confirmed /nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version; boot-attempts reset to 0
s6-rc: info: service boot-confirm successfully started
...
---- boot state ----
booted=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
attempts=0
nextboot=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
prevboot=
current=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
...
next boot: /nix/store/dictyonos-broken-generation
go back : boot with dictyonos.rollback=1 (/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version)
switch-exit=0
nextboot=/nix/store/dictyonos-broken-generation
prevboot=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
booted=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
attempts=0
```

The broken boot:

```text
[dictyonos-init] kernel cmdline: root=/dev/vda2 rw console=ttyS0 loglevel=warn earlycon panic=1 init=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version/boot/init configuration=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] configuration=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] root=/dev/vda2
[dictyonos-init] mounted read-only system image from /dev/vda2 on /sysroot
[dictyonos-init] mounted writable state disk /dev/vdb on /var
[dictyonos-init] mounted a writable overlay on /nix/store (upper layer under /var)
[dictyonos-init] boot state: booted-generation=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version boot-attempts=0
[dictyonos-init] boot state: nextboot=/nix/store/dictyonos-broken-generation prevboot=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] boot-attempts: booting unconfirmed /nix/store/dictyonos-broken-generation (attempt 1)
[dictyonos-init] handing off to /nix/store/dictyonos-broken-generation/boot/init (from nextboot)
...
dictyonos-broken-generation: activate deliberately fails
...
```

The automatic rollback boot:

```text
[dictyonos-init] kernel cmdline: root=/dev/vda2 rw console=ttyS0 loglevel=warn earlycon panic=1 init=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version/boot/init configuration=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] configuration=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] root=/dev/vda2
[dictyonos-init] mounted read-only system image from /dev/vda2 on /sysroot
[dictyonos-init] mounted writable state disk /dev/vdb on /var
[dictyonos-init] mounted a writable overlay on /nix/store (upper layer under /var)
[dictyonos-init] boot state: booted-generation=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version boot-attempts=1
[dictyonos-init] boot state: nextboot=/nix/store/dictyonos-broken-generation prevboot=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] boot-attempts: rolling back to prevboot (previous boot of /nix/store/dictyonos-broken-generation was not confirmed)
[dictyonos-init] boot-attempts: nextboot now points at /nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] handing off to /nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version/boot/init (from prevboot)
...
s6-rc: info: service boot-confirm: starting
boot-confirm: confirmed /nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version; boot-attempts reset to 0
s6-rc: info: service boot-confirm successfully started
...
---- boot state ----
booted=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
attempts=0
nextboot=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
prevboot=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
current=/nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
...
BOOT-GUARD-OK
```

Its host log records:

```text
==> waiting for sshd on 127.0.0.1:2246
==> ssh handshake succeeded; running a remote command
Warning: Permanently added '[127.0.0.1]:2246' (ED25519) to the list of known hosts.
Linux dictyonos 5.13.0 #1 SMP Thu Jan  1 00:00:00 UTC 1970 x86_64 GNU/Linux
s6-svscan
SSH-REMOTE-OK
==> guard setup: the guest powered the machine off; QEMU exited by itself with 33 (isa-debug-exit 0x10, no timeout)

== boot-guard: state after setup ==
booted-generation: /nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
boot-attempts:     0
nextboot:          /nix/store/dictyonos-broken-generation
prevboot:          /nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
==> guard broken boot: the broken generation failed before s6-rc, as expected
==> guard broken boot: the host stopped the failed machine

== boot-guard: state after the broken boot ==
booted-generation: /nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
boot-attempts:     1
nextboot:          /nix/store/dictyonos-broken-generation
prevboot:          /nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
==> waiting for sshd on 127.0.0.1:2246
==> ssh handshake succeeded; running a remote command
Warning: Permanently added '[127.0.0.1]:2246' (ED25519) to the list of known hosts.
Linux dictyonos 5.13.0 #1 SMP Thu Jan  1 00:00:00 UTC 1970 x86_64 GNU/Linux
s6-svscan
SSH-REMOTE-OK
==> guard rollback: the guest powered the machine off; QEMU exited by itself with 33 (isa-debug-exit 0x10, no timeout)

== boot-guard: state after the automatic rollback boot ==
booted-generation: /nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
boot-attempts:     0
nextboot:          /nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
prevboot:          /nix/store/9p7wh6b0f7hchkvblfnlq0sii20q0dii-six-system-dictyonos-unknown-nixpkgs-version
==> boot-guard: unconfirmed nextboot booted once, then automatically rolled back to prevboot
==> acceptance passed
==> guard setup transcript:    /tmp/accept-final3/guard-image/serial-guard-setup.log
==> guard broken transcript:   /tmp/accept-final3/guard-image/serial-guard-broken.log
==> guard rollback transcript: /tmp/accept-final3/guard-image/serial-guard-rollback.log
==> host-side evidence:        /tmp/accept-final3/guard-image/serial.host.log
```

## What this demonstrates

| check | result |
| --- | --- |
| kernel identity | `uname -a` reports `Linux dictyonos 5.13.0 ... x86_64 GNU/Linux`; `/proc/version` names `dictyonos@builder` and `rustc 1.102.0-nightly` |
| build metadata redacted | the user and host name recorded in the payload are `dictyonos` and `builder`, not those of the machine it was built on |
| PID 1 | `/proc/1/comm` is `s6-svscan`, and `/proc/1/exe` resolves into `/nix/store/fqbzpslyx0mfwmiwpn7vbdar39g756dx-s6-2.12.0.4/bin/s6-svscan` |
| no systemd is running | `ps aux` lists s6 supervisors and the guest's own processes only; nothing from systemd, dbus or polkit is started. The store closure does contain `systemd-255.9` (pulled in by `util-linux-2.39.4-bin`) and `systemd-minimal-libs-255.9`, but no systemd binary runs in the guest |
| sixos activation completed | `/run/s6-rc` exists, which only happens if the sixos bin/activate ran all the way to s6-rc-init |
| service supervision | `s6-svstat` reports `ssh`, `ssh-log`, `lix-daemon`, `lix-daemon-log`, `state-sync` and `s6rc-oneshot-runner` up; `/run/service` also contains `state-sync-log`. The three longruns `ssh`, `lix-daemon` and `state-sync` each have a rotating `s6-log` logger (`ssh-log`, `lix-daemon-log`, `state-sync-log`, bounded by `s1000000 n5 S5000000 t`); `s6rc-oneshot-runner` is supervised without a logger |
| read-only system disk | mount shows `/dev/vda on / type ext2 (ro,relatime)` in direct mode and `/dev/vda2 on / type ext2 (ro,relatime)` in image mode; the running system never writes to it |
| writable state disk | `/dev/vdb on /var type ext2 (rw,relatime)`, with `/nix/var` bound onto it |
| a writable store on a read-only root | /nix/store is an overlay mount: the system disk is the lower layer and `/var/nix-store-upper`, which lives on the state disk, is the upper one |
| state disk really persists | the host finds `/persist-early` and `/persist-late` inside `state.ext2`; `/var/persist-late` was never synced by the shell; the `state-sync` timer committed it |
| the persistence survives a reboot | boot 2 reads early and late back from the same disk, with a fresh kernel and an empty page cache |
| the ssh host key survives a reboot | both boots present the same client-visible key (`[127.0.0.1]:2241 ssh-ed25519 ...` in direct mode, `[127.0.0.1]:2242 ssh-ed25519 ...` in image mode), and the key file dumped from the disk is byte-identical across them |
| Lix is the package manager | `nix --version` reports `nix (Lix, like Nix) 2.94.2` |
| Lix runs, and the guest can build | `nix eval --expr '1 + 1'` prints `2`, `nix store add-file` adds an object to the store, and a real `nix build` produces `/nix/store/kfvsv78kfdskj96m3bm50v0dhnrbhkgh-dictyonos-build-test` |
| what the guest built survives a reboot | boot 2 finds the added file and the built path again, with the same contents |
| poweroff is a real poweroff | both boots end with `poweroff -f`, and QEMU exits by itself with status 33 (`isa-debug-exit 0x10`): no TIMEOUT, no halted-CPU machine to kill |
| a generation can be selected | boot 1 runs `dictyonos-switch`, which accepts a configuration only when it is under `/nix/store`, has no `..`, has `boot/init` and an executable `bin/activate`; the generation-2 fixture is copied with `cp -a` so its `bin/activate` stays executable, and the switch exits 0 after writing nextboot/prevboot on the state disk. Boot 2 starts `/nix/store/dictyonos-generation-2` and its `boot-confirm` oneshot records that path in `booted-generation`, not the one on its kernel command line |
| ssh | a real handshake from the host succeeds on both boots and runs `uname -a` and `cat /proc/1/comm` through it |
| ssh authentication | dropbear records `Pubkey auth succeeded` for `'root'`; the launcher's throwaway key is handed over on the kernel command line in direct mode and seeded into the state disk's `/root/.ssh/authorized_keys` in image mode. All four state disks carry that file as mode 0600 with the single entry tagged `dictyonos-managed`, the tag the launcher and `sshRun` replace on repeat runs |
| the image boots without a host kernel | image mode passes no `-kernel`, `-initrd` or `-append`; the serial log goes SeaBIOS -> `Limine 12.5.2 (x86-64, BIOS)` -> the two-entry menu -> ``multiboot2: Loading executable `boot():/boot/kernel.elf`...`` |
| the image root is partition 2 | stage1 logs `root=/dev/vda2` and `mounted read-only system image from /dev/vda2 on /sysroot`; the guest's mount shows `/dev/vda2 on / type ext2 (ro,relatime)` |
| image generation selection and persistence | the image-mode two-boot run starts `/nix/store/dictyonos-generation-2` on boot 2 and reports `REBOOT-PERSISTENCE-OK` and `acceptance passed` |
| image rollback works | `AUTO=1 ROLLBACK=1 ... nix run .#boot-image` selects Limine's prevboot entry, the kernel command line ends in `dictyonos.rollback=1`, and the initramfs hands off to prevboot; the host reports `rollback: the initramfs chose prevboot, the generation the last switch kept` and `acceptance passed` |
| direct rollback works | `AUTO=1 ROLLBACK=1 ... nix run` on the same state disk puts `dictyonos.rollback=1` on the kernel command line, stage1 logs `dictyonos.rollback=1: prevboot before nextboot` and hands off to prevboot; `boot-confirm` confirms prevboot and `boot-attempts` is reset to 0 |
| boot confirmation | the `boot-confirm` oneshot (timeout-up 180000 ms / 180 s) validates the generation recorded in `boot-candidate` (path under `/nix/store`, no `..`, directory, `boot/init`, executable `bin/activate`) and that `/run/current-system` exists, verifies `state-sync` is up, polls `lix-daemon` up + `/nix/var/nix/daemon-socket/socket` + `nix store ping --store daemon` (5 s timeout) for up to 30 s and `nix eval --expr '1 + 1'` (2) within 10 s when Lix is in the profile, waits for `/run/dropbear.ready` and then checks the ssh service is up, its process is `dropbear`, and a loopback TCP connection gets an `SSH-2.0-` banner within 120 s; only then does it atomically write `booted-generation`, reset `boot-attempts` to 0, remove `boot-attempts-for` and sync `/var` |
| automatic rollback | the `GUARD=1` three-boot regression boots a deliberately broken `nextboot` once (`boot-attempts: booting unconfirmed ... (attempt 1)`) with no confirmation, then the next boot logs `boot-attempts: rolling back to prevboot`, rewrites `nextboot` to prevboot before clearing `boot-attempts`, hands off to prevboot, confirms it, passes ssh and reports `BOOT-GUARD-OK`; direct and image modes both pass |

## Notes

* Asterinas logs one `Unimplemented syscall number: 334` (`rseq`) per process start,
  and s6 reports a few unsupported `MSG_*`/`SA_*` flags. Those lines and the
  bootloader/kernel preamble are elided from the transcripts as described above.
  The guest's `nix build` also prints one `cache.nixos.org` download timeout and
  retry before building locally; it is in the boot-1 transcript as emitted.
* Each step is typed with a quoted marker (echo DICTYONOS-OK-"07"), so the
  console's echo of the command line cannot be mistaken for the step's answer.
  The transcript shows both, in order.
* The recorded runs used the per-run working directories under `/tmp/accept-final3`
  listed at the top and unique forwarded SSH ports (2241, 2243, 2242, 2244, 2245,
  2246). Runs 1 and 3 used `EPHEMERAL=1`, so each starts from a freshly created
  512 MiB state disk. Runs 2 and 4 reuse the state disk of runs 1 and 3, with only
  `SSH_PORT` and `SERIAL_LOG` overridden. The two `GUARD=1` runs always start from
  a fresh state disk by construction and use their own directories. Without
  `EPHEMERAL=1`, a direct run reuses whatever `state.ext2` is already there.
* The acceptance does not use a system-wide sync: the guest asks only for
  `sync -f /var`, a `syncfs` on the state disk, which is the operation Asterinas
  implements. A system-wide sync reports
  block: failed to do Write on the device with error status: IoError against the
  read-only system disk and does not reliably reach the state disk. That is a
  property of Asterinas, not of this configuration; see gotcha 11 and the
  `state-sync` service in [README.md](README.md).
* `e2fsck -fn` on the state disk warns about the upper layer the overlay keeps
  there: Asterinas leaves ext2's extended-attribute hash unset and miscounts the
  blocks an attribute occupies. Do not run a
  repairing e2fsck against a state disk you care about, because it would "fix" the
  hashes and lose the overlay's files. See gotcha 14 in [README.md](README.md).
* A generation has to be a different store path for the switch to mean anything,
  and the image carries exactly one configuration, so boot 1 first copies it to a
  second name inside the writable store (/nix/store/dictyonos-generation-2) and
  switches to that. The copy is a fixture, not a hashed store path. Because the
  copy's `bin/activate` still contains the original configuration's store paths,
  `/run/current-system` resolves to the original after boot 2; the selected
  generation is the one stage1 recorded in `/var/lib/dictyonos/boot-candidate`,
  which `boot-confirm` writes to `booted-generation` (here
  `/nix/store/dictyonos-generation-2`).
* The boot-guard fixture is a copy of the running configuration at
  `/nix/store/dictyonos-broken-generation` whose `bin/activate` is replaced by a
  script that prints `dictyonos-broken-generation: activate deliberately fails`
  and exits 1. It never reaches s6-rc, so `boot-confirm` never runs; the host
  stops that machine from outside once the failure appears in the transcript,
  and reads the state disk with debugfs to check that `boot-attempts` was left at
  1. The launcher treats its own stop of the failed machine as expected.
* `/var/lib/dictyonos` on the state disk holds `booted-generation`,
  `boot-attempts`, `boot-candidate`, and while an unconfirmed candidate is being
  counted, `boot-attempts-for` (the candidate path `boot-attempts` is bound to).
  Stage1 writes `boot-attempts-for` together with the incremented count, clears it
  when it resets the count or rolls back, and `boot-confirm` removes it when it
  confirms; the settled-state debugfs reads above therefore show
  `boot-attempts-for` absent. Stage1 exports `init` and `configuration` before
  `switch_root`, so s6-linux-init's environment dump at `/run/boot` makes `rc.init`
  activate the generation stage1 selected rather than the configuration baked into
  the kernel command line of the boot entry.
* In image mode Limine's menu waits 5 seconds on the serial console before
  booting entry 1 (`dictyonos (nextboot)`); the rollback run sends Down + Enter as
  soon as the menu text appears, before the timeout. The interactive equivalent is
  picking `dictyonos (prevboot, rollback)` in that menu. The image is attached
  modern-only virtio-blk on purpose: Asterinas misidentifies transitional virtio
  devices (see gotcha 16 in [README.md](README.md)).
* Launcher-managed SSH keys carry the trailing comment tag `dictyonos-managed`
  (`sshRun` and `run-vm.sh` also recognize the older `dictyonos` tag and leave
  any other key alone). In direct mode `sshRun` rewrites
  `/root/.ssh/authorized_keys` from the kernel command line on boot; in image
  mode `run-vm.sh` seeds the same tagged entry into the state disk with
  debugfs and `sshRun` keeps it. Every state disk shows the file as mode 0600
  with the tag in `state-inspection.log`.
* `dictyonos-switch`'s `is_valid_cfg()`, stage1's `usable()` and the
  `boot-confirm` validation all require the same shape for a usable
  configuration: a path directly under `/nix/store`, no `..`, `boot/init`, and
  an executable `bin/activate`. The generation-2 fixture is copied with
  `cp -a`, so its `bin/activate` stays executable and the switch accepts it;
  the boot-guard fixture `chmod +x`es its replacement `bin/activate` so stage1
  selects it and fails inside activation rather than skipping it as unusable.
* `poweroff -f` is a real poweroff. Asterinas has no ACPI, so the kernel writes 0x10
  to QEMU's isa-debug-exit port (iobase 0xf4) and QEMU exits by itself with
  status 33; the launcher reports that instead of waiting for TIMEOUT, and no
  Halting the machine line appears anywhere. The burst of writeback ERROR lines
  after `poweroff -f` is the read-only-disk limitation: busybox's poweroff asks
  the system disk for one last sync, and the disk refuses every write.
