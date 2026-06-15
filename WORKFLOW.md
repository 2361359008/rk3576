# RK3576 OpenClaw 恢复出厂方案 — 工作流程与思路总结

本文档总结在 RK3576（TOYBRICK 板，Ubuntu 24.04 noble）上为 OpenClaw 实现“恢复出厂设置”能力的整体方案、关键组件、踩过的坑与最终验证结果，作为后续维护和复现的依据。

---

## 1. 背景与目标

- **硬件**：RK3576 / TOYBRICK 板，eMMC 启动，ADB 通过 `toybrick_usbd` 提供。
- **OS**：Ubuntu 24.04 (noble)，aarch64，systemd。
- **应用**：OpenClaw（npm 包）+ OpenClaw Gateway（systemd user service）。
- **目标**：
  - 长按 Recovery 按键触发恢复出厂，把系统恢复到一个“干净已配置”的基线。
  - **普通重启**不要触碰用户配置，OpenClaw 状态完全保留，Gateway 由 systemd user service 自启动。
  - **恢复出厂**只在确实触发时重建 OpenClaw（从模板），并确保 Gateway 启动。
  - 用户持久数据 `/data/openclaw-persist` 不被任何启动路径破坏。

---

## 2. 最终设计

```text
[Recovery 长按 5s]
        │
        ▼
factory-reset-monitor.service
        │
        ▼
/usr/local/bin/factory_reset.sh
   1. 校验 /data/factory/rootfs.img.gz.sha256
   2. 写入持久 marker /data/.factory_reset_pending
   3. pivot_root -> tmpfs
   4. dd if=rootfs.img.gz of=/dev/disk/by-partlabel/rootfs
   5. reboot -f
        │
        ▼
[新 rootfs 启动]
   systemd
     └─ openclaw-factory-init.service
            │
            ▼
   /usr/local/bin/openclaw_factory_init.sh
       检测 /data/.factory_reset_pending：
         存在 → 从 /data/openclaw-template 重建 ~/.openclaw
                ensure_gateway_service
                rm marker
         不存在 → 仅记录日志退出（普通启动路径）
            │
            ▼
   systemd user (linger) → openclaw-gateway.service active
```

### 2.1 数据分布

| 路径 | 用途 | 备注 |
|---|---|---|
| `/dev/disk/by-partlabel/rootfs` | 系统 rootfs，`/dev/mmcblkXp6` 动态解析 | 通过 by-partlabel，避免分区号变化 |
| `/dev/disk/by-partlabel/userdata` | `/data` 持久分区 | 同上 |
| `/data/factory/rootfs.img.gz` | 恢复出厂 rootfs 镜像（gzip 压缩块级镜像） | dd 块级生成 |
| `/data/factory/rootfs.img.gz.sha256` | 镜像校验和 | sha256sum 标准格式 |
| `/data/openclaw-template` | OpenClaw 默认状态模板（user:user） | 用于恢复出厂重建 |
| `/data/openclaw-template.factory` | 工厂回退模板（root:root） | 用户模板缺失时回退 |
| `/data/openclaw-persist` | OpenClaw 持久数据 | 不会被恢复出厂清空 |
| `/data/.factory_reset_pending` | 恢复出厂 marker | 区分普通启动 vs 恢复后启动 |
| `/run/openclaw-factory-init.done` | 单次启动 stamp | 同次启动不重复执行 |

### 2.2 关键脚本与服务

| 文件 | 角色 |
|---|---|
| `factory_reset.sh` | 恢复出厂主流程：tmpfs/pivot + dd 刷写 + 写 marker + reboot |
| `factory_reset_monitor.sh` | 监听 `/dev/input/by-path/platform-adc-keys-event`，长按 5s 触发恢复 |
| `factory-reset-monitor.service` | 上面脚本的 systemd 单元 |
| `openclaw_factory_init.sh` | marker 触发型 OpenClaw 重建 + Gateway 安装 |
| `openclaw-factory-init.service` | 上面脚本的 systemd 单元（multi-user.target） |
| `rebuild_openclaw_base.sh` | 在原厂 rootfs 上从零重建用户 + Node + OpenClaw + 模板 + Gateway |
| `diag_idle.sh` / `diag_idle2.sh` | 安全的只读诊断脚本（避免 PowerShell 引号坑） |

### 2.3 用户与运行时

