# Factory Reset 显示流程设计文档

## 1. 概述

本文档描述 RK3576 平台出厂恢复（factory reset）过程中，**全屏进度显示界面**的完整设计，涵盖 Qt EGLFS UI 程序、主控脚本状态同步机制、pivot_root 环境迁移，以及双通道容错显示策略。

### 目标

- 刷机全程在 HDMI 显示器上展示**全屏进度界面**（标题 + 消息 + 进度条 + 警告）
- pivot_root 切换根文件系统后 UI **无缝衔接**，不中断显示
- Qt 不可用时**自动退化**到 TTY 字符界面
- 对后续开发者**可复现、可调试**

---

## 2. 架构总览

```
┌──────────────────────────────────────────────────────────────────────┐
│                         factory_reset.sh (Stage 1)                   │
│  - 原始 rootfs 中运行                                                │
│  - 停止服务、构建 tmpfs 根、拷贝 Qt+依赖、pivot_root                  │
└────────────────────────────┬─────────────────────────────────────────┘
                             │ pivot_root + exec
                             ▼
┌──────────────────────────────────────────────────────────────────────┐
│                         /bin/stage2.sh (Stage 2)                      │
│  - tmpfs 内存根中运行                                                 │
│  - 卸载旧根、dd 刷入镜像、e2fsck 修复、reboot                         │
└────────────────────────────┬─────────────────────────────────────────┘
                             │ 每个步骤调用 screen()
         ┌───────────────────┼───────────────────┐
         ▼                   ▼                   ▼
┌─────────────────┐  ┌───────────────┐  ┌─────────────────┐
│ Qt EGLFS 全屏UI  │  │ TTY 字符界面   │  │ log() 日志输出  │
│ (HDMI 主显示)    │  │ (串口/调试备用) │  │ (stderr/stdout) │
└─────────────────┘  └───────────────┘  └─────────────────┘
```

---

## 3. 组件说明

### 3.1 Qt 显示程序

**文件**: `factory_reset_qt_display.cpp`
**编译产物**: `/usr/local/bin/factory_reset_qt_display`

#### 3.1.1 命令行参数

| 参数 | 说明 | 默认值 |
|------|------|--------|
| `argv[1]` | 窗口标题 | `FACTORY RESET` |
| `argv[2]` | 初始消息文本 | `Preparing recovery environment` |
| `argv[3]` | 初始进度 0-100 | `0` |
| `argv[4]` | 自动退出秒数（0=不自动退出） | `0` |
| `argv[5]` | 状态文件路径 | `/run/factory_reset_ui.status` |

#### 3.1.2 界面布局（垂直居中）

```
┌──────────────────────────────────────────────┐
│                                              │
│            FACTORY RESET                     │  ← 46pt 粗体, #ffffff
│                                              │
│     Preparing recovery environment…          │  ← 28pt, #8ee6ff
│                                              │
│     ████████████░░░░░░░░░░░░░░░░░░░░░░       │  ← QProgressBar 0-100%
│                                              │
│          DO NOT POWER OFF                    │  ← 34pt 粗体, #ffcc66
│                                              │
└──────────────────────────────────────────────┘
```

- 背景色: `#07111f`（深蓝黑）
- 进度条已完成部分: `#22c55e`（绿色）
- 进度条边框: `#3b82f6`（蓝色）

#### 3.1.3 状态更新机制

程序使用 `QTimer` 每 **500ms** 轮询状态文件，格式如下：

```
第1行: 标题文本
第2行: 消息文本
第3行: 进度值 (0-100 整数)
第4行: UI 语言码（可选，缺省为英文）
```

示例（中文）：
```
恢复出厂设置
步骤 5/6：正在刷写 rootfs 镜像...
60
zh_CN
```

示例（英文）：
```
FACTORY RESET
Step 5/6: flashing rootfs image...
60
en
```

- 只写了第 1 行 → 仅更新标题
- 写了前 2 行 → 仅更新标题 + 消息
- 写了 3 行 → 全部更新（语言默认英文）
- 写了 4 行 → 全部更新，并根据语言码切换警告语
- 进度值超出 0-100 会被钳位到有效范围

#### 3.1.5 双语显示

