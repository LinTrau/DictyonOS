# dictyonos: acceptance transcript

This is the acceptance record for this tree. Everything below was captured on a
stock, non-interactive boot: there is no manual step of any kind. Four runs were
recorded, all on the same tree and all green:

* **Direct kernel boot**, `AUTO=1 nix run` (the default): QEMU gets the kernel
  with `-kernel`, the initramfs with `-initrd` and the ext2 rootfs as
  `/dev/vda`. The run boots the machine **twice against the same state disk**:
  the first boot has to bring the system up, and the second has to show that what
  the first one wrote is still there. Then a third boot with `ROLLBACK=1` has to
  come up on `prevboot`.
* **Image boot**, `AUTO=1 nix run .#boot-image`: QEMU gets no `-kernel`,
  `-initrd` or `-append` at all. SeaBIOS boots the raw disk image
  (`packages.bootImage`), Limine 12.5.2 reads `limine.conf` and loads the
  multiboot2 kernel copy and initramfs, and stage1-init mounts partition 2 of
  that image as `/dev/vda2`. The same two-boot acceptance passes, and an
  `AUTO=1 ROLLBACK=1` run picks Limine's prevboot entry and comes up on
  `prevboot`.
* **Automatic rollback (direct)**, `AUTO=1 GUARD=1 nix run`: starts from a fresh
  state disk, confirms a good generation, switches `nextboot` to a copy whose
  `bin/activate` deliberately fails before s6-rc, boots that broken generation
  once (it must count attempt 1 and must not confirm), and then boots again;
  stage1 has to fall back to `prevboot` on its own, rewrite `nextboot`, confirm
  the good generation and pass ssh.
* **Automatic rollback (image)**, `AUTO=1 GUARD=1 nix run .#boot-image`: the same
  three-boot regression from the self-bootable image, with its own fresh state
  disk.

This record was captured on 27 December 2026 against the asterinas pin `2912c5390`
and the flake.lock in this tree; the console text below is unedited apart from
dropping the kernel's own log lines, terminal escape sequences and trailing
whitespace, as noted at the end.

```sh
git clone <this repo> && cd dictyonos
AUTO=1 nix run
```

or, for just the first of the two boots:

```sh
AUTO=1 BOOT2=0 nix run
```

The same acceptance from the self-bootable disk image, and the image rollback on
the same state disk:

```sh
AUTO=1 nix run .#boot-image
AUTO=1 ROLLBACK=1 nix run .#boot-image
```

The automatic-rollback regression, in both modes (each starts from a fresh state
disk):

```sh
AUTO=1 GUARD=1 nix run
AUTO=1 GUARD=1 nix run .#boot-image
```

Nothing is overridden. In direct mode the kernel, the initramfs, the root
filesystem, the state disk and the kernel command line all come straight out of
the flake. In image mode the kernel copy, the initramfs, the command line and
the root filesystem come out of `packages.bootImage`, and only the state disk
and host-side launcher are added. The launcher types the commands below into
the serial console itself and waits for each one to answer before typing the
next, so the transcript is in the order it happened. The step that writes
`/var/persist-late` deliberately sleeps 35 s in the middle. The `GUARD=1` runs
only change the guest's own writable store: they copy the running configuration
to `/nix/store/dictyonos-broken-generation`, replace that copy's `bin/activate`
with a script that prints `dictyonos-broken-generation: activate deliberately
fails` and exits 1, and then let stage1's selection logic run across two more
boots.

## Boot 1, from the serial console