- **用户**：`bearkey` 已重命名为 `user`，UID/GID 1000，HOME `/home/user`。
- **Node**：v24.15.0，`/opt/node-v24.15.0-linux-arm64`。
- **OpenClaw**：`OpenClaw 2026.5.6 (c97b9f7)`，`npm install -g openclaw`。
- **OpenClaw 初始化**（非交互）：
  ```bash
  openclaw onboard --mode local --non-interactive --accept-risk \
    --auth-choice skip --workspace /home/user/.openclaw/workspace \
    --skip-daemon --skip-channels --skip-search \
    --skip-skills --skip-ui --skip-health
  ```
- **持久数据**：
  ```text
  /home/user/.openclaw/persistent-data -> /data/openclaw-persist
  ```
- **Gateway 自启动**：
  ```text
  loginctl enable-linger user
  systemctl --user enable openclaw-gateway.service
  监听 127.0.0.1:18789 / [::1]:18789
  ```

---

## 3. 关键设计决策

### 3.1 marker 机制隔离“恢复出厂” vs “普通重启”

- 普通启动路径下 `openclaw_factory_init.sh` 只做：
  ```text
  No factory reset marker found; keeping current OpenClaw state
  touch /run/openclaw-factory-init.done
  exit 0
  ```
  **不删 `~/.openclaw`、不复制模板、不动 Gateway service**。
- 这样 OpenClaw 用户配置（包括运行中产生的会话、Token、自定义模型设置）完全保留。
- Gateway 普通启动路径完全交给 OpenClaw 自己安装的 systemd user service + linger，恢复脚本不参与。

### 3.2 marker 写在 stage2 dd 之前

- `factory_reset.sh` 在 pivot 到 tmpfs 后、`dd` 刷写前写：
  ```bash
  echo "pending" > /data/.factory_reset_pending
  ```
- 因为 marker 在 `/data`（userdata 分区），rootfs 被 dd 覆盖也不会丢；新启动的 rootfs 看见 marker 就重建。

### 3.3 块级镜像 + sha256 校验

- 镜像生成方式（**最终采用、最简单稳定**）：
  ```bash
  dd if=/dev/disk/by-partlabel/rootfs bs=4M status=progress | gzip -1 > /data/factory/rootfs.img.gz
  sha256sum rootfs.img.gz > rootfs.img.gz.sha256
  ```
- 在线 dd 当前 rootfs 看似不严格离线，但实际验证可正常刷回并启动，符合最初成功路径。
- 刷写前在 stage2 校验：
  ```bash
  sha256sum -c rootfs.img.gz.sha256 || reboot -f
  ```
  校验失败直接重启，不破坏现有 rootfs。

### 3.4 动态分区解析

- 不写死 `/dev/mmcblkXp6`，统一用：
  ```bash
  ROOTFS_DEV="$(readlink -f /dev/disk/by-partlabel/rootfs)"
  USERDATA_DEV="$(readlink -f /dev/disk/by-partlabel/userdata)"
  ```
- 实测同一块板子重启后会在 `mmcblk1pX` 与 `mmcblk2pX` 之间切换，by-partlabel 是唯一稳定方式。

### 3.5 tmpfs/pivot_root 静态环境

- 刷 rootfs 前必须释放 rootfs 设备，否则 `dd` 会与正在使用的文件系统冲突。
- 使用 `busybox-static` + tmpfs，构造极小的根：
  ```text
  /bin/{busybox + symlinks: sh dd sync reboot mount umount kill sleep echo cat
        mkdir mknod ls ps grep awk sed readlink sort gzip sha256sum basename ...}
  ```
- pivot_root 后 kill 还在引用旧 root 的进程，递归 lazy umount，最终 `dd | gzip -dc → /dev/...`。

### 3.6 PATH 与 systemd 环境

- `openclaw_factory_init.service` 在 systemd 环境下找不到 `openclaw`，加上：
  ```bash
  export PATH=/opt/node-v24.15.0-linux-arm64/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin
  ```
- `runuser -u user -- env HOME=... XDG_RUNTIME_DIR=/run/user/1000 ...` 确保以 `user` 身份执行 user-bus 操作。

---

## 4. 踩过的坑（必读）

### 4.1 文件级 fresh ext4 镜像导致刷完无法启动 ❌

最初尝试用 `mkfs.ext4` + 文件级 `cp -a` 生成“干净”镜像，刷完后 ADB 不上线。  
**结论**：本板子需要保留 rootfs 块级布局（journal、特性、xattr、SELinux 标签等），不要走文件级重建。