Qt 程序每次轮询状态文件时读取第 4 行语言码，并**实时**切换底部警告语：

| 语言码 | 警告语 |
|--------|--------|
| `zh_CN`、`zh_TW`、`zh*` 开头 | `请勿断电` |
| 其他 / 缺省 | `DO NOT POWER OFF` |

核心判断逻辑（`factory_reset_qt_display.cpp`）：

```cpp
if (lines.size() > 3) {
    const QString lang = lines[3].trimmed().toLower();
    warnLabel->setText(
        lang.startsWith(QStringLiteral("zh"))
            ? QStringLiteral("请勿断电")
            : QStringLiteral("DO NOT POWER OFF")
    );
}
```

标题和消息文本由脚本通过状态文件第 1、2 行直接传入（已翻译），Qt 程序本身无需维护翻译表。

#### 3.1.6 环境变量

| 变量 | 值 | 说明 |
|------|-----|------|
| `QT_QPA_PLATFORM` | `eglfs` | 使用 EGLFS 平台插件 |
| `QT_QPA_EGLFS_INTEGRATION` | `eglfs_kms` | KMS/DRM 后端 |
| `QT_QPA_EGLFS_KMS_CONFIG` | `/run/factory_reset_qt_kms.json` | KMS 配置文件路径（运行时生成） |

#### 3.1.7 编译要求

- Qt 6，需包含 `Qt6::Widgets` 模块
- 平台插件: `libqeglfs.so`
- EGL 设备集成插件: `libqeglfs-kms-integration.so`
- 字体（英文）: DejaVu Sans（`/usr/share/fonts/truetype/dejavu/`）
- 字体（中文）: Noto CJK（`/usr/share/fonts/opentype/noto/` 或 `/usr/share/fonts/truetype/noto/`）、文泉驿（`/usr/share/fonts/truetype/wqy/`）

编译命令示例：
```bash
# 在板端直接编译（推荐，避免交叉编译环境差异）
mkdir -p /tmp/qt-build && cd /tmp/qt-build
cmake -DCMAKE_BUILD_TYPE=Release \
      -DCMAKE_PREFIX_PATH=/usr/lib/aarch64-linux-gnu/cmake \
      /usr/local/src/factory_reset_qt_display
make -j4
cp factory_reset_qt_display /usr/local/bin/
```

### 3.2 KMS 配置文件

**文件**: `qt-eglfs-kms.json`（运行时复制到 `/run/factory_reset_qt_kms.json`）

```json
{
  "device": "/dev/dri/card0",
  "hwcursor": false,
  "pbuffers": true,
  "outputs": [
    { "name": "HDMI-A-1", "mode": "1920x1080" }
  ]
}
```

| 字段 | 说明 |
|------|------|
| `device` | DRM 设备节点 |
| `hwcursor` | `false` — 禁用硬件光标，减少 DRM 冲突 |
| `pbuffers` | `true` — 启用像素缓冲 |
| `outputs[].name` | 输出接口名称，通过 `ls /sys/class/drm/` 确认 |
| `outputs[].mode` | 分辨率，支持 `1920x1080`、`1280x720` 等 |

### 3.3 主控脚本

**文件**: `factory_reset.sh`（Stage 1）+ 内嵌 `stage2.sh`（Stage 2）

#### 3.3.1 `start_qt_ui()` — 启动 Qt UI

```bash
start_qt_ui() {
    [ -x "$QT_DISPLAY" ] || return 0          # 1. Qt 不存在 → 跳过
    [ -e /dev/dri/card0 ] || return 0          # 2. 无 GPU → 跳过
    if ps | grep -F "$QT_DISPLAY" | grep -v grep >/dev/null 2>&1; then
        return 0                                # 3. 已在运行 → 跳过
    fi
    write_qt_kms_config                         # 4. 生成 KMS 配置
    systemctl stop gdm3 ... || true             # 5. 释放 DRM master
    QT_QPA_PLATFORM=eglfs ... \
        "$QT_DISPLAY" ... &                     # 6. 后台启动
    sleep 1                                     # 7. 等待窗口就绪
}
```

