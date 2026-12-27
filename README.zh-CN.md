# dictyonos

[**English**](README.md) | [简体中文](README.zh-CN.md)

<p align="center">
  <img src="assets/logo.png" alt="" width="200">
</p>

dictyonos 是一台可由 QEMU 启动的机器，由三个上游项目组成：

| 层 | 上游 | 作用 |
| --- | --- | --- |
| 内核 | [Asterinas](https://github.com/asterinas/asterinas) | Safe-Rust 框架内核，兼容 Linux ABI |
| init 与用户空间 | [sixos](https://codeberg.org/amjoseph/sixos) + [infuse.nix](https://codeberg.org/amjoseph/infuse.nix) | 使用 `s6` / `s6-rc` 代替 systemd，使用 infuse 组合子代替 NixOS 模块系统 |
| 包管理器 | [Lix](https://lix.systems/) | 系统默认的 `nix` |

`nix run` 会构建并启动系统，提供串口控制台上的 root shell、作为 PID 1 的
`s6-svscan`，以及监听 22 端口的 dropbear。虚拟机内的 `nix` 是 Lix，`/nix/store`
可写，写入的 store path 在重启后仍然保留。

上游仓库均未修改。本仓库包含胶水代码：Nix 表达式、一个 stage-1 init 脚本和启动脚本。

## 范围

这是概念验证，不是发行版。它没有安装器、升级通道或安全响应流程，也不声称可用于生产。
目标平台为 QEMU 下的 `x86_64-linux`。

上游按固定 revision 使用，不打补丁。上游功能缺失时的规避措施列在「上游已知问题」中。

Asterinas 提供内核。sixos 和 infuse.nix 在构建期定义服务与配置，s6 和 s6-rc 在运行期监督进程，
不依赖 systemd、消息总线或运行期配置解析。Lix 在构建期和虚拟机内提供 Nix。

体量参考：内核负载 19.9 MB（其 Nix closure 只有内核本身）；用户空间 closure 985.3 MB，
打包为 596 MiB 镜像。minimal profile 将镜像降至 395 MiB。

## 启动流程

两条启动路径共用同一份内核、initramfs 和根文件系统：

* **直接内核启动**（默认，`nix run`）：QEMU 通过 `-kernel` 获得内核、通过 `-initrd`
  获得 initramfs，根文件系统是 `/dev/vda` 上的只读 ext2 盘。
* **可启动镜像**（`nix run .#boot-image`）：QEMU 只获得一个原始磁盘镜像。SeaBIOS 从 FAT
  启动分区引导 Limine；Limine 读取 `limine.conf`，加载内核的 multiboot2 副本和 initramfs，
  并传入 `root=/dev/vda2`；stage1 将第 2 个分区挂载为只读根。

```
QEMU  direct: -kernel + -initrd + -append, 只读 vda + 可写 vdb
  or  image : 原始磁盘作为只读 vda（p1 FAT 启动分区，p2 ext2 根）；无 -kernel
  v
SeaBIOS -> Limine (BIOS) -> multiboot2（仅镜像路径）
  v
Asterinas 内核 -> 解开 initramfs -> 以 PID 1 运行 /init
                                            initramfs.nix + stage1-init.sh
  | 挂载 proc / sys / devtmpfs；创建 /dev/ptmx 链接
  | 只读挂载根（vda 或 vda2）到 /sysroot
  | 可写挂载 /dev/vdb 到 /var；bind /var/nix-var 到 /nix/var
  | 在 /nix/store 上叠 overlay，upper 为 /var/nix-store-upper
  | 选择 configuration（见「切换代际」）
  | switch_root /sysroot <选中的>/boot/init
  v
s6-linux-init -> s6-svscan（PID 1）
  | rc.init -> <选中的>/bin/activate -> s6-rc-init + s6-rc change default
  v
s6-rc 服务：set-hostname、mounts.{proc,sys,dev.pts,dev.shm,tmp,""}、net-dhcp、
  state-sync、lix-daemon(+log)、ssh(+log)、boot-confirm
  + ttyS0 上的 s6-linux-init-early-getty
```

### 为什么不用 ownerboot / kexec？

sixos 通常通过 `ownerboot` 启动，用 `kexec` 将新系统交给内核。Asterinas 未实现 `kexec`。
dictyonos 改为将 sixos 的 configuration closure（`mkConfiguration` 产出的 derivation，
通常传给 kexec）直接作为根文件系统，通过直接内核启动或 Limine multiboot2 磁盘镜像引导，
两条路径都不使用 kexec。镜像路径需要第 15 条中描述的内核副本补丁。sixos 本身未修改，
其 `boot/kernel-params` 文件提供的 `configuration=` 参数由 `rc.init` 识别。

## 目录结构

```
flake.nix                      inputs、packages、apps
default.nix                    sixos site + Lix profile + 内核/initramfs 接线
kernel.nix                     Asterinas 内核 derivation
vendor.nix                     cargo vendor FOD + 离线 .cargo/config.toml
initramfs.nix                  构建 stage-1 cpio.gz（静态 busybox + /init）
stage1-init.sh                 stage-1 的 /init
rootfs.nix                     rootfs.ext2 derivation
boot-image.nix                 自启动磁盘镜像（Limine + multiboot2 + rootfs）
scripts/run-vm.sh              QEMU 启动脚本
scripts/make-bootable-image.sh 构建 packages.bootImage 并打印镜像路径
scripts/patch-boot-kernel.py   为镜像中内嵌的内核副本打补丁供 Limine 使用
scripts/dictyonos-switch       记录下一次启动使用的 configuration
scripts/merge-cargo-locks.py   合并三个 Cargo.lock
scripts/vendor-git-deps.py     将已 vendor 的 git 依赖改写为 path 依赖
```

## 快速开始

```sh
git clone https://github.com/LinTrau/dictyonos
cd dictyonos
nix run                       # 构建内核 + initramfs + rootfs，然后启动 QEMU
```

改为启动自启动磁盘镜像：

```sh
nix run .#boot-image          # SeaBIOS -> Limine -> multiboot2；宿主机不传 -kernel
```

安装、升级、回滚和恢复见 [docs/INSTALL.md](docs/INSTALL.md)。

没有二进制缓存时，首次构建会在 Nix sandbox 中编译 Asterinas 内核、从源码构建 Lix
（第 13 条）并生成 596 MiB 的 ext2 镜像，需要几分钟。CI 将产物推送到
[`dictyonos.cachix.org`](https://dictyonos.cachix.org)，flake 的 `nixConfig` 已声明该缓存；
信任 flake 配置的机器可以直接 substitute：

```sh
nix run --accept-flake-config
```

未启用 `accept-flake-config` 时 Nix 会忽略 flake 的 `nixConfig`。在多用户安装且不是 trusted user
时，还需要将 `dictyonos.cachix.org-1:IRpGeZZJpVtQ7uPSCYKHbhz012v62JVyFwFH5ZSbSh8=`
加入 `/etc/nix/nix.conf` 的 `trusted-public-keys`。

启动后：

```sh
ssh -i .dictyonos-vm/id_ed25519 -p 2222 root@127.0.0.1    # 启动脚本生成的密钥
```

虚拟机内的 store 可写，因此可以在虚拟机内构建：

```sh
nix build --no-link --print-out-paths --expr 'derivation { name = "hi";
  system = "x86_64-linux"; builder = "/bin/sh"; args = [ "-c" "echo hi > $out" ]; }'
```

### Flake 输出（`x86_64-linux`）

| 输出 | 说明 |
| --- | --- |
| `packages.default` / `packages.rootfs` | 标准 ext2 根文件系统镜像（ssh + Lix daemon + DHCP） |
| `packages.rootfs-minimal` | 纯串口 ext2 镜像：不含 ssh、DHCP、Lix 和 iproute2（395 MiB，对比 596 MiB） |
| `packages.rootfs-dev` | 标准镜像加上 `PATH` 中的 GNU 用户态工具（bash、coreutils、grep、tar、gzip、curl） |
| `packages.kernel` | Asterinas 内核 ELF（`asterinas-osdk-bin.elf`） |
| `packages.system-minimal` / `packages.system-dev` | 上述两个 profile 对应的 sixos configuration |
| `packages.system` | sixos 顶层 configuration derivation |
| `packages.initramfs` | stage-1 `initramfs.cpio.gz` |
| `packages.bootImage` | 默认 661 MiB 原始磁盘镜像：MBR、动态调整大小的 FAT32 启动分区（最小 64 MiB；默认构建为 64 MiB，内含 Limine + multiboot2 内核副本 + initrd），以及作为第 2 分区的 ext2 rootfs |
| `apps.default` | 一次性 QEMU 启动脚本 |
| `apps.boot-image` | 同一启动脚本的镜像模式：挂接镜像，不传 `-kernel`/`-initrd`/`-append` |
| `devShells.kernel` | Asterinas 工具链（Rust nightly + OSDK 前置依赖） |

### 运行虚拟机

```sh
nix run                                  # 交互式串口控制台
AUTO=1 nix run                           # 验收：启动两次，然后退出
AUTO=1 BOOT2=0 nix run                   # 只跑第一次启动
AUTO=1 GUARD=1 nix run                   # 自动回滚回归测试，直接启动
EPHEMERAL=1 nix run                      # 先丢弃状态盘
NET=0 nix run                            # 不接网卡启动（同时关闭 ssh）
SSH_PORT=2200 nix run                    # 转发到其他宿主端口
TIMEOUT=300 nix run                      # N 秒后放弃
MEM=16G SMP=4 nix run                    # 增加资源
nix run .#boot-image                     # 交互式，从磁盘镜像启动
AUTO=1 nix run .#boot-image             # 同一套验收，从镜像启动
AUTO=1 GUARD=1 nix run .#boot-image     # 自动回滚回归测试，镜像启动
DICTYONOS_BOOT_IMAGE=img ./scripts/run-vm.sh   # 启动已有磁盘镜像
```

环境变量：`DICTYONOS_KERNEL_ELF`、`DICTYONOS_ROOTFS`、`DICTYONOS_INITRAMFS`、
`DICTYONOS_CONFIG`、`DICTYONOS_STATE`、`DICTYONOS_WORKDIR`、`DICTYONOS_BOOT_IMAGE`
（别名 `IMAGE`）、`CMDLINE`、`NET`、`MEM`、`SMP`、`CPU`、`TIMEOUT`、`QEMU_BIN`、
`ENABLE_KVM`、`AUTO`、`AUTO_WAIT`、`BOOT2`、`GUARD`、`GUARD_FAIL_WAIT`、
`GUARD_BROKEN_SETTLE`、`STEP_WAIT`、`HALT_WAIT`、`EPHEMERAL`、`ROLLBACK`、
`SERIAL_LOG`、`SERIAL_LOG_BOOT2`、`SERIAL_LOG_HOST`、`SERIAL_LOG_GUARD_SETUP`、
`SERIAL_LOG_GUARD_BROKEN`、`SERIAL_LOG_GUARD_ROLLBACK`、`SSH_KEY`、`SSH_PORT`、
`SSH_BIND`、`SSH_WAIT`。

`CMDLINE` 仅适用于直接启动；镜像模式会打印警告并忽略它，因为镜像的命令行写在 `limine.conf` 中。
在 `CMDLINE` 中加上 `loglevel=info` 可启用 Asterinas 的逐系统调用日志。镜像模式下，启动脚本
把一次性的 SSH 公钥写入状态盘的 `/root/.ssh/authorized_keys`。`AUTO=1 ROLLBACK=1` 会选择
Limine 的 `dictyonos (prevboot, rollback)` 菜单项（第 2 项）；交互式镜像启动时需在 Limine
菜单的 5 秒超时内手动选择该项。

`SSH_BIND`（默认 `127.0.0.1`）是 QEMU 用户态端口转发的宿主地址，也是所有宿主侧探测
（端口检查、ssh、`ssh-keyscan`、停机检查）连接的地址。它接受 IPv4 地址或主机名，拒绝 IPv6 字面量。
`SSH_BIND=0.0.0.0` 绑定所有接口，但探测仍连 `127.0.0.1`。当 `NET` 不为 0 时，端口占用检查
发生在创建或清空状态盘之前，也早于镜像模式写入密钥。直接模式下，`ROLLBACK=1` 是向启动器
命令追加 `dictyonos.rollback=1` 的简写。

### 两块盘

`/dev/vda` 是只读挂载的系统镜像。直接模式下它是 ext2 rootfs；镜像模式下它是原始磁盘镜像：
FAT32 启动分区（p1，从 1 MiB 开始）按启动负载动态确定大小（25% 余量加 8 MiB，向上取整到 MiB，
最小 64 MiB；默认构建为 64 MiB，结束于 65 MiB），ext2 rootfs 为第 2 分区（p2）。stage1 挂载
`root=` 指定的设备。

Lix 构建与下载需要可写的 `/nix/store`，因此 stage1 在其上挂载 overlayfs：`/dev/vda` 中的 store
是下层，状态盘上的 `/var/nix-store-upper` 是上层。`/dev/vda` 上的其他内容保持只读。若 overlay
挂载失败，stage1 会打印消息并退回只读 bind mount。

`/dev/vdb` 是 512 MiB 的 ext2 状态盘，首次运行时创建于
`${DICTYONOS_WORKDIR:-$PWD/.dictyonos-vm}/state.ext2`，之后复用；`EPHEMERAL=1` 会用空白盘替换它。
stage1 将其挂载到 `/var`，并把 `/var/nix-var` bind 到 `/nix/var`。store 上层与 `/var` 共用这块盘。

Asterinas 不做后台回写（第 11 条），因此 `state-sync` 服务每 30 秒用 `sync -f` 提交 `/var`。
如果虚拟机未做最后一次同步就终止，自上次同步以来写入的数据会丢失。

### 切换代际

镜像只带一份 configuration，由内核命令行上的 `configuration=` 指定。状态盘可以在
`/nix/var/nix/profiles/nextboot` 中保存另一份选择；stage1 会先读取它，再退回命令行。

`dictyonos-switch` 用于记录 configuration 并选择回滚目标：有已确认的 `booted-generation`
则取它，否则取正在运行的 `/run/current-system`，否则取当前 `nextboot`。它还会重置
`boot-attempts` 并删除 `boot-attempts-for`，使新选择从干净的一次尝试开始：

```sh
dictyonos-switch /nix/store/<新的-configuration>
# next boot: /nix/store/<新的-configuration>
# go back : boot with dictyonos.rollback=1 (/nix/store/<之前那份>)
```

带 `dictyonos.rollback=1` 启动时，依次选择 `prevboot`、已确认的 `booted-generation`、`nextboot`，
最后退回命令行上的 configuration：

```sh
CONFIG="$(nix build --no-link --print-out-paths .#system)"
CMDLINE="$(cat "$CONFIG/boot/kernel-params") dictyonos.rollback=1" nix run
```

只有位于 `/nix/store` 下、不含 `..`、且具有 `boot/init` 和可执行 `bin/activate` 的路径才是可用候选。
切换不是热切换，新 configuration 在下次重启后生效。

自动回滚使用状态盘 `/var/lib/dictyonos` 中的文件：`booted-generation` 是已确认的 configuration；
`boot-attempts` 统计当前候选未确认的启动次数；`boot-attempts-for` 记录该计数所属的候选；
`boot-candidate` 是本次启动 stage1 选中的路径。已确认的候选（等于 `booted-generation`）
不计数，并会清除残留计数。若候选与 `boot-attempts-for` 不同且计数非 0，stage1 会先重置计数。
否则该候选只获得一次尝试：stage1 在交接前原子写入 `boot-attempts=1` 与
`boot-attempts-for=<candidate>`。如果该次启动始终未到达 `boot-confirm`，下一次启动会读到该计数，
打印 `boot-attempts: rolling back to prevboot`，并依次回退到 `prevboot`、已确认的
`booted-generation`、命令行上的 `configuration=`（镜像模式下为镜像自带的 configuration）。
在清除计数之前，它会原子改写 `nextboot` 指向回退目标；若改写失败，则保留计数并在下次启动重试回滚。
如果不存在与候选不同的可用回退目标，stage1 会继续重试该候选并记录日志。

`boot-confirm` 是排在 `state-sync`、`lix-daemon` 和 `ssh` 之后的 oneshot。它读取
`boot-candidate`（缺失时退回 `/run/current-system`），校验其路径（`/nix/store` 下、无 `..`、
有 `boot/init`、`bin/activate` 可执行）并确认 `/run/current-system` 存在，然后在依赖就绪后确认：
`state-sync` 处于 up；有 Lix 时，`lix-daemon` 须处于 up、socket 存在并在 30 秒内应答
`nix store ping --store daemon`（单次 5 秒超时），随后在 10 秒内完成
`nix eval --expr '1 + 1'` 并返回 `2`；有 ssh 时，`sshRun` 在主机密钥准备和 IPv4 地址发现完成后
原子写出 `/run/dropbear.ready`，`boot-confirm` 最多等待 120 秒，直到该标记出现、`ssh` 服务为 up、
存在名为 `dropbear` 的进程，并且回环 TCP 握手返回以 `SSH-2.0-` 开头的 banner。整个 oneshot 的
`timeout-up` 预算为 180 秒（30 + 10 + 120）。成功后，它把候选写入 `booted-generation`，
将 `boot-attempts` 清零，删除 `boot-attempts-for`，并提交 `/var`。

`dictyonos.rollback=1` 优先于 boot guard：依次选择 `prevboot`、已确认的 `booted-generation`、
`nextboot`、命令行上的 `configuration=`，随后由 `boot-confirm` 将实际选中的 generation 记为已启动。
stage1 在 `switch_root` 前把选中路径写入 `boot-candidate`，并导出 `init` 和 `configuration`，
使 `/run/boot` 中的环境让 `rc.init` 激活选中的 configuration。

### 不用 flakes

`default.nix` 和 `rootfs.nix` 将每个来源作为显式参数，可使用 `nix-build`。支持的入口是 flake。

## 内核推导式

`cargo osdk build` 在构建期解析 crates.io 和 `git` 依赖。`packages.kernel`（`kernel.nix`）
将内核构建转换为纯 derivation：

* **依赖全部提前 vendor。** Asterinas 用 `-Zbuild-std` 构建，涉及三个 lock 文件：`Cargo.lock`、
  `osdk/Cargo.lock` 和 rust-src 的 `library/Cargo.lock`。`scripts/merge-cargo-locks.py` 合并它们的
  `[[package]]` 块，按 `(name, version, source)` 去重（没有 `source` 的 workspace 本地条目不会覆盖
  同名同版本的外部 crate）。`rustPlatform.fetchCargoVendor` 将结果转换为固定输出 derivation
  （`vendor.nix`），并附带离线的 `.cargo/config.toml`。
* **git 依赖转换为 path 依赖。** `scripts/vendor-git-deps.py` 将任何 crate 存在于 vendor 树
  （`source-git-*` 目录）中的 `git = ...` 依赖改写为 `path = ...`。它按 `package = "..."` 匹配
  重命名的依赖，并处理 `rev`/`tag`/`branch` 位于任意位置（包括最后一项）的多行表，剥离钉点。
  `cargo-osdk` 每次构建都会重新生成基础 crate，而 Cargo 在没有 lock 文件时拒绝解析被替换的 git
  source。这些 vendor 的 crate 也是 `kernel.nix` 复制它们并放宽 `#![deny(missing_docs)]`
  （例如 `smoltcp`）的原因：Cargo 只对非 path 依赖传递 `--cap-lints=allow`。
* **构建使用 Asterinas 自己的包集**，其 overlay 提供配套的 Rust nightly 和预编译 Linux vDSO
  （`VDSO_LIBRARY_DIR`）。`OSDK_LOCAL_DEV=1` 使 `cargo-osdk` 在同一棵树中构建和使用。

**修改任何 lock 文件后都必须重新固定 `vendorHash`。** 固定输出 derivation 的 store path 只由
hash 和名称决定，因此 `vendor.nix` 中过期的 `vendorHash` 会静默复用旧 vendor 树。将 hash 改为
`sha256-AAAA...`，构建，并从报错中的 `got:` 复制正确值。

### 构建元数据

Asterinas 会将编译用户和主机名写入 `/proc/version`。`cargo-osdk` 用 `whoami` 为其 `cargo`
子进程设置 `OSDK_BUILD_USERNAME` 和 `OSDK_BUILD_HOSTNAME`，因此 `kernel.nix` 在 `PATH` 更靠前
的位置放置 `cargo` shim。产物始终为：

```
Linux version 5.13.0 (dictyonos@builder) (rustc ...) #1 SMP ...
```

若编译用户或主机名泄漏，构建会直接失败。该 shim 还会将工具链和 vendor 的 store path 从 ELF
调试信息中重映射出去；否则 Nix 的引用扫描器会将其纳入，使镜像带入 4 GiB 的 closure，而不是约 20 MB。

## 配置

* **Nix sandbox 关闭。** Asterinas 缺少严格 sandbox 所需的完整 namespace 集合，也没有页缓存压力回收，
  因此 `/etc/nix/nix.conf` 设置 `sandbox = false`。Asterinas 无法提供 Lix 的 seccomp 过滤器，
  所以 Lix 使用 `-Dseccomp-sandboxing=disabled` 构建（第 13 条）。
* **不使用 `mdevd` / `udev`。** Asterinas 提供 `devtmpfs`，`/dev` 由内核填充，不等待 netlink 热插拔事件。
* **`mounts.proc`、`mounts.sys` 和 `mounts.""` 是空 bundle。** initramfs 已将活的 `/proc` 和 `/sys`
  移入新根，再次挂载会返回 `EBUSY`；`/` 也不能重新挂载为可写，因为系统盘是只读的。这些 bundle 仅用于
  满足 after 引用。
* **首次启动的 activation 分支被提前跳过。** `rootfs.nix` 预先创建 `/etc`、`/bin/sh` 和 `/usr/bin/env`
  链接，其目标与 activation 的 `readlink` 检查一致，因此在只读根上跳过 linkify 阶段（第 1 条）。
* **没有 getty target。** `s6-linux-init-maker -G`（由 sixos 根据 `boot.kernel.console` 推导）已经在
  `ttyS0` 上监督一个 getty。第二个 getty 无法获取控制终端，会以 `TIOCSCTTY: Operation not permitted` 失败。
* **`net-dhcp` 尽力而为。** 它拉起所有非 `lo` 接口，并在超时限制下运行 `udhcpc`；每一步都有保护并始终
  退出 0，因此缺少网卡不会阻塞启动。它把 QEMU 用户态网络的解析器写入 `/etc/resolv.conf`
  （指向 tmpfs 上 `/run` 的符号链接，因为 `/etc` 只读）。
* **`ssh` 仅支持公钥。** 启动脚本生成一次性密钥对，把公钥部分放进内核命令行，服务将其写入状态盘的
  `/root/.ssh/authorized_keys`；镜像模式在启动前写入同一文件。两个写入方都只保留一条带
  `dictyonos-managed` 标签的受管行（旧的 `dictyonos` 行会被替换），保留用户安装的密钥，并保持
  `authorized_keys` 权限为 0600。dropbear 使用 `-s` 运行，禁用密码登录；它最多等待 60 秒获取可路由的
  网卡地址，绑定该地址及 `127.0.0.1:22`，只有在始终没有地址时才退回仅回环（第 8 条）。
* **Profile。** `default.nix` 接受 `profile = "minimal" | "rootfs" | "dev"`。`minimal` 去掉 ssh、DHCP、
  Lix 和 iproute2；由于 sixos 生成的 `activate`/`nextboot` 引用 `${pkgs.nix}`，`default.nix` 用很小的
  `nix`/`nix-store` shim 替代，从而排除 Lix 约 132 MiB 的 closure。系统 closure 从 343.6 MiB 降至
  210.1 MiB，镜像从 596 MiB 降至 395 MiB；`rootfs-dev` 增加大部分已在 closure 中的 GNU 用户态工具
  （系统 closure 为 344.1 MiB，对比 343.6 MiB）。`rootfs.nix` 仅在所选 profile 具有对应文件时链接
  `/etc/nix/nix.conf` 和 `/etc/iproute2`，否则预先创建空的 `/etc/iproute2`。
* **服务日志有上限。** `ssh`、`lix-daemon` 和 `state-sync` 使用 `s6-log`（`s1000000 n5 S5000000 t`）
  输出到 `/var/log/<service>`：约 1 MiB 轮转，最多保留 5 个归档、归档总量 5 MiB，每行带 TAI64N 时间戳。
  单个服务最多约占 6 MiB（三个服务共 18 MiB），状态盘为 512 MiB。logger 不使用 `-b`；若启动时日志目录
  不可写，logger 会把输出转发到控制台（`s6-cat`）。
* **`has-hwclock` 开启。** Asterinas 没有 RTC，但该选项让 sixos 安装真正的 `hwclock` oneshot
  （脚本以 `|| true` 结尾），而不是基于文件的假 hwclock；后者会把状态重定向到 `/etc`，在只读根上会反复失败。

## 上游已知问题

1. **sixos 的 `activate` 会静默中止。** 它在 `set -e` 下运行，其 `linkify` 阶段写入 `$RWMOUNT/<path>`，
   而 `$RWMOUNT` 只由首次启动分支设置。在只读根上，任何一次 `ln -sfT` 失败都会在 `s6-rc-init` 运行前
   中止 activation，机器停留在 `s6-linux-init` 的 early getty，没有任何服务。activation 涉及的每个链接
   必须已存在或可解析；`rootfs.nix` 会在自身链接悬空时使构建失败。
2. **Lix 要求 `/nix/store` 是挂载点。** 当 `statvfs` 报告 `ST_RDONLY` 时，
   `LocalStore::makeStoreWritable` 会发出 `mount(NULL, /nix/store, none, MS_REMOUNT | MS_BIND, 0)`；
   若目标不是挂载点根，内核返回 `EINVAL`。overlay 使 `/nix/store` 成为挂载点；只读回退路径使用自 bind
   mount。`/nix/store/.links` 也必须存在，因为 `LocalStore` 构造函数即使对 `nix eval` 也会创建它。
3. **sixos 的 `apply-tags` 在无激活 tag 时会清空 host。** `lib.composeManyExtensions []` 求值为
   `(_: _: {})`，只留下 `tags`/`canonical`/`name`。本仓库声明一个恒真的身份 tag（`dictyonos`）；
   真实上游 tag 均不启用，因为它们会引入 Asterinas 无法使用的 kexec/ownerboot/initrd 机制。
4. **sixos 的 s6-rc 补丁面向 nixpkgs 24.05。** 使用更新的 nixpkgs 构建会在
   `0009-add-OLDSTATE_UNPROPAGATED_RESTART.patch` 上报 `2 out of 7 hunks FAILED`。因此
   `nixpkgs-sixos` 固定在 `nixos-24.05`，Lix 来自单独的 `nixos-26.05` input。
5. **Longrun 必须使用 `six.mkFunnel`。** `six.mkService { type = "longrun"; ... }` 发出 `up`/`down`，
   但 `s6-rc-compile` 要求 `run`；只有 `mkFunnel`/`mkLogger` 会生成 `run`。
6. **Asterinas 不解析 `console=` 的波特率后缀。** `console=ttyS0,115200n8` 会被拒绝
   （`console not found, falling back to tty0`），使用户空间输出发往不存在的 framebuffer。
   必须使用纯 `console=ttyS0`。
7. **`fs.protected_hardlinks` 阻止对 store 创建硬链接。** 手工用 `cp -al` 组装会得到 `EPERM`；
   在 sandbox 内构建（`rootfs.nix`）可以避免这个问题。
8. **Asterinas 不能绑定 IPv4 通配地址。** `bind()` 在本地路由表中解析参数
   （`kernel/core/src/net/route/mod.rs:lookup_local_iface`），对任何非本地地址返回 `EADDRNOTAVAIL`，
   包括 `0.0.0.0` 和 `::`。直接使用 dropbear `-p 22` 会从 getaddrinfo 选中 IPv6 通配地址，在
   `IPV6_V6ONLY` 和 `bind(::)` 上失败，并以 "No listening ports available" 退出，不会尝试 IPv4。
   因此 `ssh` 服务最多等待 60 秒获取可路由的 IPv4 地址，并绑定该地址及 `127.0.0.1:22`
   （Asterinas 不会将发往非回环本地地址的连接发夹回本机），没有地址时退回仅监听回环。
9. **dropbear 通过 `/etc/shells` 校验登录 shell。** 该文件不存在时，glibc 的 `getusershell(3)`
   回退到 "/bin/sh,/bin/csh"；sixos 生成的 `passwd` 中 root 的 shell 是 store path，因此即使密钥被接受，
   登录也会失败并报告 "User 'root' has invalid shell, rejected"。`rootfs.nix` 从 `passwd` 生成 `/etc/shells`。
10. **sixos 生成的 `finish.user` 脚本使用 `-Ws4`。** `execlineb -W -s 4` 要求四个位置参数，
    因此每次反复退出的服务重启时都会打印 `execlineb: fatal: too few arguments: expecting at least 4 but got 3`。
    这是服务自身不断退出的症状，不是独立故障。
11. **Asterinas 不做后台回写，且 `sync(2)` 在此不可用。** 脏页只有在有人对所属文件系统调用 `syncfs()`
    时才会离开虚拟机。系统级 `sync` 会针对只读系统盘打印
    `block: failed to do Write on the device with error status: IoError`，且不一定能到达状态盘。
    `sync` 挂载选项会被忽略，因为 Asterinas 的 `PerMountFlags` 没有 `SYNCHRONOUS` 位。
    `sync -f /var`（对状态盘执行 syncfs）可用并返回 0；`state-sync` 使用它。
12. **没有代码创建 `/dev/ptmx`。** Asterinas 的 devpts 将主设备放在 `/dev/pts/ptmx` 并期待符号链接，
    因此 `/dev/ptmx` 存在前 `posix_openpt()` 返回 `ENOENT`。initramfs 创建该链接；否则每次 Lix 构建都会失败
    并报告 `opening pseudoterminal master: No such file or directory`。
13. **Lix 2.94 无法在运行期关闭 seccomp 过滤器。** `filter-syscalls` 在 2.90 移除，
    `setupSyscallFilter()` 在每次本地构建前运行，因此在没有 `seccomp(2)` 的内核上，虚拟机内构建会失败并报告
    `unable to load seccomp BPF program: Function not implemented`。meson 选项
    `-Dseccomp-sandboxing=disabled` 可以关闭，但需要从源码构建 Lix；`default.nix` 采用该方式。
14. **Asterinas 写入的 ext2 xattr 会被 `e2fsck` 拒绝。** 虚拟机内构建后，对状态盘运行 `debugfs` 会报告
    `Extended attribute in inode 15 has a hash (0) which is invalid`、`i_blocks is 8, should be 16`
    和 `Block bitmap differences`，均位于 overlayfs 作为上层使用的目录。虚拟机内没有察觉，文件读回正确。
    不要对需要保留的状态盘运行修复型 `e2fsck`。
15. **Limine 无法按原样加载 Asterinas 内核。** 存在三处冲突：其一，cargo-osdk 将 `e_machine` 设为 EM_386
    以适配 QEMU 的 `-kernel` multiboot 加载器，但 Limine 根据 `e_machine` 判断 ELF 位数，会把 64 位内核
    当作 32 位加载；其二，Limine 的 BIOS 加载器会提供 multiboot2 framebuffer tag，若内核未请求 framebuffer，
    则选择 `0xb8000` 的 EGA 文本缓冲区，导致 Asterinas 的 framebuffer 组件在 `IoMem::acquire` 中 panic
    （`AccessDenied`），因为 `IoMem` 只覆盖低端内存之上的 PCI MMIO；其三，内核头将 ACPI_NEW（RSDP）标记为
    必需，Limine 会以 `multiboot2: XSDP requested but not found` 中止。`boot-image.nix` 修补内核 ELF 的副本
    （`scripts/patch-boot-kernel.py`）：将 `e_machine` 改回 EM_X86_64，将 `.multiboot2_header` 替换为
    请求可选 `1024x768x32` framebuffer 的 48 字节头，并移除 information-request 和 entry-address tag
    （Limine 使用 `e_entry`，仍会提供 memory map、command line、module 和 bootloader-name tag）。
    直接启动使用的内核 derivation 不变；没有 ACPI tag 时，Asterinas 会像在 `-kernel` 下一样退回 `ScanBios`。
16. **Asterinas 会误识别 transitional virtio-pci 设备。** `VirtioPciModernTransport::new` 将小于等于
    `0x1040` 的设备 ID 映射为 `device_id - 0x1000`，把 transitional 到 modern 的偏移用反了方向：
    transitional 块设备 ID `0x1001` 变成 `1`（network），块驱动无法绑定，因此没有 `/dev/vda`。
    镜像以 modern-only 方式挂接（`disable-legacy=on`、`disable-modern=off`），与直接启动一致；
    QEMU 8.2.7 和 11.1.2 中的 SeaBIOS 均可启动它，Asterinas 能看到 `/dev/vda` 及 `/dev/vda1`、`/dev/vda2`。

## 验收

```sh
AUTO=1 nix run
```

该命令会将机器启动两次。第一次启动检查 `uname -a`、`/proc/version`、`readlink /proc/1/exe`、
`ps aux`、activation 是否完成、每个 longrun 的 `s6-svstat` 与日志尾部、两块盘、网络配置、
`nix --version`、`nix eval`、状态盘上的写入/`sync -f`/读回往返、一次真实构建和 `nix store add-file`。
宿主机同时检查真实的 ssh 握手并通过 ssh 执行命令。

第二次启动在同一块状态盘上启动新机器，检查 `/var/persist-early`、`/var/persist-late` 和两个 store path
仍然存在且内容一致，并检查 dropbear 主机密钥与第一次相同。宿主机运行 `e2fsck -fn`，通过 `debugfs`
在不挂载的情况下读取状态，并比较两次启动的 `ssh-keyscan` 主机密钥。只有全部检查通过才打印
`REBOOT-PERSISTENCE-OK`。

每次启动以 `poweroff -f` 结束：内核向 `isa-debug-exit` 端口写 0x10，QEMU 以状态 33 退出，启动脚本将其
视为正常关机。转录文件为 `./serial.log`、`./serial-boot2.log` 和 `./serial.host.log`。完整抓取见
[ACCEPTANCE.md](ACCEPTANCE.md)。

同一套验收可在可启动磁盘镜像上运行：

```sh
AUTO=1 nix run .#boot-image
```

QEMU 不接收 `-kernel`、`-initrd` 或 `-append`。转录以 `Limine 12.5.2 (x86-64, BIOS)` 和两项菜单开始，
随后是 `multiboot2: Loading executable boot():/boot/kernel.elf`；stage1 记录
`mounted read-only system image from /dev/vda2 on /sysroot`。SSH 密钥写入状态盘。
`AUTO=1 ROLLBACK=1 nix run .#boot-image` 会选择 Limine 的 `dictyonos (prevboot, rollback)` 菜单项并启动
`prevboot`。

自动回滚回归测试：

```sh
AUTO=1 GUARD=1 nix run
AUTO=1 GUARD=1 nix run .#boot-image
```

`GUARD=1` 从全新状态盘开始，运行三次启动。第一次启动一个好 generation，然后将其复制到
`/nix/store/dictyonos-broken-generation`，把副本的 `bin/activate` 换为在 s6-rc 启动前打印错误并以 1
退出的脚本，再把 `nextboot` 指向它。第二次启动必须选中坏 generation，记录尝试次数 1
（`boot-attempts: booting unconfirmed ... (attempt 1)`），在 s6 前失败且不运行 `boot-confirm`；失败出现在
转录中后宿主机停止虚拟机。第三次启动必须看到 `boot-attempts=1` 且 `boot-attempts-for` 指向坏 generation，
打印 `boot-attempts: rolling back to prevboot`，在清除计数前把 `nextboot` 改写回好 generation，确认该代，
通过 ssh，并打印 `BOOT-GUARD-OK`。最终状态必须为 `boot-attempts=0`，且 `booted-generation` 与 `nextboot`
都指向好 generation。转录文件为 `./serial-guard-setup.log`、`./serial-guard-broken.log`、
`./serial-guard-rollback.log` 和 `./serial.host.log`；设置 `SERIAL_LOG` 时默认为
`${SERIAL_LOG%.log}-guard-{setup,broken,rollback}.log`，`SERIAL_LOG_GUARD_SETUP`、
`SERIAL_LOG_GUARD_BROKEN`、`SERIAL_LOG_GUARD_ROLLBACK` 在两种模式下都可直接覆盖。
`GUARD_FAIL_WAIT`（默认 120 秒）限制等待坏 generation 报错的时间，`GUARD_BROKEN_SETTLE`（默认 5 秒）
是宿主机停机前的等待时间。

[.github/workflows/ci.yml](.github/workflows/ci.yml) 在每次 push 和 pull request 上构建
`packages.bootImage`，运行直接启动验收，然后在同一块状态盘上以 `ROLLBACK=1` 再启动一次（要求从
`prevboot` 启动，转录为 `./serial-rollback.log`）。随后它在 `image-acceptance/` 下用自己的状态盘从镜像
重跑这两次启动，在 `guard-direct/` 和 `guard-image/` 下运行 `GUARD=1`，并上传所有转录。

发版验证更进一步：`./scripts/smoke-bundle.sh` 同时接受 qemu 压缩包（解开后用其中的 `start.sh` 启动）和
zstd 压缩的可启动镜像（解压后以镜像模式交给 `run-vm.sh`）。两者都等待 ssh，在虚拟机内执行命令
（`uname`、PID 1 和标记），并要求机器通过启动脚本自行关机。
[.github/workflows/release.yml](.github/workflows/release.yml) 在发布前对两种产物运行该检查。

发布产物可按 [docs/VERIFY-RELEASE.md](docs/VERIFY-RELEASE.md) 验证：`sha256sum -c SHA256SUMS`，使用
`SHA256SUMS.sigstore.json` 验证 `SHA256SUMS` 的 keyless cosign 签名，并将 `BUILD-INFO` 中的 store path
与源码 revision 同本地重建结果对比。

## 已知限制

* 虚拟机本身没有工具链：需要编译器的构建必须先从二进制缓存获取，且 store 上层与 `/var` 共用同一块
  512 MiB 状态盘。
* `uname -a` 按设计报告 `Linux 5.13.0`：Asterinas 对外宣称 Linux ABI。`/proc/version` 反映实际内核与
  Rust 编译器。
* 系统调用 334（`rseq`）未实现，每个进程启动时记录一次；glibc 能处理 `ENOSYS`。
* **不能绑定 INET 通配地址**（第 8 条）：需要所有接口的服务必须自行枚举地址。
* **状态盘持久化以 30 秒为周期。** Asterinas 不做后台回写（第 11 条），因此 `/var` 由 `state-sync` 提交；
  虚拟机终止前最后半分钟内写入的数据会丢失，包括刚构建的 store path。
* **可启动镜像仅支持 BIOS。** 它通过 SeaBIOS 和 Limine 的 BIOS 版本启动，没有 UEFI/ESP 入口。默认仍是
  直接内核启动。
* **镜像模式的 SSH 密钥来自状态盘。** 镜像命令行写在 `limine.conf` 中，无法携带启动器密钥，因此启动器在
  启动前重写 `/dev/vdb` 上的 `/root/.ssh/authorized_keys`。仅用于直接启动的状态盘没有该文件。
* **修复型 `e2fsck` 会损坏状态盘**（第 14 条）。验收只运行 `e2fsck -fn`。
* **自动回滚需要可用的回退目标。** 全新状态盘没有 `prevboot` 和已确认的 `booted-generation`；如果第一次
  候选就是镜像自带的 configuration，stage1 会继续重试。generation 到达 `boot-confirm` 后即记为已启动，
  因此确认之后的故障（例如某个 longrun 后来退出）不会被发现。仍可在直接模式下用 `dictyonos.rollback=1`
  手动回滚；镜像模式下对应 Limine 的 `dictyonos (prevboot, rollback)` 项（`ROLLBACK=1` 会在 AUTO 模式下
  选择它）。

## 许可与上游致谢

本仓库的胶水层（`flake.nix`、`default.nix`、`kernel.nix`、`vendor.nix`、`initramfs.nix`、`rootfs.nix`、
`stage1-init.sh` 和 `scripts/`）采用 **Mozilla Public License 2.0**（`LICENSE`），与 Asterinas 一致。

本仓库使用但不修改、不重新分发以下上游项目；它们的许可适用于它们自身：

| 上游 | 许可 | 说明 |
| --- | --- | --- |
| [Asterinas](https://github.com/asterinas/asterinas) | MPL-2.0 | 内核；通过 `asterinas` input 按 revision 引用，由 `kernel.nix` 本地构建 |
| [sixos](https://codeberg.org/amjoseph/sixos) | GPL-3.0-only（见其 `COPYING.GPL3-ONLY`） | 基于 s6 的服务层 |
| [infuse.nix](https://codeberg.org/amjoseph/infuse.nix) | GPL-3.0（按其仓库） | sixos 依赖的属性集组合子 |
| [Lix](https://lix.systems/) | LGPL-2.1 | 包管理器；从源码构建，不含 seccomp 支持（第 13 条） |
| [dropbear](https://matt.ucc.asn.au/dropbear/dropbear.html) | MIT | ssh 服务端 |
| [nixpkgs](https://github.com/NixOS/nixpkgs) | MIT | 包定义 |
| [skarnet s6 / s6-rc / s6-linux-init](https://skarnet.org/software/) | ISC | 进程监督，经 sixos 引入 |

sixos 和 infuse.nix 以各自 revision 作为构建输入拉取，因此重新分发 dictyonos 构建产物的人也在分发
GPL-3.0 二进制，必须遵守相应条款。