### 4.2 离线 fsck 在“正在运行的根”上不可行 ❌

尝试在 tmpfs/pivot 后对 `/dev/.../rootfs` 跑 `e2fsck -fy`：
```text
/dev/mmcblkXp6 is in use.
e2fsck: Cannot continue, aborting.
```
即便 pivot_root，内核仍把 rootfs 设备视为在用。  
**结论**：要彻底离线 fsck 必须用外部 recovery / initramfs / 烧录维护模式，板内自修复不可靠。  
当前 rootfs 在重启复查后未再出现严重 ext4 错误，故继续使用并块级备份。

### 4.3 PowerShell 引号转义吞掉 `"..."` 致命坑 ⚠️

下面这条命令在 PowerShell → adb shell 链路上会丢双引号：
```bash
strings /usr/bin/foo | grep -iE "reboot|shutdown|poweroff|sleep|idle" | head -40
```
被实际下发为：
```bash
grep -iE reboot|shutdown|poweroff|sleep|idle
```
bash 把它当成多个管道命令依次执行，相当于真的跑了 `shutdown`，调度系统关机。

**对策**：
- 复杂命令一律写成本地 `.sh` 脚本，`adb push` 后再 `adb shell /tmp/xxx.sh`。
- 仓库中已沉淀 `diag_idle.sh` / `diag_idle2.sh` / `rebuild_openclaw_base.sh` / `offline_fsck_rootfs.sh` 等。

### 4.4 板子不是“自动关机”

排查时一度以为板子有空闲自动关机：
- `/etc/systemd/logind.conf` 没有 `IdleAction*`。
- 没有 cron 关机任务。
- `toybrick.service` / `toybrick-server.sh` 不调用 shutdown/reboot。
- watchdog 仅 `RebootWatchdogSec=10min`（关机超时保护）。

唯一一次 `Shutdown scheduled for ...` 是 4.3 节那次自爆。  
ADB 间歇掉线更像是 `toybrick_usbd` USB gadget 重置（journal 里有 `umount /dev/usb-ffs/adb: target is busy` 一类记录）。

### 4.5 DNS / `/etc/resolv.conf` 被 shell 写坏

直接用 `printf 'nameserver 1.2.3.4\n...'` 在某些 shell 转义路径会写出残缺内容：
```text
nameserver
```
后续 `apt-get update` 一概 `Temporary failure resolving`。  
**对策**：用 `{ echo ...; echo ...; } > /etc/resolv.conf` 或 here-doc，避免 `\n` 被吃掉。

### 4.6 OpenClaw `status` 显示 `Gateway service: disabled`

```text
Gateway service: disabled · unknown
(systemctl --user unavailable: Failed to connect to bus: No medium found)
```
这是 `openclaw status` 在 `runuser` 以 root 调用时拿不到 user bus 的检测局限，**实际 Gateway 是 enabled/active 的**：
```bash
loginctl show-user user                       # Linger=yes
systemctl is-active user@1000.service         # active
runuser -u user -- env HOME=/home/user XDG_RUNTIME_DIR=/run/user/1000 \
  systemctl --user is-active openclaw-gateway.service   # active
ss -ltnp | grep 18789                         # listening
```

---

## 5. 完整复现流程（在原厂 rootfs 上）

按顺序执行。除非明确标注，所有命令都在 `adb shell` 中以 root 运行。

### 5.1 重建 OpenClaw 基线

```bash
# 在主机
adb push rebuild_openclaw_base.sh /tmp/rebuild_openclaw_base.sh
adb shell 'chmod 755 /tmp/rebuild_openclaw_base.sh && /tmp/rebuild_openclaw_base.sh'
```

完成后应满足：
- `getent passwd user` 存在，UID/GID 1000
- `node -v` 输出 `v24.15.0`
- `openclaw --version` 输出 `OpenClaw 2026.5.6 ...`
- `openclaw config validate` 报 `Config valid`
- `/data/openclaw-template`、`/data/openclaw-template.factory`、`/data/openclaw-persist` 三个目录存在
- `loginctl show-user user` 报 `Linger=yes`
- `openclaw-gateway.service` enabled / active，监听 18789

### 5.2 部署恢复出厂脚本与服务