**设计要点**:
- 容错性：任何条件不满足都静默跳过
- 防重复：`ps | grep` 检查，避免 DRM 冲突
- 环境隔离：先杀显示管理器，释放 `/dev/dri/card0` 的 DRM master

#### 3.3.2 `detect_ui_lang()` — 语言检测

```bash
detect_ui_lang() {
    local lang_text=""
    # 优先读取 AccountsService 用户配置
    if [ -f /var/lib/AccountsService/users/ivicoo ]; then
        lang_text="$(grep -E '^(Languages|Language|FormatsLocale)=' \
            /var/lib/AccountsService/users/ivicoo 2>/dev/null || true)"
    fi
    # 补充 LANG 和 locale 环境变量
    lang_text="$lang_text
${LANG:-}
$(locale 2>/dev/null | grep -E '^(LANG|LC_MESSAGES)=' || true)"
    # 匹配所有中文变体
    if printf '%s\n' "$lang_text" | grep -Eiq \
        '(^|[=;_.-])zh([_;.-]|$)|zh_CN|zh_TW|zh_HK|zh_SG'; then
        printf 'zh_CN'
    else
        printf 'en'
    fi
}
```

检测优先级：`AccountsService` 用户语言配置 → `$LANG` 环境变量 → `locale` 输出。在脚本顶部调用一次，结果赋给 `UI_LANG`，并在构建 `stage2.sh` 时通过 `sed` 替换 `__UI_LANG__` 占位符传递到 Stage 2。

#### 3.3.3 `tr_title()` / `tr_msg()` — 文本翻译

```bash
tr_title() {
    case "$1" in
        reset)    [ "$UI_LANG" = "zh_CN" ] && printf '恢复出厂设置' || printf 'FACTORY RESET' ;;
        complete) [ "$UI_LANG" = "zh_CN" ] && printf '恢复出厂完成' || printf 'FACTORY RESET COMPLETE' ;;
        failed)   [ "$UI_LANG" = "zh_CN" ] && printf '恢复出厂失败' || printf 'FACTORY RESET FAILED' ;;
    esac
}

tr_msg() {
    case "$1" in
        stopping)  [ "$UI_LANG" = "zh_CN" ] && printf '步骤 1/6：正在停止系统服务...'      || printf 'Step 1/6: stopping services...' ;;
        ram)       [ "$UI_LANG" = "zh_CN" ] && printf '步骤 2/6：正在准备内存恢复环境...'  || printf 'Step 2/6: preparing RAM recovery environment...' ;;
        flashing)  [ "$UI_LANG" = "zh_CN" ] && printf '步骤 5/6：正在刷写 rootfs 镜像...' || printf 'Step 5/6: flashing rootfs image...' ;;
        completed) [ "$UI_LANG" = "zh_CN" ] && printf '恢复出厂已完成，即将重启...'        || printf 'Factory reset completed successfully. Rebooting now...' ;;
        # ... 其余 case 省略
    esac
}
```

Stage 1 和 Stage 2 各自维护一份相同的 `tr_title`/`tr_msg`，Stage 2 版本通过占位符替换获得 `UI_LANG`。

#### 3.3.4 `screen()` — 更新显示内容

```bash
screen() {
    local title="$1" line1="${2:-}" progress="${3:-0}"

    # 写入状态文件（Qt 每 500ms 轮询），第 4 行为语言码
    printf '%s\n' "$title" "$line1" "$progress" "$UI_LANG" > "$QT_STATUS"

    # 启动或保持 Qt UI
    start_qt_ui

    # 写入 TTY（串口/调试备用显示）
    printf '\033c...' > /dev/tty2
    printf '... %s ... %s%%' "$line1" "$progress" > /dev/tty2
}
```

`$UI_LANG` 由 `detect_ui_lang()` 在脚本初始化时检测，写入状态文件后 Qt 程序实时读取并切换警告语。

**调用示例（中文模式）**：
```bash
screen "$(tr_title reset)" "$(tr_msg flashing)" 60
# 等价于写入:
# 恢复出厂设置
# 步骤 5/6：正在刷写 rootfs 镜像...
# 60
# zh_CN
```

---

## 4. 完整流程时序

