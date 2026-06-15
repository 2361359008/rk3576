# RK3576 Ubuntu 桌面图标配置操作手册

**适用设备**：RK3576 / TOYBRICK 板，Ubuntu 24.04（GNOME 桌面）  
**连接方式**：ADB（USB 数据线连接 PC，执行 `adb shell`）  
**操作人员**：无需 Linux 开发背景，按步骤执行即可

---

## 前置条件

1. PC 上已安装 ADB 驱动，执行以下命令确认设备在线：
   ```bash
   adb devices
   ```
   应看到类似输出（`device` 表示连接正常）：
   ```
   List of devices attached
   TOYBRICK        device
   ```

2. HDMI 显示器已连接并显示 GNOME 桌面。

---

## 一、在桌面显示应用图标（以 Firefox 为例）

### 背景说明

GNOME 桌面默认不显示桌面图标，需要启用 **Desktop Icons NG（DING）** 扩展。  
该扩展在板子上**已预装**，只需通过 ADB 启用即可，无需下载安装任何软件。

---

### 步骤 1：启用桌面图标扩展

在 PC 的命令行（cmd 或 PowerShell）执行：

```bash
adb shell su - rockchip -s /bin/bash -c "DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus gnome-extensions enable ding@rastersoft.com"
```

执行后无报错即表示成功。

验证是否已启用：

```bash
adb shell su - rockchip -s /bin/bash -c "DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus gsettings get org.gnome.shell enabled-extensions"
```

输出应包含 `'ding@rastersoft.com'`：

```
['ding@rastersoft.com']
```

---

### 步骤 2：将 Firefox 快捷方式放到桌面

```bash
adb shell "cp /usr/share/applications/firefox.desktop /home/rockchip/Desktop/ && chmod +x /home/rockchip/Desktop/firefox.desktop && chown rockchip:rockchip /home/rockchip/Desktop/firefox.desktop"
```

验证文件已存在：

```bash
adb shell "ls -lh /home/rockchip/Desktop/"
```

应看到 `firefox.desktop` 文件列表。

---

### 步骤 3：重启 GNOME 桌面（使扩展生效）

```bash
adb shell "systemctl restart gdm3"
```

> ⚠️ 执行后 HDMI 屏幕会短暂黑屏（1～3 秒），然后回到登录/桌面界面，属正常现象。

---

### 步骤 4：在桌面允许图标运行

重启桌面后，HDMI 屏幕上的桌面应显示 Firefox 图标。

- 如果图标显示为**灰色**或带问号，在 HDMI 屏幕上**右键单击图标**，选择 **"Allow Launching"**（允许运行）。
- 之后图标恢复正常，双击即可启动 Firefox。

---

## 二、为其他应用添加桌面图标

所有已安装应用的 `.desktop` 文件均位于 `/usr/share/applications/`。

### 查看所有可用应用

```bash
adb shell "ls /usr/share/applications/"
```

### 将任意应用放到桌面（通用命令）

把下面命令中的 `应用名.desktop` 替换为实际文件名：

```bash
adb shell "cp /usr/share/applications/应用名.desktop /home/rockchip/Desktop/ && chmod +x /home/rockchip/Desktop/应用名.desktop && chown rockchip:rockchip /home/rockchip/Desktop/应用名.desktop"
```

**示例**（添加文本编辑器）：

```bash
adb shell "cp /usr/share/applications/org.gnome.gedit.desktop /home/rockchip/Desktop/ && chmod +x /home/rockchip/Desktop/org.gnome.gedit.desktop && chown rockchip:rockchip /home/rockchip/Desktop/org.gnome.gedit.desktop"
```

---

## 三、删除桌面图标

```bash
adb shell "rm /home/rockchip/Desktop/firefox.desktop"
```

---

## 四、常见问题

| 问题 | 可能原因 | 解决方法 |
|------|----------|----------|
| 桌面没有图标显示 | DING 扩展未生效 | 重新执行步骤 3 重启桌面 |
| 图标显示为灰色 | 扩展未信任该文件 | 在屏幕上右键图标 → Allow Launching |
| `adb devices` 无设备 | USB 未连接或驱动未装 | 重插 USB，检查 PC ADB 驱动 |
| 命令提示 `No such file` | 应用未安装或文件名有误 | 用 `ls /usr/share/applications/` 查正确文件名 |
| 执行 gdm3 重启后无显示 | 等待时间不足 | 等待 5～10 秒后屏幕会自动恢复 |

---

## 五、关键信息速查

| 项目 | 值 |
|------|----|
| 设备用户名 | `rockchip` |
| 桌面路径 | `/home/rockchip/Desktop/` |
| 应用库路径 | `/usr/share/applications/` |
| GNOME 扩展 ID | `ding@rastersoft.com` |
| 用户 UID | `1000` |
| D-Bus 路径 | `/run/user/1000/bus` |

---

*文档生成日期：2026-05-20*