```text
/run/service/s6-linux-init-early-getty # echo ==== DICTYONOS ACCEPTANCE boot 1 =

===; echo DICTYONOS-OK-"01"
==== DICTYONOS ACCEPTANCE boot 1 ====
DICTYONOS-OK-01
uname -a; echo DICTYONOS-OK-"02"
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
   80 root      0:00 /nix/store/fqbzpslyx0mfwmiwpn7vbdar39g756dx-s6-2.12.0.4/bi
   81 root      0:00 /nix/store/fqbzpslyx0mfwmiwpn7vbdar39g756dx-s6-2.12.0.4/bi
  123 root      0:00 /nix/store/fqbzpslyx0mfwmiwpn7vbdar39g756dx-s6-2.12.0.4/bi
  125 root      0:00 /nix/store/fqbzpslyx0mfwmiwpn7vbdar39g756dx-s6-2.12.0.4/bi
  126 root      0:00 /nix/store/fqbzpslyx0mfwmiwpn7vbdar39g756dx-s6-2.12.0.4/bi
  133 root      0:00 {yqqw32lw56s9plm} /nix/store/v9835pqvwavkylzv7a5jlvq2m0jd4
  136 root      0:00 /nix/store/50gf8bygvm8cv7gw73w6w5injdrcpzhk-dropbear-2022.
  137 root      0:04 /nix/store/23i45j5xlngp9hwwj0l9y4x9rq5j6i6r-lix-2.94.2/bin
  203 root      0:00 /nix/store/v9835pqvwavkylzv7a5jlvq2m0jd4ddz-busybox-1.36.1
  208 root      0:00 ps aux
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
up (pid 136) 38 seconds
up (pid 125) 38 seconds
up (pid 137) 38 seconds
up (pid 126) 38 seconds
up (pid 133) 38 seconds
up (pid 80) 39 seconds, ready 39 seconds
DICTYONOS-OK-06
/run/service/s6-linux-init-early-getty # echo ---- svclogs ----; echo '== ssh';

tail -25 /var/log/ssh/current 2>&1; echo '== lix-daemon'; tail -8 /var/log/lix-d

aemon/current 2>&1; echo '== state-sync'; tail -8 /var/log/state-sync/current 2>

&1; echo DICTYONOS-OK-"07"
---- svclogs ----
== ssh
@400000006b307ed73929cb10 dropbear: installed the authorized key from the kernel command line
@400000006b307ed73b8fd980 dropbear: listening on 10.0.2.15:22
@400000006b307ed8027a53d3 [136] Dec 26 19:57:54 Not backgrounding
@400000006b307ed839a52eec [176] Dec 26 19:57:55 Child connection from 10.0.2.2:59120
@400000006b307ed902e611da [176] Dec 26 19:57:56 Pubkey auth succeeded for 'root' with ssh-ed25519 key SHA256:+X7XOGZoLo2bxCxl5uAYKJUaEzPFj4Ad8AEVG7xfGm0 from 10.0.2.2:59120
@400000006b307ed9053f8e86 [176] Dec 26 19:57:56 Exit (root) from <10.0.2.2:59120>: Disconnect received
@400000006b307ed907043083 [179] Dec 26 19:57:56 Child connection from 10.0.2.2:42654
@400000006b307ed90e19440a [179] Dec 26 19:57:56 Pubkey auth succeeded for 'root' with ssh-ed25519 key SHA256:+X7XOGZoLo2bxCxl5uAYKJUaEzPFj4Ad8AEVG7xfGm0 from 10.0.2.2:42654
@400000006b307ed911912ee0 [179] Dec 26 19:57:56 Exit (root) from <10.0.2.2:42654>: Disconnect received
@400000006b307ed911e702c6 [183] Dec 26 19:57:56 Child connection from 10.0.2.2:42670
@400000006b307ed913c44c75 [183] Dec 26 19:57:56 Exit before auth from <10.0.2.2:42670>: Exited normally
@400000006b307eda03f57d4b [197] Dec 26 19:57:57 Child connection from 127.0.0.1:32768
@400000006b307eda04344c4e [197] Dec 26 19:57:57 Exit before auth from <127.0.0.1:32768>: Exited normally
== lix-daemon
@400000006b307ed913137380 accepted connection from pid 175
@400000006b307ed924f28240 remote pid 175 is user root (trusted)
== state-sync
@400000006b307ef5353d9614 state-sync: committing /var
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
/dev/vdb on /var type ext2 (rw,relatime)
/dev/vdb on /nix/var type ext2 (rw,relatime)
DICTYONOS-OK-09
/run/service/s6-linux-init-early-getty # echo ---- ptmx ----; ls -l /dev/ptmx /d

ev/pts/ptmx 2>&1; ls /dev/pts 2>&1 | head -5; echo DICTYONOS-OK-"10"
---- ptmx ----
lrwxrwxrwx    1 root     root             8 Dec 26 19:57 /dev/ptmx -> pts/ptmx
crw-rw-rw-    1 root     root        5,   2 Dec 26 19:57 /dev/pts/ptmx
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
echo ---- build ----; nix build --no-li

nk --print-out-paths --expr "derivation { name = ''dictyonos-build-test''; syste

m = ''x86_64-linux''; builder = ''/bin/sh''; args = [ ''-c'' ''echo built-in-the

-guest > \$out'' ]; }"; echo build-exit=$?; sync -f /var; echo DICTYONOS-OK-"15"

---- build ----
warning: error: unable to download 'https://cache.nixos.org/nix-cache-info': Resolving timed out after 5067 milliseconds (curl error code=28); retrying in 410ms ms (attempt 1/5)
/nix/store/kfvsv78kfdskj96m3bm50v0dhnrbhkgh-dictyonos-build-test
build-exit=0
DICTYONOS-OK-15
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
go back : boot with dictyonos.rollback=1 (/nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version)
switch-exit=0
nextboot=/nix/store/dictyonos-generation-2
prevboot=/nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version
DICTYONOS-OK-17
/run/service/s6-linux-init-early-getty # echo ---- persist2 ----; echo late > /v

ar/persist-late; sleep 35; cat /var/persist-late; ls -l /var/persist-late /var/p

ersist-early; tail -3 /var/log/state-sync/current; echo DICTYONOS-OK-"18"
---- persist2 ----
late
-rw-r--r--    1 root     root             6 Dec 26 19:58 /var/persist-early
-rw-r--r--    1 root     root             5 Dec 26 19:59 /var/persist-late
@400000006b307ef5353d9614 state-sync: committing /var
@400000006b307f1336b3ee21 state-sync: committing /var
@400000006b307f31380d4aac state-sync: committing /var
DICTYONOS-OK-18
/run/service/s6-linux-init-early-getty # echo DICTYONOS-DONE; echo DICTYONOS-OK-

"19"
DICTYONOS-DONE
```

