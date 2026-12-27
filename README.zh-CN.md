# dictyonos

[**English**](README.md) | [简体中文](README.zh-CN.md)

<p align="center">
  <img src="assets/logo.png" alt="" width="200">
</p>

这是一个能启动的 QEMU 虚拟机，把三个上游项目拼在一起：

| 层 | 上游 | 作用 |
| --- | --- | --- |
| 内核 | [Asterinas](https://github.com/asterinas/asterinas) | Safe-Rust 框架内核，兼容 Linux ABI |
| init 与用户空间 | [sixos](https://codeberg.org/amjoseph/sixos) + [infuse.nix](https://codeberg.org/amjoseph/infuse.nix) | 用 `s6` / `s6-rc` 代替 systemd，用 infuse 组合子代替 NixOS 模块系统 |
| 包管理器 | [Lix](https://lix.systems/) | 系统默认的 `nix` |

`nix run` 会把上面这些从源码构建出来并启动。你会拿到串口控制台上的 root shell、
作为 PID 1 的 `s6-svscan`，以及监听 22 端口的 dropbear。虚拟机里的 `nix` 就是 Lix，
而且 `/nix/store` 可写：可以构建，可以往里加 store path，重启之后它们还在。

三个上游仓库都没有被改动。这个仓库只是胶水：一些 Nix 表达式、一个早期启动的 shell
脚本、一个启动脚本。

## 为什么是这套组合

**这是一个概念验证，不是发行版。** 它只想回答一个很窄的问题：三个各自独立演化的项目，
能不能在不 fork 任何一个的前提下拼成一台能启动的系统？目前的答案是「在 QEMU 里可以」。
这里没有安装器、没有升级路径、没有安全响应流程，也不声称可以上生产。少数代码只是因为
上游还没长出对应功能才存在，每一处都在原地写了注释；下面的「踩过的上游坑」实际上就是
给这些上游的待办清单。

让这个实验保持在可控范围内的办法，是把胶水做薄：Asterinas、sixos、infuse.nix、Lix 都按
固定 revision 使用，一处也不打补丁。那为什么是这三个？不是因为它们各自有趣，而是因为
它们能互相补位。

### 可信基足够小，关键位置有内存安全

传统 Linux 系统把大量代码放进了危险位置：几千万行的 C 内核，再加上 `systemd`、`udev`、
原始 `nix-daemon` 这类特权守护进程。这里的内核是 Asterinas 的 framekernel，它把 `unsafe`
限制在一小块 OSTD 里，于是驱动和内核服务都用 Safe Rust 写；内核之上，`s6-svscan` 只用
`fork`/`exec`、管道和信号来管进程，`s6-rc` 读的是构建期编译好的数据库，运行时不解析配置、
也不跟谁走总线。

说「内存安全的发行版」就过头了：busybox、`s6`、dropbear、Lix 都不是内存安全的，而且以
root 运行。准确一点的说法是：最庞大的那个特权组件，也就是内核，恰好是内存安全的。给个
量级：内核体积 19.9 MB，Nix closure 就是它自己；用户空间 closure 985.3 MB，装进 596 MiB
的镜像。

### 从包到服务只有一套心智模型

NixOS 身上有一道缝。包是普通函数，`callPackage`、overlay、`overrideAttrs` 都在这一侧；
服务却在另一侧，走一套自己的求值模型，最后变成状态机各异的 systemd unit。一套系统里
两套心智模型，代价是每次 rebuild 都要算的那棵全局选项树。

sixos 把这道缝去掉了：服务*就是*一个 derivation，target*就是*一个 bundle，两者都用普通
Nix 加 `infuse.nix` 组合子拼起来，整张图在构建期编译成 `s6-rc` 数据库。这个仓库的
`default.nix` 不到五百行，机器上跑的所有服务、包括它们之间的顺序，全在里面，没有模块系统，
也没有 `config`/`mkIf` 那层绕。项目做到这个体量，整个系统放在一个文件里还端得住，而且
构建要么产出一张自洽的图，要么直接失败。

### 年轻内核和它的用户空间之间阻抗很低

systemd 的问题不只是大，它和 Linux 特有的行为缠在一起：cgroup 层级、mount 传播、netlink
和 udev 事件、一长串系统调用和伪文件系统。要把这些补到能让 systemd 跑起来，对一个 Linux
ABI 还在生长中的内核来说是沉重的负担，而这恰恰是 Asterinas 本来就得背的负担。

`s6` 要的东西很少：`fork`、`exec`、信号、管道、文件描述符。它的监督树自上而下都由正交的
POSIX 原语搭成。契合程度还不错：在一个没有 `rseq`、没有 netlink、没有 ACPI（关机是靠写
QEMU 的 `isa-debug-exit` 端口实现的）、`kexec` 也用不了的内核上，这里的服务集在虚拟机
时间里大约一秒内就全部起来了。Asterinas 确实有
缺口，但缺口很浅、也能数得清，比如它绑不了 IPv4 通配地址（坑 8），这比一个走到启动中途
就卡住的服务管理器要好得多。

### 作为 microVM 与机密计算的基底是说得通的

这个方向上的东西这里一样都没实现，所以请把它当作「为什么值得关心这套栈的形状」的理由，
而不是功能。一个 `unsafe` 面小到可以审计、将来也许可以形式化验证的内核，正是机密计算
客户机（Intel TDX、AMD SEV-SNP）该有的可信基，因为客户机内核本身也是被度量和证明的一部分。
一棵由 `fork`/`exec` 和信号搭起来、没有守护进程总线、也没有解释型配置的监督树，给的正是
serverless microVM 被评判时看的那个短而确定的冷启动。而内容寻址的 closure，就是一台
不可变节点说明自己正在跑什么的方式。把这些和只读系统镜像、一小块可写状态盘放在一起，
一台用完即弃、可度量的客户机的形状已经能看见了。

## 启动流程

有两条路，内核、initramfs 和根文件系统是同一份：

* **直接内核启动**（默认，`nix run`）：QEMU 通过 `-kernel` 拿到内核、`-initrd` 拿到 initramfs，
  根文件系统是挂在 `/dev/vda` 上的只读 ext2 盘。全程不用 bootloader。
* **可启动镜像**（`nix run .#boot-image`）：QEMU 只拿到一个原始磁盘镜像。SeaBIOS 从镜像的
  FAT 启动分区启动 Limine，Limine 读 `limine.conf`，加载内核的多启动（multiboot2）副本和
  initramfs，并传入带 `root=/dev/vda2` 的命令行；随后 stage1 把同一镜像的第 2 个分区挂成
  只读根。镜像由 `packages.bootImage` 构建（见下文）。

```
QEMU  direct: -kernel + -initrd + -append, read-only vda + rw vdb    不用 GRUB，不用 kexec
  or  image : raw disk as read-only vda (p1 FAT boot, p2 ext2 root); no -kernel
  |  image path: SeaBIOS -> Limine (BIOS) -> multiboot2 -> the same kernel and initrd
  v
Asterinas 内核
  |  解开 initramfs.cpio.gz，以 PID 1 运行 /init
  v
[dictyonos-init]                                 initramfs.nix + stage1-init.sh
  |  mount proc / sys / devtmpfs，链接 /dev/ptmx
  |  mount -t ext2 -o ro <root=> -> /sysroot     /dev/vda（直接）或 /dev/vda2（镜像）：configuration + store
  |  mount -t ext2 -o rw /dev/vdb -> /var        可写状态盘
  |  bind /var/nix-var 到 /nix/var               nextboot/prevboot 就住在这里
  |  overlay /nix/store：lower = vda，upper = /var/nix-store-upper
  |  读 /var/lib/dictyonos：booted-generation、boot-attempts、
  |    boot-attempts-for、boot-candidate（boot guard）
  |  选一个 configuration：带 dictyonos.rollback=1 时依次 prevboot、
  |    booted-generation、nextboot；否则 nextboot 可用就用它，再退回
  |    /proc/cmdline 的 configuration=（可用 = /nix/store 下、无 ..、有
  |    boot/init 且 bin/activate 可执行）。未确认的候选只尝试一次；下一次启动按
  |    prevboot -> booted-generation -> configuration= 回退，并先原子改写
  |    nextboot 再清计数
  |  把选中的 generation 记进 boot-candidate；导出 init= 和 configuration=，
  |    让 rc.init 激活它
  |  mount --move /proc /sys /dev 进 /sysroot
  |  switch_root /sysroot <选中的>/boot/init
  v
s6-linux-init                                    挂载 tmpfs /run，解开自己的 cpio，
  |                                              把内核环境（含选中的 init/configuration）导出到 /run/boot
  v
s6-svscan                                        长期存活的 PID 1
  |  rc.init -> <选中的>/bin/activate -> s6-rc-init + s6-rc change default
  v
s6-rc 服务：set-hostname、mounts.{proc,sys,dev.pts,dev.shm,tmp,""}、net-dhcp、
            state-sync、lix-daemon(+log)、ssh(+log)、boot-confirm
  + ttyS0 上的 s6-linux-init-early-getty          交互式 root shell
```

### 为什么不用 ownerboot / kexec？

sixos 平时通过 `ownerboot` 启动，用 `kexec` 把新系统交给内核。Asterinas 没实现 `kexec`，
这条路走不通。这里的做法是把 sixos 的 *configuration closure*（也就是 `mkConfiguration`
产出、平时喂给 kexec 的那个 derivation）直接当作根文件系统，用 QEMU 的直接内核启动来
引导（默认），或者从自启动磁盘镜像引导——镜像里的 Limine multiboot2 条目跑的是同一个
内核和 initramfs。两条路都不用 kexec，镜像这条路需要坑 15 里说的内核副本补丁。sixos
本身没有动：它自己的 `boot/kernel-params` 文件本来就提供 `configuration=` 参数，
`rc.init` 认识它。

## 目录结构

```
flake.nix                      inputs、packages、apps
default.nix                    sixos site + Lix 系统 profile + 内核/initramfs 接线
kernel.nix                     Asterinas 内核，做成纯 derivation
vendor.nix                     cargo vendor 这个 FOD，以及离线的 .cargo/config.toml
initramfs.nix                  构建 stage-1 cpio.gz（静态 busybox + /init）
stage1-init.sh                 stage-1 的 /init 本体
rootfs.nix                     产出 rootfs.ext2 的纯 derivation
boot-image.nix                 组装自启动磁盘镜像（Limine + multiboot2 + rootfs）
scripts/run-vm.sh              在 QEMU 里启动产物
scripts/make-bootable-image.sh 构建 packages.bootImage 并打印镜像路径
scripts/patch-boot-kernel.py   给镜像里那份内核副本打补丁供 Limine 使用
scripts/dictyonos-switch       记录下一次启动用哪一份 configuration
scripts/merge-cargo-locks.py   合并构建需要的三个 Cargo.lock
scripts/vendor-git-deps.py     把已 vendor 的 git 依赖改写成 path 依赖
```

## 快速开始

```sh
git clone https://github.com/LinTrau/dictyonos
cd dictyonos
nix run                       # 构建内核 + initramfs + rootfs，然后启动 QEMU
```

想改为启动自启动磁盘镜像，构建并启动 `packages.bootImage`：

```sh
nix run .#boot-image          # SeaBIOS -> Limine -> multiboot2；宿主机不传 -kernel
```

安装、升级、回滚和救援的完整说明见 [docs/INSTALL.md](docs/INSTALL.md)。

没有缓存时，第一次构建会编译 Asterinas 内核、从源码构建 Lix（坑 13），再打包出 596 MiB
的 ext2 镜像，全都发生在 Nix sandbox 里，给它几分钟。CI 会把这些产物推到
[`dictyonos.cachix.org`](https://dictyonos.cachix.org)，flake 在 `nixConfig` 里声明了它，
所以信任 flake 配置的机器直接 substitute：

```sh
nix run --accept-flake-config
```

不在 `accept-flake-config` 打开时 Nix 会忽略 flake 的 `nixConfig`（会有提示），所以缓存
是「你同意才用」，而不是 flake 能强塞给你。多用户安装且你不是 trusted user 时，Nix 还不肯
从 flake 里接收签名公钥，那就用 root 把
`dictyonos.cachix.org-1:IRpGeZZJpVtQ7uPSCYKHbhz012v62JVyFwFH5ZSbSh8=` 加进
`/etc/nix/nix.conf` 的 `trusted-public-keys`。

之后：

```sh
ssh -i .dictyonos-vm/id_ed25519 -p 2222 root@127.0.0.1    # 密钥由启动脚本生成
```

虚拟机里的 store 可写，所以可以直接在里面构建：

```sh
nix build --no-link --print-out-paths --expr 'derivation { name = "hi";
  system = "x86_64-linux"; builder = "/bin/sh"; args = [ "-c" "echo hi > $out" ]; }'
```

### Flake 输出（`x86_64-linux`）

| 输出 | 内容 |
| --- | --- |
| `packages.default` / `packages.rootfs` | 标准 ext2 根文件系统镜像（ssh + Lix daemon + DHCP） |
| `packages.rootfs-minimal` | 纯串口的 ext2 镜像：没有 ssh、DHCP、Lix 和 iproute2（395 MiB，对比 596 MiB） |
| `packages.rootfs-dev` | 标准镜像再加上 `PATH` 里的 GNU 用户态工具（bash、coreutils、grep、tar、gzip、curl） |
| `packages.kernel` | Asterinas 内核 ELF（`asterinas-osdk-bin.elf`） |
| `packages.system-minimal` / `packages.system-dev` | 这两个 profile 对应的 sixos configuration |
| `packages.system` | sixos 顶层 configuration derivation |
| `packages.initramfs` | stage-1 `initramfs.cpio.gz` |
| `packages.bootImage` | 默认 661 MiB 原始磁盘镜像：MBR、动态调整大小的 FAT32 启动分区（最小 64 MiB，默认构建正好 64 MiB，内含 Limine + multiboot2 内核副本 + initrd），以及作为第 2 分区的 ext2 rootfs |
| `apps.default` | 一次性 QEMU 启动脚本 |
| `apps.boot-image` | 同一个启动脚本的镜像模式：挂接镜像，不传 `-kernel`/`-initrd`/`-append` |
| `devShells.kernel` | Asterinas 工具链（Rust nightly + OSDK 前置依赖） |

### 运行虚拟机

```sh
nix run                                  # 交互式串口控制台
AUTO=1 nix run                           # 跑验收：启动两次，然后退出
AUTO=1 BOOT2=0 nix run                   # 只跑两次启动里的第一次
AUTO=1 GUARD=1 nix run                   # 自动回滚回归测试，直接启动
EPHEMERAL=1 nix run                      # 先把状态盘丢掉
NET=0 nix run                            # 不带网卡启动（也没有 ssh）
SSH_PORT=2200 nix run                    # 转发到别的宿主端口
TIMEOUT=300 nix run                      # N 秒后放弃
MEM=16G SMP=4 nix run                    # 给更多资源
nix run .#boot-image                     # 交互式，从磁盘镜像启动
AUTO=1 nix run .#boot-image             # 同一套验收，从镜像启动
AUTO=1 GUARD=1 nix run .#boot-image     # 自动回滚回归测试，镜像启动
DICTYONOS_BOOT_IMAGE=img ./scripts/run-vm.sh   # 启动已有磁盘镜像
```

常用的环境变量：`DICTYONOS_KERNEL_ELF`、`DICTYONOS_ROOTFS`、`DICTYONOS_INITRAMFS`、
`DICTYONOS_CONFIG`、`DICTYONOS_STATE`、`DICTYONOS_WORKDIR`、`DICTYONOS_BOOT_IMAGE`（别名 `IMAGE`）、`CMDLINE`、`NET`、`MEM`、
`SMP`、`CPU`、`TIMEOUT`、`QEMU_BIN`、`ENABLE_KVM`、`AUTO`、`AUTO_WAIT`、`BOOT2`、`GUARD`、`GUARD_FAIL_WAIT`、`GUARD_BROKEN_SETTLE`、
`STEP_WAIT`、`HALT_WAIT`、`EPHEMERAL`、`ROLLBACK`、`SERIAL_LOG`、`SERIAL_LOG_BOOT2`、`SERIAL_LOG_HOST`、`SERIAL_LOG_GUARD_SETUP`、
`SERIAL_LOG_GUARD_BROKEN`、`SERIAL_LOG_GUARD_ROLLBACK`、`SSH_KEY`、`SSH_PORT`、`SSH_BIND`、`SSH_WAIT`。

调试时 `CMDLINE` 很好用：往里追加 `loglevel=info` 就能恢复 Asterinas 的逐系统调用日志。
它只对直接启动生效；镜像模式会打印警告并忽略它，因为镜像的命令行写在 `limine.conf` 里。
默认仍是直接启动。镜像模式下，启动脚本改为把一次性 SSH 公钥写进状态盘的
`/root/.ssh/authorized_keys`，不再走命令行；`AUTO=1 ROLLBACK=1` 会让启动脚本选择
`dictyonos (prevboot, rollback)` 这个 Limine 菜单项（第 2 项），而不是往宿主机命令行追加
`dictyonos.rollback=1`。镜像模式的交互式启动里，请自己在 Limine 菜单的 5 秒超时内选中这一项。

`SSH_BIND`（默认 `127.0.0.1`）是 QEMU 用户态端口转发绑定的宿主地址，也是所有宿主侧探测
（端口占用检查、ssh、`ssh-keyscan`、停机检查）连接用的地址，因此默认不会把客户机的 root
SSH 暴露到局域网。它接受 IPv4 地址或主机名，拒绝 IPv6 字面量；`SSH_BIND=0.0.0.0` 会绑定
宿主所有接口，但探测仍然连 `127.0.0.1`。当 `NET` 不为 0 时，端口占用检查发生在创建或清空
状态盘之前（也早于镜像模式写入密钥），所以端口冲突不会破坏已有状态盘。直接启动模式下，
`ROLLBACK=1` 是往启动器命令追加 `dictyonos.rollback=1` 的简写。

### 两块盘

`/dev/vda` 是系统镜像，以 `readonly=on` 挂上。直接模式下它整块就是 ext2 rootfs；镜像模式下
它是原始磁盘镜像，带一个按启动负载动态调整大小的 FAT32 启动分区（p1 从 1 MiB 开始；
25% 余量加 8 MiB，向上取整到 MiB，最小 64 MiB，所以默认构建是 64 MiB、p1 结束于 65 MiB）
和作为第 2 分区的 ext2 rootfs（p2），stage1 按 `root=` 指示挂设备（直接模式 `/dev/vda`，
镜像模式 `/dev/vda2`）。
它是内容寻址、可以共享的产物，理想情况下谁都不该往里写。但有一个目录绕不开：`/nix/store`
是 Lix 存放一切构建和下载结果的地方，一个不能写的 store 会让虚拟机退化成只读电器。
所以 stage1 在那里挂了一层 overlayfs：
`/dev/vda` 里的 store（镜像模式下是第 2 分区）是下层，`/var/nix-store-upper`（位于下面说的状态盘上）是上层。
虚拟机里的 `nix store add-file` 和 `nix build` 都落在上层，`/dev/vda` 上的其他东西保持
只读。如果这层挂载失败，stage1 退回只读 bind mount，在控制台上说一声，然后照常启动。

`/dev/vdb` 是一块 512 MiB 的 ext2 状态盘，第一次运行时创建在
`${DICTYONOS_WORKDIR:-$PWD/.dictyonos-vm}/state.ext2`，之后重复使用；`EPHEMERAL=1` 会把它
换成一块全新的。stage1 把它接到 `/var` 上，再把 `/var/nix-var` bind 到 `/nix/var`，这样
Lix 的数据库、profile 和守护进程 socket 才有地方住。store 的上层和它共用这块盘，这也是
虚拟机里能构建多少东西的实际上限。`.dictyonos-vm/` 之外什么都不碰。

Asterinas 自己从不回写脏页（坑 11），所以有一个小小的 `state-sync` 服务每 30 秒用 `sync -f`
把 `/var` 落盘。状态盘能重复使用就是靠它：没有它，虚拟机一死盘上的内容就没了。

### 切换代际

镜像里只带一份 configuration，stage1 靠内核命令行上的 `configuration=` 找到它。状态盘
可以另存一个选择：stage1 在退回命令行之前，会先读 `/nix/var/nix/profiles/nextboot`（它
在 `/dev/vdb` 上），所以记在那里的 configuration 决定下一次启动。

`dictyonos-switch` 就是用来记它的，并挑选回滚目标：有已确认的 `booted-generation` 就取它，
否则取正在运行的 `/run/current-system`，再否则取当前的 `nextboot`。它还会重置
`boot-attempts`（并删除 `boot-attempts-for`），让新选择从干净的一次尝试开始：

```sh
dictyonos-switch /nix/store/<新的-configuration>
# next boot: /nix/store/<新的-configuration>
# go back : boot with dictyonos.rollback=1 (/nix/store/<之前那份>)
```

在内核命令行上加 `dictyonos.rollback=1` 启动，就会改从 `prevboot` 起（`prevboot` 不可用时
依次退回 `booted-generation`、`nextboot`、命令行上的 configuration）。实际做法是把
整条命令行交给启动器，因为命令行是启动器写进去的：

```sh
CONFIG="$(nix build --no-link --print-out-paths .#system)"
CMDLINE="$(cat "$CONFIG/boot/kernel-params") dictyonos.rollback=1" nix run
```

只有位于 `/nix/store` 下、不含 `..`、并且 `boot/init` 存在且 `bin/activate` 可执行的路径
才是可用候选；别的镜像留下的 profile 会被跳过，而不是把启动卡死。切换不是热切换：
现在什么都不会重启，虚拟机会一直跑着它启动时的那一代，直到下次重启。

自动回滚依赖状态盘 `/var/lib/dictyonos` 里的几个文件：`booted-generation` 记录启动
已被确认的 configuration，`boot-attempts` 统计被选中的候选 generation 已经启动了几次
却仍未获确认，`boot-attempts-for` 记录这个计数属于哪个候选，`boot-candidate` 是本次
启动 stage1 选中的路径。stage1 的候选在 `nextboot` 可用时就是 `nextboot`，否则是命令行上的
`configuration=`。已确认的候选（等于 `booted-generation`）永远不会被计数，并会清掉残留的
计数。若候选与 `boot-attempts-for` 不同且计数非 0，stage1 会先重置计数再解释它。否则这个
候选只给一次机会：stage1 在交接前把 `boot-attempts=1` 和
`boot-attempts-for=<candidate>` 原子落盘。如果那次启动始终到不了 `boot-confirm`，下一次
启动会看到候选仍未确认、而计数已经是 1，打印
`boot-attempts: rolling back to prevboot`，并退回 `prevboot`；如果 `prevboot` 缺失或
不可用，再依次尝试已确认的 `booted-generation` 和内核命令行上的 `configuration=`（镜像
模式下就是镜像自带的那份）。在清掉 `boot-attempts` 之前，它先把 `nextboot` 原子改写到
回退目标，所以中途断电不会留下「坏的那个仍被选中、计数却是 0」的状态；如果这次改写失败，
计数会保留，下次启动继续重试回滚。如果不存在与候选不同的可用回退目标（例如全新状态盘的
候选本来就是镜像自带 configuration），stage1 会继续重试当前候选并记录这一点。也就是说，
自动回滚发生在一次未确认尝试之后的紧接着那次启动，而不是失败两次之后。

`boot-confirm` 这个 oneshot 排在 `state-sync`、`lix-daemon` 和 `ssh` 之后。它读取
`boot-candidate`（缺失时退回读取 `/run/current-system`），校验它是 `/nix/store` 下的路径、
不含 `..`、有 `boot/init`、`bin/activate` 可执行，并且 `/run/current-system` 已存在；然后
只有等依赖真正就绪才确认：`state-sync` 处于 up；有 Lix 时最多等 30 秒让 `lix-daemon`
进入 up、socket 存在并能应答 `nix store ping --store daemon`（5 秒超时），再在 10 秒超时
下跑 `nix eval --expr '1 + 1'` 并要求输出 `2`；有 ssh 时 `sshRun` 在主机密钥准备和等待
IPv4 之后原子写出 `/run/dropbear.ready`，`boot-confirm` 最多等 120 秒拿到该标记、`ssh`
服务为 up、进程名为 `dropbear`，以及一次以 `SSH-2.0-` 开头的回环 TCP 握手。整个 oneshot
的 `timeout-up` 预算是 180 秒（30 + 10 + 120）。这些都通过后，它把候选写进
`booted-generation`、把 `boot-attempts` 归零、删除 `boot-attempts-for`，并提交 `/var`。

`dictyonos.rollback=1` 仍然可用，而且优先级更高：它不参考 boot guard，依次尝试
`prevboot`、已确认的 `booted-generation`、`nextboot`，最后是命令行上的 `configuration=`；
随后确认 oneshot 会把实际选中的那一代记为已启动的 generation。stage1 会把选中路径写进
`boot-candidate`，并在 `switch_root` 前导出 `init` 和 `configuration`，所以
s6-linux-init 导出到 `/run/boot` 的环境会让 `rc.init` 激活选中的配置，而不是内核命令行里
写死的那份。

### 不用 flakes

`default.nix` 和 `rootfs.nix` 的每一个来源都是显式参数，所以 `nix-build` 也能用。实际上
flake 才是被支持的入口。

## 内核推导式

`cargo osdk build` 平时是要联网的：它在构建期解析 crates.io 和 `git` 依赖。
`packages.kernel`（`kernel.nix`）把整套东西变成纯 derivation，所以一份全新的 checkout
真的只需要一次 `nix build`：

* **所有依赖都提前 vendor 好。** Asterinas 用 `-Zbuild-std` 构建，所以有三个 lock 文件
  要管：Asterinas 树里的 `Cargo.lock`、`osdk/Cargo.lock`，以及 rust-src 自带的
  `library/Cargo.lock`。`scripts/merge-cargo-locks.py` 把它们的 `[[package]]` 块合成一个
  lock 文件，并按 `(name, version, source)` 去重（前序里没有 `source` 的 workspace 本地条目
  不会覆盖后面同名同版本的外部 crate）；`rustPlatform.fetchCargoVendor` 再把它变成固定输出
  derivation（`vendor.nix`），离线用的 `.cargo/config.toml` 也一并生成。
* **git 依赖改成了 path 依赖。** `scripts/vendor-git-deps.py` 把 `Cargo.toml` 里任何
  `git = ...` 且 crate 存在于 vendor 树（`source-git-*` 目录）的依赖改写为 `path = ...`：
  重命名的依赖按 `package = "..."` 的名字匹配，也能处理跨多行、`rev`/`tag`/`branch` 出现在
  任意位置（包括最后一项）的写法，并把该钉点剥掉。cargo 在没有 lock 文件时拒绝解析被替换
  过的 git source，而 `cargo-osdk` 每次构建都会重新生成它的基础 crate（全新的 workspace，
  没有 lock）。也正是这些 vendor 进来的 crate，让 `kernel.nix` 需要复制它们并放宽其中的
  `#![deny(missing_docs)]`（例如 `smoltcp`）：cargo 只对非 path 依赖传
  `--cap-lints=allow`。
* **构建跑在 Asterinas 自己的包集里**，并且应用了它的 overlay：配套的 Rust nightly、以及
  内核要嵌入的预编译 Linux vDSO（`VDSO_LIBRARY_DIR`）都从那里来。构建时打开了
  `OSDK_LOCAL_DEV=1`，这样 `cargo-osdk` 在同一棵树里构建并使用，吐出的路径对这个构建
  仍然有效。

**只要改了任何一个 lock 文件，就必须重新固定 vendor hash。** 固定输出 derivation 的
store path 只由 hash 和名字决定，所以 `vendor.nix` 里过期的 `vendorHash` 会静默复用旧的
vendor 树。重新取值的方法：把 hash 改成 `sha256-AAAA...` 然后构建，从报错里的 `got:`
抄回真值。

### 隐私：脱敏过的构建元数据

Asterinas 会把编译时的用户名和主机名写进 `/proc/version`。`cargo-osdk` 为它拉起的 `cargo`
子进程用 `whoami` 设置 `OSDK_BUILD_USERNAME` / `OSDK_BUILD_HOSTNAME`，所以不改上游的唯一
办法是放一个更早出现在 `PATH` 上的 `cargo` shim。`kernel.nix` 就装了这么一个，产物永远
是这样的：

```
Linux version 5.13.0 (dictyonos@builder) (rustc ...) #1 SMP ...
```

如果编译用户或主机名漏了出来，构建会直接失败。这个 shim 还把工具链和 vendor 的 store path
从 ELF 的调试信息里重映射出去：不然 Nix 的引用扫描器会顺着它们把 4 GiB 的 closure 拖进
镜像，而不是 20 MB。

## 关键配置取舍

* **Nix sandbox 是关的。** Asterinas 没实现严格 sandbox 需要的那整套 namespace，也还没有
  页缓存压力回收，所以生成的 `/etc/nix/nix.conf` 里是 `sandbox = false`。Lix 仍然想给每个
  构建套一层 seccomp 过滤器，这是 Asterinas 给不了的，所以镜像里的 Lix 是用
  `-Dseccomp-sandboxing=disabled` 构建的（坑 13）。
* **没有 `mdevd` / `udev`。** Asterinas 提供 `devtmpfs`，`/dev` 由内核填充，没有任何东西
  在等 netlink 热插拔事件。
* **`mounts.proc`、`mounts.sys` 和 `mounts.""` 是空 bundle。** initramfs 已经把活的 `/proc`
  和 `/sys` 挪进了新根，再挂一次会 `EBUSY`；`/` 也不能重新挂成可写，因为系统盘本来就是
  故意只读的。这几个 bundle 存在只是为了让别的 target 的 after 引用能解析。
* **首次启动那条 activation 分支被提前满足了。** `rootfs.nix` 预先建好 activation 会建的
  那些 `/etc`、`/bin/sh`、`/usr/bin/env` 链接，目标字符串和它 `readlink` 比较时测的完全
  一致，于是在只读根上整趟 linkify 都被跳过。为什么这件事这么要紧，见坑 1。
* **没有 getty target。** `s6-linux-init-maker -G`（由 sixos 从 `boot.kernel.console` 推出）
  已经在 `ttyS0` 上监督一个 getty 了。第二个拿不到控制终端，会以
  `TIOCSCTTY: Operation not permitted` 失败。
* **`net-dhcp` 尽力而为。** 它把所有非 `lo` 接口拉起来，在超时限制下跑 `udhcpc`，但每一步
  都有保护，而且永远退出 0，所以网卡缺失或不受支持都不会卡住启动。它还往
  `/etc/resolv.conf`（指向 tmpfs 上的 `/run` 的符号链接，因为 `/etc` 本身只读）里写入
  QEMU 用户态网络用的解析器地址。
* **`ssh` 只认公钥。** 启动脚本生成一次性的密钥对，把公钥那一半放进内核命令行，服务把它
  写进状态盘上的 `/root/.ssh/authorized_keys`（镜像模式则由启动脚本在开机前写入）。两个
  写入方（启动器的镜像模式预置和 `sshRun`）都只保留一条带 `dictyonos-managed` 注释标签的
  受管行（旧的 `dictyonos` 标签行也会被替换），保留用户自己装的密钥，并把
  `authorized_keys` 权限保持为 0600。dropbear
  带 `-s` 运行，所以密码登录从结构上就是关的；它最多等 60 秒拿到可路由的网卡地址，绑定
  该地址和 `127.0.0.1:22`，只有始终拿不到地址时才退回到仅回环（坑 8）。
* **profile 是同一份组合代码派生出来的，不是复制出来的。** `default.nix` 接受
  `profile = "minimal" | "rootfs" | "dev"`。`minimal` 去掉 ssh、DHCP、Lix 和 iproute2；
  由于 sixos 生成的 `activate`/`nextboot` 硬编码引用 `${pkgs.nix}`，`default.nix` 把
  `nix`/`nix-store` 换成极小的 shim，从而不把 Lix 那约 132 MiB 的闭包拖进来。系统闭包从
  343.6 MiB 降到 210.1 MiB，镜像从 596 MiB 降到 395 MiB；`rootfs-dev` 额外把大部分本来
  就在闭包里的 GNU 用户态工具放上 `PATH`（系统闭包 344.1 MiB，对比 343.6 MiB）。`rootfs.nix` 只在所选 profile
  确实带有 `/etc/nix/nix.conf` 和 `/etc/iproute2` 时才建链接；没有 iproute2 时预先建一个
  空 `/etc/iproute2` 目录，让 sixos 的 linkify 阶段继续成为空操作。
* **服务日志会轮转且有上限。** `ssh`、`lix-daemon`、`state-sync` 通过显式的 `s6-log`
  logger 输出到 `/var/log/<service>`，参数 `s1000000 n5 S5000000 t`：current 在约 1 MiB
  时轮转，最多保留 5 个归档、归档总量最多 5 MiB，每行带 TAI64N 时间戳。单个服务最多
  占约 6 MiB（三个服务共 18 MiB），状态盘是 512 MiB。logger 故意不用 `-b`，因此盘满也
  不会阻塞服务；启动时日志目录若不可写，logger 会把输出转发到控制台（`s6-cat`），而
  不是退出去然后被 s6 反复重启。
* **`has-hwclock` 是开的。** Asterinas 没有 RTC，这个标签字面上不成立，但它让 sixos 装
  真正的 `hwclock` oneshot（脚本结尾是 `|| true`），而不是那套*文件驱动*的假 hwclock——
  后者会把状态 `redirfd` 到 `/etc`，在只读根上只能反复挂掉重来。

## 踩过的上游坑

1. **sixos 的 `activate` 会静默中断，然后什么都不工作。** 它在 `set -e` 下运行，而
   `linkify` 阶段往 `$RWMOUNT/<path>` 写，`$RWMOUNT` *只*由首次启动分支设置，于是在只读根上
   任何一个 `ln -sfT` 失败都会在 `s6-rc-init` 跑之前干掉 activation。机器仍然会启动到
   `s6-linux-init` 的*early getty*，看起来就像一台串口控制台正常但什么都没有的机器。
   activation 碰到的每个链接要么已经存在，要么能解析；`rootfs.nix` 只要自己的链接有一条
   悬空就让构建失败。
2. **Lix 拒绝在不是挂载点的 store 上运行。** 只要 `statvfs` 报 `ST_RDONLY`，
   `LocalStore::makeStoreWritable` 就会发出
   `mount(NULL, /nix/store, none, MS_REMOUNT | MS_BIND, 0)`，而内核在目标不是挂载点根时
   回答 `EINVAL`。走 overlay 时这个问题顺带解决了；只读回退路径保留了旧的自 bind mount。
   `/nix/store/.links` 也必须存在，因为 `LocalStore` 的构造函数无条件创建它，哪怕只是跑
   一句 `nix eval`。
3. **没有激活的 tag 时 sixos 的 `apply-tags` 会把 host 抹掉。**
   `lib.composeManyExtensions []` 求值成 `(_: _: {})`，于是 tag 集为空时 host 只剩
   `tags`/`canonical`/`name`。这个仓库只声明了一个恒真的身份 tag（`dictyonos`）来让 host
   活着；所有真实的上游 tag 都是故意关掉的，因为它们每一个都会拖进 Asterinas 用不了的
   kexec/ownerboot/initrd 机械。
4. **sixos 的 s6-rc 补丁系列只适用于 nixpkgs 24.05。** 拿更新的 nixpkgs 构建 sixos 会在
   `0009-add-OLDSTATE_UNPROPAGATED_RESTART.patch` 上报 `2 out of 7 hunks FAILED`。所以
   `nixpkgs-sixos` 固定在 `nixos-24.05`，Lix 另取一个（`nixos-26.05`）input。
5. **longrun 必须用 `six.mkFunnel`。** `six.mkService { type = "longrun"; ... }` 产出的是
   `up`/`down`，而 `s6-rc-compile` 要的是 `run`；只有 `mkFunnel`/`mkLogger` 会产出它。
6. **Asterinas 不解析 `console=` 上的波特率后缀。** `console=ttyS0,115200n8` 会被拒绝
   （`console not found, falling back to tty0`），于是所有用户空间输出被静默送进一个并不
   存在的 framebuffer。必须写光秃秃的 `console=ttyS0`。
7. **`fs.protected_hardlinks` 会挡掉 store 的硬链接。** 手工用 `cp -al` 拼镜像的人会撞上
   `EPERM`。在 sandbox 里构建（`rootfs.nix` 的做法）则完全绕开这个问题。
8. **Asterinas 绑不了 IPv4 通配地址。** `bind()` 会在本地路由表里解析参数
   （`kernel/core/src/net/route/mod.rs:lookup_local_iface`），对任何不是本地地址的东西
   回答 `EADDRNOTAVAIL`，`0.0.0.0` 和 `::` 都在此列，所以常见的
   `listen(0.0.0.0:22)` 根本不可能工作。光给 dropbear 一个 `-p 22` 更糟：它从 getaddrinfo
   拿到 IPv6 通配地址，在 `IPV6_V6ONLY` 和 `bind(::)` 上失败，然后以「No listening ports
   available」退出，根本不试 IPv4。所以 `ssh` 服务最多等 60 秒让网卡拿到可路由的 IPv4
   地址，绑定该地址再加上 `127.0.0.1:22`（Asterinas 不会把发往非回环本地地址的连接发夹回
   本机），始终拿不到就退回到仅监听回环。
9. **dropbear 通过 `/etc/shells` 校验登录 shell。** 文件不存在时 glibc 的 `getusershell(3)`
   回退到 `/bin/sh,/bin/csh`，而 sixos 生成的 `passwd` 里 root 的 shell 是一个 store path，
   于是每次登录都被拒：「User 'root' has invalid shell, rejected」，尽管密钥已经被接受。
   `rootfs.nix` 从 `passwd` 本身生成 `/etc/shells`。
10. **sixos 生成的 `finish.user` 脚本带着 `-Ws4`。** `execlineb -W -s 4` 要求四个位置参数，
    所以每次重启一个反复挂掉的服务，控制台上都会打印
    `execlineb: fatal: too few arguments: expecting at least 4 but got 3`。这是症状不是病因：
    把那个一直挂的服务修好，噪声就停了。
11. **Asterinas 不做后台回写，`sync(2)` 在这里没法用。** 脏页只有在有人对拥有它们的文件
    系统调用 `syncfs()` 时才离开虚拟机。系统级的 `sync` 会对着只读系统盘打印
    `block: failed to do Write on the device with error status: IoError`，而且不一定能触到
    状态盘；`sync` 这个*挂载选项*会被直接丢掉，因为 Asterinas 的 `PerMountFlags` 里没有
    `SYNCHRONOUS` 位。`sync -f /var`（对状态盘做 syncfs）能用并返回 0，`state-sync` 用的
    就是它。
12. **没有任何东西创建 `/dev/ptmx`。** Asterinas 的 devpts 把多路复用主设备留在
    `/dev/pts/ptmx`，并且期望有个符号链接指向它（它自己的源码就是这么写的），所以在
    `/dev/ptmx` 出现之前 `posix_openpt()` 一律回答 `ENOENT`。initramfs 会把这条链接建好，
    否则每次 Lix 构建都会死在
    `opening pseudoterminal master: No such file or directory`。
13. **Lix 2.94 没法在运行时关掉它的 seccomp 过滤器。** `filter-syscalls` 选项在 2.90 被
    移除，而 `setupSyscallFilter()` 会在每个本地构建前无条件运行，于是在一个没有
    `seccomp(2)` 的内核上，虚拟机里的构建会死在 `unable to load seccomp BPF program:
    Function not implemented`。出路是这个库自己的 meson 开关
    `-Dseccomp-sandboxing=disabled`，代价是 Lix 得从源码构建，不能直接 substitution。
    `default.nix` 就是这么做的。
14. **Asterinas 写的 ext2 xattr 会被 `e2fsck` 拒绝。** 虚拟机里构建完之后，用 `debugfs` 检查
    状态盘会报 `Extended attribute in inode 15 has a hash (0) which is invalid`、
    `i_blocks is 8, should be 16` 和 `Block bitmap differences`，全都出在 overlayfs 当作上层
    的那个目录里。虚拟机里没人察觉，文件读回来也正确，而且这块盘本来就是一次性的，但
    不要对你在意的状态盘跑*会修复*的 `e2fsck`。
15. **Limine 直接加载不了 Asterinas 构建出来的内核。** 有三处假设冲突。其一，cargo-osdk
    把 ELF 的 `e_machine` 改成 EM_386，好让 QEMU 的 `-kernel` 多启动加载器接受它；但
    Limine 根据 `e_machine` 判断 ELF 位数，会把 64 位内核当 32 位加载。其二，Limine 的
    BIOS 加载器一定会提供 multiboot2 framebuffer tag，而内核如果不请求 framebuffer，它
    就选 `0xb8000` 上的 EGA 文本缓冲区；Asterinas 的 framebuffer 组件随后在
    `IoMem::acquire` 里 panic（`AccessDenied`），因为 `IoMem` 只覆盖低端内存顶端以上的
    PCI MMIO。其三，内核头把 ACPI_NEW（RSDP）tag 标成必需，Limine 会以
    `multiboot2: XSDP requested but not found` 中止启动。所以 `boot-image.nix` 打的是内核
    ELF 的*副本*（`scripts/patch-boot-kernel.py`）：把 `e_machine` 改回 EM_X86_64，把
    `.multiboot2_header` 换成一个 48 字节的头，请求可选的 framebuffer（`1024x768x32`），
    并去掉 information-request 和 entry-address 两个 tag（Limine 用 `e_entry`，并且仍会
    提供 memory map、cmdline、module 和 bootloader-name tag）。直接启动用的内核
    derivation 一点没动；没有 ACPI tag 时 Asterinas 会像 `-kernel` 下一样退回 `ScanBios`。
16. **Asterinas 会认错 transitional virtio-pci 设备。** 它的 `VirtioPciModernTransport::new`
    把小于等于 `0x1040` 的设备 ID 映射成 `device_id - 0x1000`，把 transitional 到 modern
    的偏移用反了方向：transitional 块设备 ID `0x1001` 变成 `1`（network），块驱动根本
    绑不上，于是没有 `/dev/vda`。所以镜像以 modern-only 方式挂接（`disable-legacy=on`、
    `disable-modern=off`），和直接启动用的是同一种设备模型；QEMU 8.2.7 和 11.1.2 里的
    SeaBIOS 都能从它启动，Asterinas 能看到 `/dev/vda` 以及分区 `/dev/vda1` 和 `/dev/vda2`。

## 验收

```sh
AUTO=1 nix run
```

会把机器启动**两次**。第一次启动在串口控制台上依次跑这些检查：`uname -a`、
`cat /proc/version`、`readlink /proc/1/exe`、完整的 `ps aux`、sixos 的 activation 有没有
跑到最后、每个 longrun 的 `s6-svstat` 和它们在 `/var/log` 下的日志尾巴、两块盘和网络
配置、`nix --version` 和 `nix eval --expr` 的 `1 + 1`、在状态盘上写一次再 `sync -f` 再读回，
以及一次真实构建和一次 `nix store add-file`，用来证明 `/nix/store` 可写。与此同时宿主机
检查一次真实的 ssh 握手，并通过它跑一条命令。

第二次启动在*同一块*状态盘上开一台新机器，必须还能找到 `/var/persist-early`、
`/var/persist-late` 和两个 store path，内容不变，而且必须给出同一个 dropbear 主机密钥。
宿主这边也会给出自己的证据：在镜像上跑 `e2fsck -fn`，不挂载直接用 `debugfs` 读
（Asterinas 关机前不卸载任何文件系统，所以镜像退出时从未被同步），以及 `ssh-keyscan` 看到的
客户端侧主机密钥，并跨两次启动比较。只有这些都成立，运行才会打印 `REBOOT-PERSISTENCE-OK`。

每次启动都以 `poweroff -f` 收尾，于是机器是自己消失的：内核往 `isa-debug-exit` 端口写
0x10，QEMU 以状态 33 退出，启动脚本把它当作关机成功，而不是一直等到 `TIMEOUT`。

一次运行会产出三份转录：`./serial.log`（第一次启动）、`./serial-boot2.log`（第二次启动）、
`./serial.host.log`（ssh、`e2fsck`、`debugfs`），完整的一次抓取在
[ACCEPTANCE.md](ACCEPTANCE.md)。

同一套验收也可以在自启动磁盘镜像上跑：

```sh
AUTO=1 nix run .#boot-image
```

QEMU 不会拿到 `-kernel`、`-initrd` 或 `-append`；转录从 `Limine 12.5.2 (x86-64, BIOS)` 和
两项菜单开始，接着是 `multiboot2: Loading executable boot():/boot/kernel.elf`，stage1 会记录
`mounted read-only system image from /dev/vda2 on /sysroot`。SSH 密钥由启动脚本写进状态盘的
`/root/.ssh/authorized_keys`，不再从命令行传入。在同一块状态盘上跑
`AUTO=1 ROLLBACK=1 nix run .#boot-image` 会选中 Limine 的
`dictyonos (prevboot, rollback)` 项并交给 `prevboot`。

自动回滚有自己的回归测试：

```sh
AUTO=1 GUARD=1 nix run
AUTO=1 GUARD=1 nix run .#boot-image
```

`GUARD=1` 会从全新的状态盘开始，跑三次启动。第一次启动一代好配置，在
`boot-confirm` 之后把当前配置复制到 `/nix/store/dictyonos-broken-generation`，
把副本的 `bin/activate` 换成在 s6-rc 启动前打印错误并以 1 退出的脚本，然后把
`nextboot` 切到它。第二次启动必须选中坏掉的那一代，把尝试次数记为 1
（`boot-attempts: booting unconfirmed ... (attempt 1)`），在 s6 之前失败，并且绝不
运行 `boot-confirm`；失败出现在转录里之后，宿主机主动停掉这台机器。第三次启动
必须看到 `boot-attempts=1` 且 `boot-attempts-for` 指向坏掉的那一代，打印
`boot-attempts: rolling back to prevboot`，先把 `nextboot` 改回好的一代再清掉计数，
确认这一代，通过 ssh，并打印 `BOOT-GUARD-OK`；结束时状态盘上必须是 `boot-attempts=0`，
且 `booted-generation` 和 `nextboot` 都指向好的一代。转录文件
是 `./serial-guard-setup.log`、`./serial-guard-broken.log`、
`./serial-guard-rollback.log` 和 `./serial.host.log`。这些名字是确定的默认值：
设置了 `SERIAL_LOG` 时分别是 `${SERIAL_LOG%.log}-guard-setup.log`、
`-guard-broken.log` 和 `-guard-rollback.log`，而 `SERIAL_LOG_GUARD_SETUP`、
`SERIAL_LOG_GUARD_BROKEN`、`SERIAL_LOG_GUARD_ROLLBACK` 会直接覆盖这三个名字，
在直接启动和镜像模式下都适用。`GUARD_FAIL_WAIT`（默认 120 秒）限制等待坏配置
报错的时间，`GUARD_BROKEN_SETTLE`（默认 5 秒）让宿主机在停机前稍作等待。

[.github/workflows/ci.yml](.github/workflows/ci.yml) 在每次 push 和 pull request 上构建
`packages.bootImage`，跑直接启动验收，然后**在同一块状态盘上再启动一次**（`ROLLBACK=1`，
必须从 `prevboot` 起来，转录是 `./serial-rollback.log`）。接着它在 `image-acceptance/` 里
用自己的状态盘把这两次启动都从镜像重跑一遍，在 `guard-direct/` 和 `guard-image/` 跑
`GUARD=1` 回归测试，并且无论成败都上传所有模式的转录。

发版还多一道：`./scripts/smoke-bundle.sh` 既接受 qemu 压缩包（解开后用包里的 `start.sh`
启动），也接受 zstd 压缩的自启动镜像（解压后以镜像模式交给 `run-vm.sh`）；两种都等 ssh
通了在客机里跑一条命令（`uname`、PID 1 和一个标记），再要求机器通过启动器自己关机。
[.github/workflows/release.yml](.github/workflows/release.yml) 在发布之前对两种可启动
产物都跑它，起不来的 bundle 或镜像不会挂到 tag 上。

发布产物可以按 [docs/VERIFY-RELEASE.md](docs/VERIFY-RELEASE.md) 校验：
`sha256sum -c SHA256SUMS`，再用 `SHA256SUMS.sigstore.json` 检查 `SHA256SUMS` 的
keyless cosign 签名，并把 `BUILD-INFO` 里的 store path 与源码 revision 和你自己重建的结果对照。

## 已知限制

* 虚拟机确实能构建，但它自己没有工具链：需要编译器的构建得先从二进制缓存拉一个，而且
  store 的上层和 `/var` 挤在同一块 512 MiB 状态盘上。
* `uname -a` 报的是 `Linux 5.13.0`，这是故意的，Asterinas 对外声称 Linux ABI。想看真话
  看 `/proc/version`：它写的是 Rust 编译器，不是 C 编译器。
* 系统调用 334（`rseq`）没有实现，每个进程启动时记一条日志；glibc 能正确处理 `ENOSYS`。
* **不能绑 INET 通配地址**（坑 8）：想要「所有接口」的服务只能自己把实际拥有的地址列出来。
* **状态盘的持久化以 30 秒为周期。** Asterinas 不做后台回写（坑 11），所以 `/var` 是由
  `state-sync` 服务而不是内核提交的：虚拟机死之前最后半分钟写进去的东西会丢，包括你刚
  构建出来的 store path。
* **可启动镜像只支持 BIOS。** 它通过 SeaBIOS 和 Limine 的 BIOS 版启动，没有 UEFI/ESP
  入口。直接内核启动仍是默认方式，完全不需要 bootloader。
* **镜像模式的 SSH 密钥来自状态盘。** 镜像的命令行写在 `limine.conf` 里，带不了启动脚本的
  密钥，所以启动脚本在开机前重写 `/dev/vdb` 上的 `/root/.ssh/authorized_keys`。只用直接
  启动用过的状态盘上没有这个文件。
* **会修复的 `e2fsck` 会弄坏状态盘**（坑 14）。验收只跑 `e2fsck -fn`。
* **自动回滚需要一个可用的回退目标。** boot guard 以状态盘为准：全新的状态盘没有
  `prevboot`，也没有已确认的 `booted-generation`，所以第一次启动如果候选本来就是镜像
  自带的 configuration，就没有别的目标可退，stage1 会继续重试而不是回落。已经跑到
  `boot-confirm` 的 generation 会被记为已启动，所以正常 runlevel 确认之后的失败（比如
  某个 longrun 后来挂掉）不会被发现。仍然可以用 `dictyonos.rollback=1` 在直接模式下手动
  选择 `prevboot`；镜像模式下对应 Limine 的 `dictyonos (prevboot, rollback)` 项
  （`ROLLBACK=1` 会在 AUTO 模式下替你发按键）。

## 许可与上游致谢

这个仓库里的胶水层，包括 `flake.nix`、`default.nix`、`kernel.nix`、`vendor.nix`、
`initramfs.nix`、`rootfs.nix`、`stage1-init.sh` 和 `scripts/`，采用 **Mozilla Public License
2.0**（`LICENSE`），与 Asterinas 一致。

它使用但不修改、也不重新分发以下上游项目。它们的许可适用于它们自己，而不是这个仓库：

| 上游 | 许可 | 说明 |
| --- | --- | --- |
| [Asterinas](https://github.com/asterinas/asterinas) | MPL-2.0 | 内核；通过 `asterinas` input 按 revision 引用，由 `kernel.nix` 本地构建 |
| [sixos](https://codeberg.org/amjoseph/sixos) | GPL-3.0-only（见其 `COPYING.GPL3-ONLY`） | 基于 s6 的服务层 |
| [infuse.nix](https://codeberg.org/amjoseph/infuse.nix) | GPL-3.0（按其仓库） | sixos 赖以构建的属性集组合子 |
| [Lix](https://lix.systems/) | LGPL-2.1 | 包管理器；从源码构建，不带 seccomp 支持（坑 13） |
| [dropbear](https://matt.ucc.asn.au/dropbear/dropbear.html) | MIT | ssh 服务端 |
| [nixpkgs](https://github.com/NixOS/nixpkgs) | MIT | 包定义 |
| [skarnet s6 / s6-rc / s6-linux-init](https://skarnet.org/software/) | ISC | 进程监督，经 sixos 引入 |

因为 sixos 和 infuse.nix 是以各自 revision 作为构建输入拉取的，任何重新分发*构建产物*
（dictyonos 镜像）的人都在分发 GPL-3.0 二进制，必须遵守相应条款。
