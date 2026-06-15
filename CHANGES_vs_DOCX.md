# RK3576 OpenClaw 预装固件 — 改动点与注意事项

> 更新日期：2026-05-11

---

## 一、系统环境改动

### 1.1 用户名

- 原始镜像用户名为 `bearkey`（更早版本为 `ivicoo`），已重命名为 **`user`**，UID/GID 1000，HOME `/home/user`
- SSH 登录：`ssh user@<IP>`，密码通过 ADB 或 SSH key 访问，无默认密码

### 1.2 Node.js

- 安装位置：`/opt/node-v24.15.0-linux-arm64`
- 版本：v24.15.0（非 apt 包，手动解压）
- systemd 服务中需显式设置 PATH，否则找不到 `openclaw`：
  ```bash
  export PATH=/opt/node-v24.15.0-linux-arm64/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin
  ```

### 1.3 OpenClaw

- 版本：`OpenClaw 2026.5.6 (c97b9f7)`，通过 `npm install -g openclaw` 安装
- 非交互初始化：
  ```bash
  openclaw onboard --mode local --non-interactive --accept-risk \
    --auth-choice skip --workspace /home/user/.openclaw/workspace \
    --skip-daemon --skip-channels --skip-search \
    --skip-skills --skip-ui --skip-health
  ```
- Gateway 自启动：`loginctl enable-linger user` + `systemctl --user enable openclaw-gateway.service`
- 监听地址：`127.0.0.1:18789` / `[::1]:18789`

---

## 二、恢复出厂方案改动

### 2.1 恢复方式：在线仅刷 rootfs（非 RKDevTool 全量刷机）

原始烧录方式（产线初始化）使用 RKDevTool 全量刷所有分区（uboot/boot/recovery/rootfs/userdata）。

**本项目的恢复出厂只刷 rootfs 分区，userdata 完全保留：**

```
[长按 Recovery ≥ 5s]
    ↓
factory-reset-monitor.service
    ↓
factory_reset.sh
    1. pivot_root → tmpfs 最小根（busybox-static）
    2. sha256 校验 /data/factory/rootfs.img.gz
    3. dd 写入 /dev/disk/by-partlabel/rootfs
    4. 写 marker /data/.factory_reset_pending
    5. 自动重启
    ↓
openclaw-factory-init.service（新 rootfs 首次启动）
    检测 marker → 从 /data/openclaw-template 重建 ~/.openclaw
    → ensure Gateway → 删除 marker
```

### 2.2 marker 机制（普通启动不重建 OpenClaw）

| `/data/.factory_reset_pending` 状态 | `openclaw_factory_init.sh` 行为 |
|---|---|
| **存在**（恢复出厂后首次启动） | 重建 `~/.openclaw`，确保 Gateway 启动，删除 marker |
| **不存在**（普通重启） | 仅记日志退出，不触碰任何 OpenClaw 配置 |

普通重启时 OpenClaw 的会话、Token、模型配置完全保留。

### 2.3 rootfs 镜像格式

- 使用块级 gzip 镜像（`dd | gzip -1`），而非文件级 fresh ext4
- **文件级 fresh ext4 镜像刷完无法启动**（丢失 journal/xattr/SELinux 标签等），此路已验证不可行
- 镜像存放：`/data/factory/rootfs.img.gz`，配套 `/data/factory/rootfs.img.gz.sha256`

### 2.4 动态分区解析

同一块板子重启后分区号会在 `mmcblk1pX` / `mmcblk2pX` 之间漂移，脚本中统一使用：

```bash
ROOTFS_DEV="$(readlink -f /dev/disk/by-partlabel/rootfs)"
USERDATA_DEV="$(readlink -f /dev/disk/by-partlabel/userdata)"
```

---

## 三、数据目录结构

| 路径 | 说明 |
|---|---|
| `/data/factory/rootfs.img.gz` | 恢复出厂 rootfs 镜像 |
| `/data/factory/rootfs.img.gz.sha256` | 镜像校验和 |
| `/data/openclaw-template` | 恢复出厂后导入 `~/.openclaw` 的模板（user:user，可自定义） |
| `/data/openclaw-template.factory` | 工厂回退模板（root:root，模板目录缺失时使用） |
| `/data/openclaw-persist` | OpenClaw 持久数据，**不被恢复出厂清空** |
| `~/.openclaw/persistent-data` | 符号链接 → `/data/openclaw-persist` |
| `/data/.factory_reset_pending` | 恢复出厂 marker |

> `/data/openclaw-template` 可手动修改（如预置模型配置、API key 等），每次恢复出厂后自动导入，无需重新配置。