## The ssh check, from the host

The launcher does not take the console's word for anything: it opens a real ssh
connection through the forwarded port, runs a command through it, and reads the
result back. The same check runs again on the second boot.

```text
==> waiting for sshd on 127.0.0.1:2231
==> ssh handshake succeeded; running a remote command
Warning: Permanently added '[127.0.0.1]:2231' (ED25519) to the list of known hosts.
Linux dictyonos 5.13.0 #1 SMP Thu Jan  1 00:00:00 UTC 1970 x86_64 GNU/Linux
s6-svscan
SSH-REMOTE-OK

==> waiting for sshd on 127.0.0.1:2231
==> ssh handshake succeeded; running a remote command
Warning: Permanently added '[127.0.0.1]:2231' (ED25519) to the list of known hosts.
Linux dictyonos 5.13.0 #1 SMP Thu Jan  1 00:00:00 UTC 1970 x86_64 GNU/Linux
s6-svscan
SSH-REMOTE-OK
```

## Boot 2, from the serial console, on the same state disk

The first machine powers itself off, and the launcher starts QEMU again with the
very same `state.ext2`. Between the two boots the disk is not mounted on the host
at all: it is only read with debugfs, so nothing but the guest can have written
to it.

```text
/run/service/s6-linux-init-early-getty # echo ==== DICTYONOS ACCEPTANCE boot 2,

same state disk ====; echo DICTYONOS-OK-"01"
==== DICTYONOS ACCEPTANCE boot 2, same state disk ====
DICTYONOS-OK-01
echo ---- persistence ----; cat /var/pe

rsist-early; cat /var/persist-late; ls -l /var/persist-early /var/persist-late;

echo DICTYONOS-OK-"02"
---- persistence ----
early
late
-rw-r--r--    1 root     root             6 Dec 26 19:58 /var/persist-early
-rw-r--r--    1 root     root             5 Dec 26 19:59 /var/persist-late
DICTYONOS-OK-02
/run/service/s6-linux-init-early-getty # echo ---- host key ----; dropbearkey -y

 -f /var/lib/dropbear/dropbear_ed25519_host_key | tail -2; echo DICTYONOS-OK-"03

"
---- host key ----
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIALNrR2mIxn4MFo2ZtskjjApH1lQQ6CUsPVAfvSeGWvp root@dictyonos
Fingerprint: SHA256:C5XRzS6kA89EIvBpnQiOIZRtNQ+rTL29Z3SnCeAAc/4
DICTYONOS-OK-03
/run/service/s6-linux-init-early-getty # echo ---- state-sync log ----; tail -3

/var/log/state-sync/current; echo DICTYONOS-OK-"04"
---- state-sync log ----
@400000006b307f6a16d265c9 state-sync: committing /var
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
prevboot=/nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version
lrwxrwxrwx    1 1000     100             80 Dec 26 19:59 /nix/store/dictyonos-generation-2/boot/init -> /nix/store/m5j4gp00czqmg4qfg3msbz1j095jav75-six-s6-linux-init-unstable/boot/init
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
```

## Rolling back, from a separate run

Boot 2 started the generation recorded in nextboot. Going back is one word added to
the kernel command line the configuration carries: `dictyonos.rollback=1`.
Same launcher, same state disk, and the initramfs says which side of the profile
pair it took; the `boot-confirm` oneshot then records that generation as the one
that booted:

```text
[dictyonos-init] kernel cmdline: /nix/store/w8zizwq00lqgs4fiyajwl097xzlg19sb-asterinas-kernel-0.19.0/asterinas-osdk-bin.elf root=/dev/vda rw console=ttyS0 loglevel=warn earlycon panic=1 init=/nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version/boot/init configuration=/nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version dictyonos.ssh_key_type=ssh-ed25519 dictyonos.ssh_key=AAAAC3NzaC1lZDI1NTE5AAAAIGaBKW1jMG3iX2bxkMTLQDSgbQMt/9KVPYzIRKYUi4yc dictyonos.rollback=1
[dictyonos-init] configuration=/nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] root=/dev/vda
[dictyonos-init] mounted read-only system image from /dev/vda on /sysroot
[dictyonos-init] mounted writable state disk /dev/vdb on /var
[dictyonos-init] mounted a writable overlay on /nix/store (upper layer under /var)
[dictyonos-init] boot state: booted-generation=/nix/store/dictyonos-generation-2 boot-attempts=0
[dictyonos-init] boot state: nextboot=/nix/store/dictyonos-generation-2 prevboot=/nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] dictyonos.rollback=1: prevboot before nextboot
[dictyonos-init] handing off to /nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version/boot/init (from prevboot)
boot-confirm: confirmed /nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version; boot-attempts reset to 0
```

nextboot still named `/nix/store/dictyonos-generation-2` at that point, so the
machine deliberately did not start it: prevboot is the configuration the switch
kept when it recorded the newer one. `dictyonos.rollback=1` takes priority over
the automatic boot guard and does not consult `boot-attempts`. In image mode the
same flag is carried by Limine's second menu entry instead of the host command
line; see the image section below.