```bash
adb push factory_reset.sh /usr/local/bin/factory_reset.sh
adb push factory_reset_monitor.sh /usr/local/bin/factory_reset_monitor.sh
adb push openclaw_factory_init.sh /usr/local/bin/openclaw_factory_init.sh
adb push factory-reset-monitor.service /etc/systemd/system/
adb push openclaw-factory-init.service /etc/systemd/system/
adb shell 'chmod 755 /usr/local/bin/factory_reset.sh /usr/local/bin/factory_reset_monitor.sh /usr/local/bin/openclaw_factory_init.sh && systemctl daemon-reload && systemctl enable --now openclaw-factory-init.service factory-reset-monitor.service'
```

### 5.3 生成 factory 镜像（最终采用的最简单方式）

```bash
adb shell 'mkdir -p /data/factory && rm -f /data/factory/rootfs.img.gz /data/factory/rootfs.img.gz.sha256 && dd if=/dev/disk/by-partlabel/rootfs bs=4M status=progress | gzip -1 > /data/factory/rootfs.img.gz && cd /data/factory && sha256sum rootfs.img.gz > rootfs.img.gz.sha256 && sync && sha256sum -c rootfs.img.gz.sha256 && ls -lh rootfs.img.gz rootfs.img.gz.sha256'
```

输出 `rootfs.img.gz: OK` 即代表镜像可信。

### 5.4 验证

#### 普通重启
```bash
adb shell reboot
# 等待 ADB 回来
adb shell 'journalctl -b -u openclaw-factory-init.service --no-pager -n 5'
# 应看到：
# [openclaw_factory_init] No factory reset marker found; keeping current OpenClaw state
adb shell 'runuser -u user -- env HOME=/home/user XDG_RUNTIME_DIR=/run/user/1000 \
  PATH=/opt/node-v24.15.0-linux-arm64/bin:/usr/local/bin:/usr/bin:/bin \
  systemctl --user is-active openclaw-gateway.service'
# 应输出 active
```

#### 真实恢复出厂
长按 Recovery 5s，预期日志（节选）：
```text
[monitor] 长按 >= 5s 确认！触发恢复出厂！
[factory_reset] 挂载 tmpfs (128M)...
[factory_reset] 执行 pivot_root...
[stage2] 已进入 tmpfs 根文件系统
[stage2] 卸载旧根分区...
[stage2] 开始 dd 刷写: /data/factory/rootfs.img.gz -> /dev/mmcblkXp6
rootfs.img.gz: OK
... records in/out ...
[stage2] 恢复出厂完成！即将重启...
```

刷机重启后：
```bash
adb shell 'journalctl -b -u openclaw-factory-init.service --no-pager -n 30'
# 应看到：
# Applying OpenClaw template: /data/openclaw-template
# Ensuring OpenClaw Gateway user service
# OpenClaw factory initialization complete
adb shell 'ls /data/.factory_reset_pending 2>/dev/null || echo NO_RESET_MARKER'
# 应输出 NO_RESET_MARKER（已被 init 脚本删除）
```

---

## 6. 当前已验证的最终状态（May 7 2026）

- `user` UID/GID 1000；Node `v24.15.0`；OpenClaw `2026.5.6 (c97b9f7)`；htop 已并入镜像。
- `openclaw-factory-init.service` enabled / active；普通启动路径下不重建。
- `factory-reset-monitor.service` enabled / active；监听 `platform-adc-keys-event`，5s 触发。
- `openclaw-gateway.service` enabled / active；linger=yes；监听 `127.0.0.1/[::1]:18789`。
- `/data/factory/rootfs.img.gz` 2.6G，sha256 校验通过；本机 `factory/` 目录保存同一份。
- 真实长按恢复出厂 + 重启 + OpenClaw 重建 + Gateway 自启动 全链路通过。

---

## 7. 后续建议

- **持久 journal**：当前 `/var/log/journal` 不存在，重启后看不到上一次启动日志。建议：
  ```bash
  mkdir -p /var/log/journal && systemd-tmpfiles --create --prefix /var/log/journal
  systemctl restart systemd-journald
  ```
  方便排查未来的 ADB 掉线 / 异常重启。
- **替换 factory 镜像基线**：未来如果需要更安全的离线镜像，应在外部 recovery / 烧录工具环境从静止 eMMC dump，而不是从运行中的 rootfs。
- **避免 PowerShell 复杂命令**：远程操作通过 `.sh` 脚本下发已成习惯，沿用即可。
- **monitor 服务**：当前长按阈值 5s，按需可在 `factory_reset_monitor.sh` 调整 `LONG_PRESS_SEC`。