---

## 四、`/data` 持久数据说明

恢复出厂**只刷 rootfs 分区**，`/data`（userdata 分区）完全不动。但 `/data` 下各目录的处理方式不同：

| 路径 | 恢复出厂后 | 说明 |
|---|---|---|
| `/data/factory/` | **保留** | 镜像文件本身，不修改 |
| `/data/openclaw-persist/` | **保留** | 用户持久数据，永不清空 |
| `/data/openclaw-template/` | **保留** | 模板源文件，被读取但不删除 |
| `/home/user/.openclaw/` | **重建** | 从模板重新复制（rootfs 上，随 rootfs 刷新） |
| `/data/.factory_reset_pending` | **启动后删除** | marker 由 `openclaw_factory_init.sh` 清理 |

### 哪些数据放 `/data/openclaw-persist`（跨恢复出厂保留）

- 用户上传的文件、导出内容、项目产物
- 用户显式要求保存的记忆/笔记
- 任何需要在恢复出厂后仍然存在的用户数据

在 OpenClaw 内部可通过以下路径访问：

```text
~/.openclaw/persistent-data  →  /data/openclaw-persist（符号链接）
```

### 哪些数据在 `~/.openclaw`（恢复出厂会重置）

- 会话记录、临时缓存、日志
- OpenClaw 内部状态（可替换的运行时数据）
- 恢复出厂后从 `/data/openclaw-template` 重新初始化

### 预置配置的方式

如需让恢复出厂后自动带上某些配置（模型设置、API key 等），修改 `/data/openclaw-template` 中对应文件，下次恢复出厂时自动生效：

```bash
# 示例：修改模板中的配置
vi /data/openclaw-template/config.json
```

---

## 五、注意事项

### ⚠️ 刷机过程中严禁手动重启

触发恢复出厂后**必须等待板子自动重启**，不得断电或手动重启。

- dd 写 rootfs 之前 marker 已写入 `/data`
- 若 dd 未完成就中断，rootfs 损坏 + marker 残留 → 下次启动失败 → **变砖**
- 恢复方法：只能通过 RKDevTool 全量重刷所有分区

正常流程日志末尾会出现：
```
[stage2] 恢复出厂完成！即将重启...
```
看到此行后等待自动重启即可。

### ⚠️ sha256 校验失败会直接重启

```bash
sha256sum -c rootfs.img.gz.sha256 || reboot -f
```

镜像损坏时直接重启，不会写入 rootfs，当前系统安全。

### ⚠️ `openclaw status` 显示 Gateway disabled 是假象

在 `runuser` / root 环境下 `openclaw status` 无法连接 user bus，显示 `Gateway service: disabled`，但实际 Gateway 是 active 的。以下命令才是准确判断：

```bash
runuser -u user -- env HOME=/home/user XDG_RUNTIME_DIR=/run/user/1000 \
  systemctl --user is-active openclaw-gateway.service   # 应输出 active
ss -ltnp | grep 18789                                   # 应看到监听
```

### ⚠️ PowerShell → adb shell 引号陷阱

在 PowerShell 中直接拼接含双引号的复杂命令会被吞掉，例如：

```powershell
# 危险！双引号被吃掉后 grep 参数错误，可能触发 shutdown
adb shell "grep -iE \"reboot|shutdown\" /some/file"
```

**对策**：复杂命令写成 `.sh` 脚本，`adb push` 后再执行，仓库中已沉淀所有操作脚本。

### ⚠️ `/etc/resolv.conf` 写法

用 `printf 'nameserver x.x.x.x\n'` 在某些 shell 下 `\n` 会被吃掉，导致 DNS 损坏、`apt-get update` 失败。正确写法：

```bash
{ echo nameserver 223.5.5.5; echo nameserver 8.8.8.8; } > /etc/resolv.conf
```

---

## 五、恢复出厂操作步骤（现场）

1. PC 端开监控窗口：
   ```bash
   adb shell 'journalctl -u factory-reset-monitor.service -u openclaw-factory-init.service -f'
   ```
2. 板子上**按住 Recovery 键 ≥ 5 秒**，松开
3. 观察日志，等待"恢复出厂完成！即将重启..."后放手
4. 等待 ADB 重新上线（约 1~3 分钟）
5. 验证：
   ```bash
   adb shell 'ls /data/.factory_reset_pending 2>/dev/null || echo NO_MARKER'
   # 应输出 NO_MARKER
   adb shell 'journalctl -b -u openclaw-factory-init.service --no-pager -n 10'
   # 应看到 "Applying OpenClaw template" 和 "OpenClaw factory initialization complete"
   ```