The host reports:

```text
==> rollback: the guest powered the machine off; QEMU exited by itself with 33 (isa-debug-exit 0x10, no timeout)
==> rollback: the initramfs chose prevboot, the generation the last switch kept
==> acceptance passed
```

## The state disk, and how each boot ended, from the host

debugfs reads the files out of it without mounting it, and the host key dropbear
presented to the ssh client is compared across the two boots. e2fsck runs with
-n, so it only looks: it reports the extended attributes Asterinas wrote for the
overlay's upper layer as damaged. See the last note. The isa-debug-exit lines are
the launcher's verdict on how QEMU ended: by itself, with status 33, because the
guest asked it to.

```text
==> waiting for sshd on 127.0.0.1:2231
==> ssh handshake succeeded; running a remote command
Warning: Permanently added '[127.0.0.1]:2231' (ED25519) to the list of known hosts.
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
@400000006b307ef5353d9614 state-sync: committing /var
@400000006b307f1336b3ee21 state-sync: committing /var
@400000006b307f31380d4aac state-sync: committing /var
== /lib/dropbear ==
     39   40700 (2)      0      0    4096 27-Dec-2026 10:57 .
     22   40755 (2)      0      0    4096 27-Dec-2026 10:57 ..
     43  100600 (1)      0      0      83 27-Dec-2026 10:57 dropbear_ed25519_host_key

==> waiting for sshd on 127.0.0.1:2231
==> ssh handshake succeeded; running a remote command
Warning: Permanently added '[127.0.0.1]:2231' (ED25519) to the list of known hosts.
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
@400000006b307f6a16d265c9 state-sync: committing /var
== /lib/dropbear ==
     39   40700 (2)      0      0    4096 27-Dec-2026 10:57 .
     22   40755 (2)      0      0    4096 27-Dec-2026 10:57 ..
     43  100600 (1)      0      0      83 27-Dec-2026 10:57 dropbear_ed25519_host_key


== dropbear host key, as a client sees it ==
both boots presented the same key:
[127.0.0.1]:2231 ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIALNrR2mIxn4MFo2ZtskjjApH1lQQ6CUsPVAfvSeGWvp

== after boot 2, read from the state disk ==
persist-early: 'early'
persist-late:  'late'
host key:      byte-identical to boot 1
==> generations: boot 2 started the configuration recorded on the state disk, not the one on the command line
```

## Boot from the self-bootable disk image (Limine + multiboot2)

`AUTO=1 nix run .#boot-image` runs the same two-boot acceptance with QEMU in
image mode: there is no `-kernel`, `-initrd` or `-append`. The whole disk image
is attached read-only as `/dev/vda`; SeaBIOS boots it, Limine 12.5.2 reads
`limine.conf` from the FAT boot partition and loads the multiboot2 kernel copy
and the initramfs. The image is built by `packages.bootImage` (`boot-image.nix`).

Boot 1, from the image, on the serial console:

```text
Booting from Hard Disk...
c
Limine 12.5.2 (x86-64, BIOS)



                         dictyonos (nextboot)
                         dictyonos (prevboot, rollback)
ARROWS Select    ENTER Boot

Booting automatically in 5...Booting automatically in 4...Booting automatically in 3...Booting automatically in 2...Booting automatically in 1...multiboot2: Loading executable `boot():/boot/kernel.elf`...
multiboot2: Loading module `boot():/boot/initrd`...
...
[dictyonos-init] kernel cmdline: root=/dev/vda2 rw console=ttyS0 loglevel=warn earlycon panic=1 init=/nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version/boot/init configuration=/nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] configuration=/nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] root=/dev/vda2
[dictyonos-init] mounted read-only system image from /dev/vda2 on /sysroot
[dictyonos-init] mounted writable state disk /dev/vdb on /var
[dictyonos-init] seeded nextboot from the system image: /nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] mounted a writable overlay on /nix/store (upper layer under /var)
[dictyonos-init] boot state: booted-generation=none boot-attempts=0
[dictyonos-init] boot state: nextboot=/nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version prevboot=none
[dictyonos-init] boot-attempts: booting unconfirmed /nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version (attempt 1)
[dictyonos-init] handing off to /nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version/boot/init (from nextboot)
```

The userspace confirmation on that boot:

```text
boot-confirm: confirmed /nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version; boot-attempts reset to 0
```

The guest's own disk check on that boot shows the root mounted from partition
2, while the state disk is still `/dev/vdb`:

```text
/dev/vda2 on / type ext2 (ro,relatime)
/dev/vdb on /nix/var type ext2 (rw,relatime)
/dev/vdb on /var type ext2 (rw,relatime)
overlay on /nix/store type overlay (rw,relatime,lowerdir=/sysroot/nix/store,upperdir=/sysroot/var/nix-store-upper,workdir=/sysroot/var/nix-store-work,uuid=on)
```

Boot 2 on the same state disk starts the generation recorded by `nextboot` and
ends with the guest's own `REBOOT-PERSISTENCE-OK`:

