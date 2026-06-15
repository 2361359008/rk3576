# RK3576 恢复出厂 Qt 图形界面与按键监控

本文档描述 RK3576 恢复出厂功能的 Qt 图形界面和按键监控实现细节。

---

## 1. Qt 图形界面 (factory_reset_qt_display.cpp)

### 1.1 功能概述

`factory_reset_qt_display.cpp` 是一个基于 Qt6 的全屏图形界面应用，用于显示恢复出厂进度和提供三选项选择界面。

### 1.2 技术栈

- **Qt 版本**：Qt6
- **平台插件**：EGLFS (eglfs_kms)
- **显示设备**：`/dev/dri/card0`
- **输出接口**：HDMI-A-1 (1920x1080)

### 1.3 界面组成

#### 标题标签
- 显示当前操作标题（如"恢复出厂设置" / "FACTORY RESET"）
- 字体：46pt，粗体，白色

#### 消息标签
- 显示当前操作描述（如"正在启动恢复出厂流程..." / "Starting factory reset"）
- 字体：28pt，青色 (#8ee6ff)
- 支持自动换行

#### 进度条
- 范围：0-100%
- 显示格式：百分比
- 颜色：绿色块 (#22c55e)，蓝色边框 (#3b82f6)

#### 三个选项按钮
- **恢复系统** / "Restore system"
- **恢复用户数据** / "Restore user data"
- **恢复所有** / "Restore all"
- 样式：深蓝背景 (#0f172a)，白色文字，蓝色边框 (#38bdf8)
- 选中时：背景变为深蓝 (#1d4ed8)，边框变为黄色 (#facc15)

#### 警告标签
- 显示 "DO NOT POWER OFF" / "请勿断电"
- 字体：34pt，粗体，黄色 (#ffcc66)

### 1.4 双语支持

#### 语言检测逻辑

UI 语言通过以下优先级检测：

1. **用户账户语言**：`/var/lib/AccountsService/users/ivicoo` 中的 `Languages=` 字段
   - 如果 `Languages=en;`，UI 使用英文
   - 如果包含 `zh` 相关值，UI 使用中文

2. **系统环境变量**：`LANG`、`LC_MESSAGES`
   - 如果包含 `zh_CN`、`zh_TW`、`zh_HK`、`zh_SG`，UI 使用中文
   - 否则使用英文

#### 语言切换

- 状态文件第 4 行包含 `UI_LANG`（`en` 或 `zh_CN`）
- Qt 界面根据 `UI_LANG` 动态切换所有文本：
  - 标题
  - 消息
  - 按钮文本
  - 警告标签
  - 倒计时提示

### 1.5 键盘导航

#### 支持的快捷键

| 快捷键 | 功能 |
|--------|------|
| 左方向键 | 切换到上一个按钮 |
| 右方向键 | 切换到下一个按钮 |
| Tab | 切换到下一个按钮 |
| Shift + Tab | 切换到上一个按钮 |
| Enter | 点击当前聚焦的按钮 |
| Space | 点击当前聚焦的按钮 |
| Escape | 取消操作，退出应用 |

#### 焦点管理

- 按钮焦点策略：`Qt::StrongFocus`
- 进入选择模式时，自动聚焦到第一个按钮
- 点击按钮后，焦点移回窗口

### 1.6 状态文件通信

#### 状态文件：`/run/factory_reset_ui.status`

格式（4 行）：
```text
标题
消息
进度百分比
UI_LANG (en 或 zh_CN)
```

#### 请求文件：`/run/factory_reset_ui.request`

内容：
```text
select_mode
```

用于触发进入选择模式。

#### 选择文件：`/run/factory_reset_ui.choice`

内容：
```text
rootfs
```
或
```text
userdata
```
或
```text
all
```

用于传递用户选择的恢复模式。

### 1.7 选择模式流程

1. `factory_reset.sh` 写入 `select_mode` 到请求文件
2. Qt 界面检测到请求，显示三个按钮
3. 用户点击按钮，弹出确认对话框
4. 确认后写入选择到选择文件
5. 删除请求文件，隐藏按钮，显示进度条
6. 倒计时 60 秒，超时自动退出

### 1.8 确认对话框

根据选择的模式显示不同的警告信息：

- **恢复系统**："恢复系统将刷写系统分区，用户数据不会被清空。"
- **恢复用户数据**："恢复用户数据将清空并替换 /home 和 /opt。"
- **恢复所有**："恢复所有将恢复系统，并清空用户数据。"

### 1.9 进度条更新

- 每 500ms 读取一次状态文件
- 根据状态文件第 3 行更新进度值
- 进度值范围：0-100%

### 1.10 KMS 配置

Qt EGLFS KMS 配置文件：`/run/factory_reset_qt_kms.json`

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

### 1.11 启动参数

```bash
factory_reset_qt_display [标题] [消息] [进度] [秒数] [状态文件路径]
```

- 标题：窗口标题
- 消息：初始消息
- 进度：初始进度（0-100）
- 秒数：自动退出时间（0 表示不自动退出）
- 状态文件路径：默认 `/run/factory_reset_ui.status`

### 1.12 环境变量

- `QT_QPA_PLATFORM=eglfs`：使用 EGLFS 平台插件
- `QT_QPA_EGLFS_INTEGRATION=eglfs_kms`：使用 KMS 集成
- `QT_QPA_EGLFS_KMS_CONFIG`：KMS 配置文件路径
- `FACTORY_RESET_UI_REQUEST`：请求文件路径（可选）
- `FACTORY_RESET_UI_CHOICE`：选择文件路径（可选）
- `FACTORY_RESET_UI_TIMEOUT`：选择超时时间（可选，默认 60 秒）

---

## 2. 按键监控 (factory_reset_key_monitor.py)

### 2.1 功能概述

`factory_reset_key_monitor.py` 是一个 Python 脚本，用于监控 Recovery 按键，长按触发恢复出厂，短按显示桌面提示。

### 2.2 配置参数

| 参数 | 值 | 说明 |
|------|-----|------|
| `DEVICE` | `/dev/input/by-path/platform-adc-keys-event` | 输入设备路径 |
| `KEY_CODE` | 115 | 按键代码 (KEY_VOLUMEUP) |
| `LONG_PRESS_SEC` | 5 | 长按触发时间（秒） |
| `RESET_SCRIPT` | `/usr/local/bin/factory_reset.sh` | 恢复出厂脚本路径 |
| `PRESS_HINT` | "请按住5s以上即可进入恢复系统设置" | 按键提示文本 |
| `DESKTOP_USER` | "ivicoo" | 桌面用户名 |

### 2.3 工作流程

#### 按键检测

1. 打开输入设备，独占模式（`EVIOCGRAB`）
2. 监听按键事件（按下/释放）
3. 记录按下时间戳

#### 短按处理

- 按下时间 < 5 秒
- 显示桌面 OSD 提示："请按住5s以上即可进入恢复系统设置"
- 提示自动消失（2 秒）

#### 长按处理

- 按下时间 >= 5 秒
- 释放按键时触发恢复出厂
- 执行 `os.execv("/bin/bash", ["/bin/bash", RESET_SCRIPT])`
- 脚本执行后监控进程退出

### 2.4 桌面 OSD 提示

#### 提示内容

```text
请按住5s以上即可进入恢复系统设置
```

#### 提示方式

- 使用 `gdbus` 调用 `org.freedesktop.Notifications.Notify`
- 桌面通知服务显示 OSD 提示
- 自动消失（2 秒）

#### 提示时机

- 短按 Recovery 按键时
- 长按后释放但未达到触发时间时

### 2.5 日志输出

日志格式：

```text
[factory_reset_monitor] Monitoring /dev/input/by-path/platform-adc-keys-event (long press 5s = factory reset)
[factory_reset_monitor] Device grabbed exclusively.
[factory_reset_monitor] Key pressed. 请按住5s以上即可进入恢复系统设置
[factory_reset_monitor] Key released after 3.5s.
[factory_reset_monitor] Short press ignored. 请按住5s以上即可进入恢复系统设置
[factory_reset_monitor] Key released after 9.67s.
[factory_reset_monitor] Long press >= 5s confirmed! Triggering factory reset.
```

### 2.6 systemd 服务

服务文件：`factory-reset-monitor.service`

```ini
[Unit]
Description=Factory Reset Button Monitor (Long Press GPIO)
After=local-fs.target

[Service]
Type=simple
ExecStart=/usr/local/bin/factory_reset_key_monitor.py
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
```

### 2.7 错误处理

#### 设备不存在

```text
[factory_reset_monitor][ERROR] Input device not found: /dev/input/by-path/platform-adc-keys-event
```

#### 脚本执行失败

```text
PermissionError: [Errno 13] Permission denied
```

原因：恢复出厂脚本没有执行权限。

#### DBus 通知失败

```text
[factory_reset_monitor][ERROR] Failed to show desktop hint
```

继续执行，不影响恢复出厂功能。

---

## 3. 集成验证

### 3.1 验证 Qt 界面

#### 手动启动

```bash
QT_QPA_PLATFORM=eglfs QT_QPA_EGLFS_INTEGRATION=eglfs_kms QT_QPA_EGLFS_KMS_CONFIG=/run/factory_reset_qt_kms.json \
    /usr/local/bin/factory_reset_qt_display "恢复出厂设置" "正在启动恢复出厂流程..." 0 0 /run/factory_reset_ui.status
```

#### 预期结果

- 全屏显示 Qt 界面
- 标题："恢复出厂设置"
- 消息："正在启动恢复出厂流程..."
- 进度条：0%
- 警告标签："请勿断电"

### 3.2 验证按键监控

#### 查看日志

```bash
journalctl -u factory-reset-monitor.service -f
```

#### 短按测试

- 短按 Recovery 按键
- 预期：日志显示 "Short press ignored"，桌面显示提示

#### 长按测试

- 长按 Recovery 按键 >= 5 秒
- 预期：日志显示 "Long press >= 5s confirmed! Triggering factory reset"，启动恢复出厂流程

### 3.3 验证三选项模式

#### 触发恢复出厂

```bash
FACTORY_RESET_DRY_RUN=1 /usr/local/bin/factory_reset.sh
```

#### 预期结果

- Qt 界面显示三个按钮
- 可以用键盘导航选择
- 点击按钮后弹出确认对话框
- 确认后进入对应恢复模式

---

## 4. 常见问题

### 4.1 Qt 界面黑屏

**原因**：GDM 未停止，KMS 无法独占显示设备。

**解决**：`factory_reset.sh` 会自动停止 GDM。

### 4.2 按键无响应

**原因**：输入设备路径错误或权限不足。

**解决**：检查 `/dev/input/by-path/platform-adc-keys-event` 是否存在，确保监控服务以 root 运行。

### 4.3 桌面提示不显示

**原因**：DBus 通知服务未运行或用户未登录。

**解决**：确保用户已登录桌面，DBus 会话可用。

### 4.4 语言显示错误

**原因**：`/var/lib/AccountsService/users/ivicoo` 的 `Languages=` 配置错误。

**解决**：检查并修正 `Languages=` 字段，应为 `Languages=en;` 或 `Languages=zh_CN;`。

---

## 5. 文件清单

| 文件 | 路径 | 说明 |
|------|------|------|
| Qt 显示程序 | `/usr/local/bin/factory_reset_qt_display` | Qt 图形界面可执行文件 |
| 按键监控脚本 | `/usr/local/bin/factory_reset_key_monitor.py` | Python 按键监控脚本 |
| 恢复出厂脚本 | `/usr/local/bin/factory_reset.sh` | 主恢复脚本 |
| 监控服务 | `/etc/systemd/system/factory-reset-monitor.service` | systemd 服务单元 |
| 状态文件 | `/run/factory_reset_ui.status` | Qt 状态通信文件 |
| 请求文件 | `/run/factory_reset_ui.request` | Qt 请求通信文件 |
| 选择文件 | `/run/factory_reset_ui.choice` | Qt 选择通信文件 |
| KMS 配置 | `/run/factory_reset_qt_kms.json` | Qt KMS 配置文件 |

---

## 6. 后续优化建议

- **多语言扩展**：支持更多语言（如日语、韩语）
- **主题定制**：支持自定义界面主题颜色
- **声音提示**：按键按下时播放提示音
- **触摸支持**：添加触摸屏支持（如果硬件支持）
- **日志记录**：Qt 界面操作日志记录