```
时间  │ Stage 1 (factory_reset.sh)            │ Stage 2 (stage2.sh)            │ Qt UI 显示
──────┼───────────────────────────────────────┼────────────────────────────────┼─────────────
 0s   │ screen("Preparing..." 5)              │                                │ 标题 + "Preparing..." + 5%
 1s   │ 停止服务                              │                                │
 2s   │ screen("stopping services" 10)        │                                │ "stopping services" + 10%
 3s   │ 挂载 tmpfs, 构建 256M RAM 根          │                                │
 4s   │ screen("preparing RAM..." 20)         │                                │ "preparing RAM..." + 20%
 5s   │ 拷贝 busybox + e2fsck + Qt + 插件     │                                │
 6s   │ screen("switching to recovery" 28)    │                                │ "switching..." + 28%
 7s   │ pivot_root → tmpfs                    │                                │
 8s   │                                       │ exec stage2.sh                 │
 9s   │                                       │ screen("Step 3/6: ..." 35)     │ "Step 3/6" + 35%
10s   │                                       │ 挂载 /data, 杀旧根进程         │
12s   │                                       │ screen("Step 4/6: ..." 45)     │ "Step 4/6" + 45%
14s   │                                       │ 卸载旧根                       │
16s   │                                       │ screen("Step 5/6: verify" 55)  │ "verify image" + 55%
18s   │                                       │ screen("flashing..." 60)       │ "flashing..." + 60%
     │                                       │ while dd 进行中:               │
     │                                       │   每 5s screen(... 70)          │ 每 5s 刷新 + 70%
     │                                       │ dd 完成                        │
     │                                       │ screen("Step 6/6: sync" 85)    │ "syncing..." + 85%
     │                                       │ e2fsck -fy                     │
     │                                       │ screen("checking..." 92)       │ "checking fs" + 92%
     │                                       │ debugfs set_super_value        │
     │                                       │ screen("COMPLETE" 100)         │ "COMPLETE" + 100% (绿满)
     │                                       │ sleep 2; reboot -f             │ 停留 2 秒后重启
```

---

## 5. 关键设计决策与理由

| 决策 | 选择 | 原因 |
|------|------|------|
| 渲染后端 | EGLFS + KMS（非 X11/Wayland） | 刷机环境无窗口系统；直接 DRM 渲染延迟最低 |
| 进程间通信 | 文件轮询 (`/run/factory_reset_ui.status`) | 零依赖，跨 pivot_root 天然可用，脚本只需 `printf` |
| 轮询间隔 | 500ms | 平衡 UI 响应速度与 CPU 占用 |
| Qt + 依赖迁移 | pivot_root 前将所有 .so 复制到 tmpfs | 切换根文件系统后 Qt 仍可运行 |
| 字体 | DejaVu Sans + Noto CJK + WenQuanYi | 英文/特殊符号用 DejaVu，中文字符用 Noto/WQY |
| 双通道显示 | Qt + TTY 并行写入 | Qt 未启动时 TTY 仍可见；串口调试时可用 |
| 初始进度值 | Stage 1 从 5% 开始，Stage 2 从 35% 开始 | 反映两阶段的工作量比例 |
| DRM master 释放 | `systemctl stop gdm3` | 避免显示管理器占用 `/dev/dri/card0` |
| 防重复启动 | `ps \| grep` | 避免多个 Qt 实例争抢 DRM 设备 |
| 双语切换 | 状态文件第 4 行传语言码，Qt 实时读取 | 零依赖；pivot_root 后无需重启 Qt 仍可切换 |
| 翻译架构 | 脚本侧翻译（`tr_title`/`tr_msg`），Qt 只切换警告语 | Qt 程序保持简单；所有文案在 shell 中集中管理 |
| Stage 2 语言传递 | `sed` 替换 `__UI_LANG__` 占位符注入 stage2.sh | Stage 2 在 tmpfs 中运行，无法访问原系统配置 |

---

## 6. 复现清单

### 6.1 文件部署