```text
[dictyonos-init] kernel cmdline: root=/dev/vda2 rw console=ttyS0 loglevel=warn earlycon panic=1 init=/nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version/boot/init configuration=/nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] configuration=/nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] root=/dev/vda2
[dictyonos-init] mounted read-only system image from /dev/vda2 on /sysroot
[dictyonos-init] mounted writable state disk /dev/vdb on /var
[dictyonos-init] mounted a writable overlay on /nix/store (upper layer under /var)
[dictyonos-init] boot state: booted-generation=/nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version boot-attempts=0
[dictyonos-init] boot state: nextboot=/nix/store/dictyonos-generation-2 prevboot=/nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] boot-attempts: booting unconfirmed /nix/store/dictyonos-generation-2 (attempt 1)
[dictyonos-init] handing off to /nix/store/dictyonos-generation-2/boot/init (from nextboot)
```

Its `boot-confirm` oneshot then records the generation that was selected:

```text
boot-confirm: confirmed /nix/store/dictyonos-generation-2; boot-attempts reset to 0
```

The host side passed too, including the ssh check on both boots:

```text
==> creating a 512 MiB state disk at /tmp/dictyonos-verify/image/.dictyonos-vm/state.ext2
```

Because the image's command line is baked into `limine.conf`, the launcher's
throwaway SSH key cannot be passed on it. In image mode the launcher writes the
key into `/root/.ssh/authorized_keys` on the state disk with `debugfs` before
QEMU starts; stage1 mounts that disk at `/var`, `/root` is `/var/root`, and
dropbear reads the key there (`Pubkey auth succeeded`). The image's serial log
shows the same client-visible host key on both boots.

Rolling back from the image (`AUTO=1 ROLLBACK=1 nix run .#boot-image` on the
same state disk) selects the second Limine entry; the launcher sends Down +
Enter once the menu text reaches the transcript. The kernel command line then
ends in `dictyonos.rollback=1`, and the initramfs hands off to prevboot:

```text
[dictyonos-init] kernel cmdline: root=/dev/vda2 rw console=ttyS0 loglevel=warn earlycon panic=1 init=/nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version/boot/init configuration=/nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version dictyonos.rollback=1
[dictyonos-init] configuration=/nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] root=/dev/vda2
[dictyonos-init] mounted read-only system image from /dev/vda2 on /sysroot
[dictyonos-init] mounted writable state disk /dev/vdb on /var
[dictyonos-init] mounted a writable overlay on /nix/store (upper layer under /var)
[dictyonos-init] boot state: booted-generation=/nix/store/dictyonos-generation-2 boot-attempts=0
[dictyonos-init] boot state: nextboot=/nix/store/dictyonos-generation-2 prevboot=/nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] dictyonos.rollback=1: prevboot before nextboot
[dictyonos-init] handing off to /nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version/boot/init (from prevboot)
boot-confirm: confirmed /nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version; boot-attempts reset to 0
```

and the host reports:

```text
==> seeding the ssh public key into /tmp/dictyonos-verify/image/.dictyonos-vm/state.ext2:/root/.ssh/authorized_keys
==> dictyonos (image boot: Limine + multiboot2, no host -kernel/-initrd/-append)
==> waiting for sshd on 127.0.0.1:2232
==> ssh handshake succeeded; running a remote command
==> boot 1: the guest powered the machine off; QEMU exited by itself with 33 (isa-debug-exit 0x10, no timeout)
==> waiting for sshd on 127.0.0.1:2232
==> ssh handshake succeeded; running a remote command
==> boot 2: the guest powered the machine off; QEMU exited by itself with 33 (isa-debug-exit 0x10, no timeout)
==> generations: boot 2 started the configuration recorded on the state disk, not the one on the command line
==> REBOOT-PERSISTENCE-OK
==> acceptance passed
==> boot-1 transcript: serial.log
==> boot-2 transcript: serial-boot2.log
==> host-side evidence: serial.host.log
==> seeding the ssh public key into /tmp/dictyonos-verify/image/.dictyonos-vm/state.ext2:/root/.ssh/authorized_keys
==> dictyonos (image boot: Limine + multiboot2, no host -kernel/-initrd/-append)
==> waiting for sshd on 127.0.0.1:2232
==> ssh handshake succeeded; running a remote command
==> rollback: the guest powered the machine off; QEMU exited by itself with 33 (isa-debug-exit 0x10, no timeout)
==> rollback: the initramfs chose prevboot, the generation the last switch kept
==> acceptance passed
==> boot-1 transcript: serial-rollback.log
==> host-side evidence: serial-rollback.host.log
```

## Automatic rollback after an unconfirmed boot

The `GUARD=1` runs exercise the boot guard from both boot paths. Stage1 counts
an unconfirmed boot in `/var/lib/dictyonos/boot-attempts` (bound to the candidate
path in `boot-attempts-for`); the `boot-confirm` oneshot writes
`booted-generation` after the normal runlevel and readiness probes have passed;
and a second boot after an unconfirmed attempt has to choose `prevboot`. In
direct mode (`AUTO=1 GUARD=1 nix run`) the setup boot first confirmed its own
configuration and then pointed `nextboot` at `/nix/store/dictyonos-broken-generation`,
a copy of the running configuration whose `bin/activate` prints
`dictyonos-broken-generation: activate deliberately fails` and exits 1 before
s6-rc. The initramfs output of the three boots:

Setup boot (confirmed, then switched nextboot to the broken copy):

```text
[dictyonos-init] kernel cmdline: /nix/store/w8zizwq00lqgs4fiyajwl097xzlg19sb-asterinas-kernel-0.19.0/asterinas-osdk-bin.elf root=/dev/vda rw console=ttyS0 loglevel=warn earlycon panic=1 init=/nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version/boot/init configuration=/nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version dictyonos.ssh_key_type=ssh-ed25519 dictyonos.ssh_key=AAAAC3NzaC1lZDI1NTE5AAAAIGC/hX0k5buwXiP/kZ4MLYIQFdftgcZwiPGhWrP0Blma
[dictyonos-init] configuration=/nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] root=/dev/vda
[dictyonos-init] mounted read-only system image from /dev/vda on /sysroot
[dictyonos-init] mounted writable state disk /dev/vdb on /var
[dictyonos-init] seeded nextboot from the system image: /nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] mounted a writable overlay on /nix/store (upper layer under /var)
[dictyonos-init] boot state: booted-generation=none boot-attempts=0
[dictyonos-init] boot state: nextboot=/nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version prevboot=none
[dictyonos-init] boot-attempts: booting unconfirmed /nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version (attempt 1)
[dictyonos-init] handing off to /nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version/boot/init (from nextboot)
boot-confirm: confirmed /nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version; boot-attempts reset to 0
```

The broken boot (attempt 1, no confirmation):

```text
[dictyonos-init] kernel cmdline: /nix/store/w8zizwq00lqgs4fiyajwl097xzlg19sb-asterinas-kernel-0.19.0/asterinas-osdk-bin.elf root=/dev/vda rw console=ttyS0 loglevel=warn earlycon panic=1 init=/nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version/boot/init configuration=/nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version dictyonos.ssh_key_type=ssh-ed25519 dictyonos.ssh_key=AAAAC3NzaC1lZDI1NTE5AAAAIGC/hX0k5buwXiP/kZ4MLYIQFdftgcZwiPGhWrP0Blma
[dictyonos-init] configuration=/nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] root=/dev/vda
[dictyonos-init] mounted read-only system image from /dev/vda on /sysroot
[dictyonos-init] mounted writable state disk /dev/vdb on /var
[dictyonos-init] mounted a writable overlay on /nix/store (upper layer under /var)
[dictyonos-init] boot state: booted-generation=/nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version boot-attempts=0
[dictyonos-init] boot state: nextboot=/nix/store/dictyonos-broken-generation prevboot=/nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] boot-attempts: booting unconfirmed /nix/store/dictyonos-broken-generation (attempt 1)
[dictyonos-init] handing off to /nix/store/dictyonos-broken-generation/boot/init (from nextboot)
dictyonos-broken-generation: activate deliberately fails
```

The next boot (boot-attempts=1, automatic fallback to prevboot):

```text
[dictyonos-init] kernel cmdline: /nix/store/w8zizwq00lqgs4fiyajwl097xzlg19sb-asterinas-kernel-0.19.0/asterinas-osdk-bin.elf root=/dev/vda rw console=ttyS0 loglevel=warn earlycon panic=1 init=/nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version/boot/init configuration=/nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version dictyonos.ssh_key_type=ssh-ed25519 dictyonos.ssh_key=AAAAC3NzaC1lZDI1NTE5AAAAIGC/hX0k5buwXiP/kZ4MLYIQFdftgcZwiPGhWrP0Blma
[dictyonos-init] configuration=/nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] root=/dev/vda
[dictyonos-init] mounted read-only system image from /dev/vda on /sysroot
[dictyonos-init] mounted writable state disk /dev/vdb on /var
[dictyonos-init] mounted a writable overlay on /nix/store (upper layer under /var)
[dictyonos-init] boot state: booted-generation=/nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version boot-attempts=1
[dictyonos-init] boot state: nextboot=/nix/store/dictyonos-broken-generation prevboot=/nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] boot-attempts: rolling back to prevboot (previous boot of /nix/store/dictyonos-broken-generation was not confirmed)
[dictyonos-init] boot-attempts: nextboot now points at /nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version
[dictyonos-init] handing off to /nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version/boot/init (from prevboot)
boot-confirm: confirmed /nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version; boot-attempts reset to 0
```

The host side asserts the logs and reads the state disk with debugfs after each
boot:

```text
==> waiting for sshd on 127.0.0.1:2233
==> ssh handshake succeeded; running a remote command
Warning: Permanently added '[127.0.0.1]:2233' (ED25519) to the list of known hosts.
Linux dictyonos 5.13.0 #1 SMP Thu Jan  1 00:00:00 UTC 1970 x86_64 GNU/Linux
s6-svscan
SSH-REMOTE-OK
==> guard setup: the guest powered the machine off; QEMU exited by itself with 33 (isa-debug-exit 0x10, no timeout)

== boot-guard: state after setup ==
booted-generation: /nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version
boot-attempts:     0
nextboot:          /nix/store/dictyonos-broken-generation
prevboot:          /nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version
==> guard broken boot: the broken generation failed before s6-rc, as expected
==> guard broken boot: the host stopped the failed machine

== boot-guard: state after the broken boot ==
booted-generation: /nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version
boot-attempts:     1
nextboot:          /nix/store/dictyonos-broken-generation
prevboot:          /nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version
==> waiting for sshd on 127.0.0.1:2233
==> ssh handshake succeeded; running a remote command
Warning: Permanently added '[127.0.0.1]:2233' (ED25519) to the list of known hosts.
Linux dictyonos 5.13.0 #1 SMP Thu Jan  1 00:00:00 UTC 1970 x86_64 GNU/Linux
s6-svscan
SSH-REMOTE-OK
==> guard rollback: the guest powered the machine off; QEMU exited by itself with 33 (isa-debug-exit 0x10, no timeout)

== boot-guard: state after the automatic rollback boot ==
booted-generation: /nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version
boot-attempts:     0
nextboot:          /nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version
prevboot:          /nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version
==> boot-guard: unconfirmed nextboot booted once, then automatically rolled back to prevboot
```

The image-mode run (`AUTO=1 GUARD=1 nix run .#boot-image`) starts from its own
fresh state disk and produces the same three-boot result; its host log records:

```text
==> waiting for sshd on 127.0.0.1:2234
==> ssh handshake succeeded; running a remote command
Warning: Permanently added '[127.0.0.1]:2234' (ED25519) to the list of known hosts.
Linux dictyonos 5.13.0 #1 SMP Thu Jan  1 00:00:00 UTC 1970 x86_64 GNU/Linux
s6-svscan
SSH-REMOTE-OK
==> guard setup: the guest powered the machine off; QEMU exited by itself with 33 (isa-debug-exit 0x10, no timeout)

== boot-guard: state after setup ==
booted-generation: /nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version
boot-attempts:     0
nextboot:          /nix/store/dictyonos-broken-generation
prevboot:          /nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version
==> guard broken boot: the broken generation failed before s6-rc, as expected
==> guard broken boot: the host stopped the failed machine

== boot-guard: state after the broken boot ==
booted-generation: /nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version
boot-attempts:     1
nextboot:          /nix/store/dictyonos-broken-generation
prevboot:          /nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version
==> waiting for sshd on 127.0.0.1:2234
==> ssh handshake succeeded; running a remote command
Warning: Permanently added '[127.0.0.1]:2234' (ED25519) to the list of known hosts.
Linux dictyonos 5.13.0 #1 SMP Thu Jan  1 00:00:00 UTC 1970 x86_64 GNU/Linux
s6-svscan
SSH-REMOTE-OK
==> guard rollback: the guest powered the machine off; QEMU exited by itself with 33 (isa-debug-exit 0x10, no timeout)

== boot-guard: state after the automatic rollback boot ==
booted-generation: /nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version
boot-attempts:     0
nextboot:          /nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version
prevboot:          /nix/store/90i3hha8qb25w79wvbbqx5yr7ik494l0-six-system-dictyonos-unknown-nixpkgs-version
==> boot-guard: unconfirmed nextboot booted once, then automatically rolled back to prevboot
```

## What this demonstrates

| check | result |
| --- | --- |
| kernel identity | `uname -a` reports Linux dictyonos 5.13.0 ... x86_64 GNU/Linux; `/proc/version` names dictyonos@builder and rustc 1.102.0-nightly |
| build metadata redacted | the user and host name recorded in the payload are dictyonos and builder, not those of the machine it was built on |
| PID 1 | `/proc/1/comm` is `s6-svscan`, and `/proc/1/exe` resolves into `/nix/store/...-s6-2.12.0.4/bin/s6-svscan` |
| no systemd anywhere | ps lists s6 supervisors only, and the closure contains no systemd, dbus or polkit |
| sixos activation completed | `/run/s6-rc` exists, which only happens if the sixos bin/activate ran all the way to s6-rc-init |
| service supervision | s6-svstat reports ssh, ssh-log, lix-daemon, lix-daemon-log, `state-sync` and s6rc-oneshot-runner up, each with its own s6-log |
| read-only system disk | mount shows `/dev/vda on / type ext2 (ro,relatime)` in direct mode and `/dev/vda2 on / type ext2 (ro,relatime)` in image mode; the running system never writes to it |
| writable state disk | `/dev/vdb on /var type ext2 (rw,relatime)`, with `/nix/var` bound onto it |
| a writable store on a read-only root | /nix/store is an overlay mount: the system disk is the lower layer and `/var/nix-store-upper`, which lives on the state disk, is the upper one |
| state disk really persists | the host finds `/persist-early` and /persist-late inside `state.ext2`; `/var/persist-late` was never synced by the shell; the `state-sync` timer committed it |
| the persistence survives a reboot | boot 2 reads early and late back from the same disk, with a fresh kernel and an empty page cache |
| the ssh host key survives a reboot | both boots present the same client-visible key, and the key file dumped from the disk is byte-identical across them |
| Lix is the package manager | `nix --version` reports `nix (Lix, like Nix) 2.94.2` |
| Lix runs, and the guest can build | `nix eval --expr '1 + 1'` prints 2, `nix store add-file` adds an object to the store, and a real `nix build` produces /nix/store/...-dictyonos-build-test |
| what the guest built survives a reboot | boot 2 finds the added file and the built path again, with the same contents |
| poweroff is a real poweroff | both boots end with `poweroff -f`, and QEMU exits by itself with status 33 (`isa-debug-exit 0x10`): no TIMEOUT, no halted-CPU machine to kill |
| a generation can be selected | boot 1 runs dictyonos-switch, which writes nextboot/prevboot on the state disk; boot 2 starts that configuration and its boot-confirm oneshot records /nix/store/dictyonos-generation-2, not the one on its kernel command line |
| ssh | a real handshake from the host succeeds on both boots and runs `uname -a` and cat `/proc/1/comm` through it |
| ssh authentication | dropbear records `Pubkey auth succeeded` for 'root'; the launcher's throwaway key is handed over on the kernel command line in direct mode and seeded into the state disk's `/root/.ssh/authorized_keys` in image mode |
| the image boots without a host kernel | image mode passes no `-kernel`, `-initrd` or `-append`; the serial log goes SeaBIOS -> `Limine 12.5.2 (x86-64, BIOS)` -> the two-entry menu -> `multiboot2: Loading executable boot():/boot/kernel.elf` |
| the image root is partition 2 | stage1 logs `root=/dev/vda2` and `mounted read-only system image from /dev/vda2 on /sysroot`; the guest's mount shows `/dev/vda2 on / type ext2 (ro,relatime)` |
| image generation selection and persistence | the image-mode two-boot run starts the nextboot generation on boot 2 and reports `REBOOT-PERSISTENCE-OK` and `acceptance passed` |
| image rollback works | `AUTO=1 ROLLBACK=1 nix run .#boot-image` picks Limine's prevboot entry, the kernel command line ends in `dictyonos.rollback=1`, and the initramfs hands off to prevboot |
| boot confirmation | `boot-confirm` verifies `state-sync` is up, pings `lix-daemon` over `/nix/var/nix/daemon-socket/socket` (`nix store ping --store daemon`) and evaluates `1 + 1` (2), probes dropbear's TCP `SSH-2.0-` banner on `127.0.0.1:22`, and atomically writes `booted-generation` and resets `boot-attempts` to 0 on `/var/lib/dictyonos` |
| automatic rollback | the `GUARD=1` three-boot regression boots a deliberately broken `nextboot` once (`boot-attempts ... attempt 1`) with no confirmation, then the next boot logs `boot-attempts: rolling back to prevboot`, rewrites `nextboot`, confirms `prevboot`, passes ssh and reports `BOOT-GUARD-OK`; direct and image modes both pass |

## Notes

* Asterinas logs one `Unimplemented syscall number: 334` (`rseq`) per process start,
  and s6 reports a few unsupported `MSG_*`/`SA_*` flags. Those lines are elided from
  the transcript above to keep it readable.
* Each step is typed with a quoted marker (echo DICTYONOS-OK-"07"), so the
  console's echo of the command line cannot be mistaken for the step's answer.
  The transcript shows both, in order.
* The direct capture used `EPHEMERAL=1`, so boot 1 starts from a freshly created
  512 MiB state disk; without it both boots reuse whatever `state.ext2` is
  already there. The image capture used `EPHEMERAL=1` in a separate working
  directory for the same reason, and its rollback run reused that directory's
  state disk. The two `GUARD=1` captures used fresh state disks in separate
  `guard-direct` and `guard-image` directories: the regression deliberately
  walks through a first boot, so it must not inherit state from an earlier run.
* The acceptance no longer uses a system-wide sync: the guest asks only for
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
  `boot-attempts` and `boot-candidate`. Stage1 exports `init` and
  `configuration` before `switch_root`, so s6-linux-init's environment dump at
  `/run/boot` makes `rc.init` activate the generation stage1 selected rather
  than the configuration baked into the kernel command line of the boot entry.
* In image mode Limine's menu waits 5 seconds on the serial console before
  booting entry 1 (`dictyonos (nextboot)`); the capture's rollback run sends
  Down + Enter as soon as the menu text appears, before the timeout. The
  interactive equivalent is picking `dictyonos (prevboot, rollback)` in that
  menu. The image is attached modern-only virtio-blk on purpose: Asterinas
  misidentifies transitional virtio devices (see gotcha 16 in [README.md](README.md)).
* `poweroff -f` is a real poweroff. Asterinas has no ACPI, so the kernel writes 0x10
  to QEMU's isa-debug-exit port (iobase 0xf4) and QEMU exits by itself with
  status 33; the launcher reports that instead of waiting for TIMEOUT, and no
  Halting the machine line appears anywhere. The burst of writeback ERROR lines
  after `poweroff -f` is the read-only-disk limitation: busybox's poweroff asks
  the system disk for one last sync, and the disk refuses every write.