```
板子上的文件结构:
├── /data/factory/
│   └── rootfs.img.gz            # 出厂镜像（由构建系统生成）
├── /usr/local/bin/
│   └── factory_reset_qt_display  # Qt 显示程序（交叉编译）
├── /etc/factory/
│   └── qt-eglfs-kms.json        # KMS 配置（可选，脚本会动态生成）
├── /usr/bin/
│   ├── busybox                   # 静态编译 busybox
│   └── factory_reset.sh          # 主控脚本
├── /usr/lib/aarch64-linux-gnu/qt6/plugins/
│   ├── platforms/libqeglfs.so
│   └── egldeviceintegrations/libqeglfs-kms-integration.so
└── /usr/share/fonts/truetype/dejavu/   # DejaVu 字体
```

### 6.2 依赖验证

```bash
# 1. 确认 Qt 程序可执行
file /usr/local/bin/factory_reset_qt_display
ldd /usr/local/bin/factory_reset_qt_display

# 2. 确认 DRM 设备存在
ls -la /dev/dri/card0

# 3. 确认 HDMI 输出名称（可能与 HDMI-A-1 不同）
ls /sys/class/drm/ | grep HDMI

# 4. 确认 busybox 为静态编译
file /usr/bin/busybox | grep static
ldd /usr/bin/busybox  # 应该输出 "not a dynamic executable"
```

### 6.3 调试验证

```bash
# 手动测试 Qt 启动（SSH 中设置环境变量）
export QT_QPA_PLATFORM=eglfs
export QT_QPA_EGLFS_INTEGRATION=eglfs_kms
export QT_QPA_EGLFS_KMS_CONFIG=/etc/factory/qt-eglfs-kms.json
/usr/local/bin/factory_reset_qt_display "TEST" "Manual test" 50 10 /tmp/test.status

# 观察 HDMI 是否显示测试界面，10 秒后自动退出

# 查看 Qt 日志
cat /run/factory_reset_qt.log
```

### 6.4 构建集成

在 BoardConfig.mk 或 Yocto recipe 中添加：

```makefile
# 将 Qt 显示程序加入 rootfs
PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/factory_reset_qt_display:$(TARGET_COPY_OUT_VENDOR)/usr/local/bin/factory_reset_qt_display

# 将主控脚本加入 rootfs
PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/factory_reset.sh:$(TARGET_COPY_OUT_VENDOR)/usr/bin/factory_reset.sh

# 将 KMS 配置加入 rootfs
PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/qt-eglfs-kms.json:$(TARGET_COPY_OUT_VENDOR)/etc/factory/qt-eglfs-kms.json
```

---

## 7. 常见问题排查

| 问题 | 可能原因 | 解决方法 |
|------|---------|---------|
| HDMI 黑屏无显示 | DRM master 被占用 | `systemctl stop gdm3`，检查 `fuser /dev/dri/card0` |
| Qt 启动失败 | 缺少 EGLFS 插件 | `ls /usr/lib/*/qt*/plugins/platforms/libqeglfs.so` |
| 进度条不更新 | 状态文件写入失败 | 确认 `/run/` 可写，`df -h /run` |
| pivot_root 后 Qt 崩溃 | 动态库路径丢失 | 确认 `copy_with_libs` 覆盖了所有依赖 |
| HDMI 输出名称不对 | 硬件差异 | `ls /sys/class/drm/` 找到正确名称，修改 JSON |
| 英文字体渲染方块 | 缺失 DejaVu 字体 | `apt install fonts-dejavu-core` |
| 中文字体渲染方块 | 缺失 Noto CJK 或 WenQuanYi 字体 | 检查 `factory_reset.sh` 中 `cp -aL /usr/share/fonts/truetype/noto`、`cp -aL /usr/share/fonts/truetype/wqy` 是否执行成功；`apt install fonts-noto-cjk fonts-wqy-zenhei` |

---

## 8. 相关文件索引

| 文件 | 说明 |
|------|------|
| `factory_reset_qt_display.cpp` | Qt C++ 显示程序源码 |
| `qt-eglfs-kms.json` | EGLFS KMS 配置文件模板 |
| `factory_reset.sh` | 刷机主控脚本（含内嵌 stage2.sh） |
| `/run/factory_reset_ui.status` | 运行时状态文件 |
| `/run/factory_reset_qt_kms.json` | 运行时 KMS 配置 |
| `/run/factory_reset_qt.log` | Qt 程序日志 |
