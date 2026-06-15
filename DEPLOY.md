# RK3576 OpenClaw 恢复出厂 — 部署流程


## 1. 安装 busybox-static（`必需）


adb push d:\rk3576\install_busybox_static.sh /tmp/install_busybox_static.sh
adb shell 'chmod 755 /tmp/install_busybox_static.sh && /tmp/install_busybox_static.sh'

## 2. 推送恢复出厂镜像到 `/data/factory/`


adb shell 'mkdir -p /data/factory'
adb push d:\rk3576\factory\rootfs.clean.img.gz /data/factory/rootfs.img.gz
adb shell 'cd /data/factory && sha256sum rootfs.img.gz > rootfs.img.gz.sha256 && sha256sum -c rootfs.img.gz.sha256'
```
## 3. 用镜像替换原厂 rootfs


adb push d:\rk3576\factory_reset.sh /usr/local/bin/factory_reset.sh
adb shell 'chmod 755 /usr/local/bin/factory_reset.sh && /usr/local/bin/factory_reset.sh'

ADB 会断开几十秒到几分钟，等板子重启回来。



## 4. 重建 `/data` 上的模板与持久数据目录




adb push d:\rk3576\rebuild_data_dirs.sh /tmp/rebuild_data_dirs.sh
adb shell 'chmod 755 /tmp/rebuild_data_dirs.sh && /tmp/rebuild_data_dirs.sh && cat /tmp/rebuild_data_dirs.log | tail -20'



## 5. 真长按 Recovery 触发恢复

PC 端开一个实时日志窗口：


adb shell 'journalctl -u factory-reset-monitor.service -u openclaw-factory-init.service -f '

板子上**按住 Recovery 键 ≥ 5 秒**，预期：

```text
[monitor] 长按 >= 5s 确认！触发恢复出厂！
[factory_reset] 挂载 tmpfs (128M)...
[stage2] 开始 dd 刷写: ... -> /dev/mmcblk?p6
rootfs.img.gz: OK
... records in/out ...
[stage2] 恢复出厂完成！即将重启...
```


## 6. 安装 htop

如果 DNS 为空，先写入 nameserver：

```bash
{ echo nameserver 223.5.5.5; echo nameserver 119.29.29.29; echo nameserver 8.8.8.8; } > /etc/resolv.conf
```

安装并验证：

```bash
apt-get update && apt-get install -y htop
htop --version
```

如果在 `adb shell` 里直接运行 `htop` 报 `Error opening terminal: unknown`，先设置终端类型：

```bash
export TERM=xterm-256color
htop
```


## 7. SSH 与 OpenClaw 功能测试

PC 端先启用板子 SSH 服务：

```powershell
adb shell 'ssh-keygen -A && systemctl reset-failed ssh.service && systemctl enable --now ssh.service && systemctl status ssh.service --no-pager -n 10 && ss -ltnp | grep ":22 "'
```

PC 端先测试 SSH 登录：

```powershell
ssh user@192.168.2.24
```

如果提示主机指纹变化，先清理旧记录后重连：

```powershell
ssh-keygen -R 192.168.2.24
ssh user@192.168.2.24
```

登录到板子后测试 OpenClaw TUI：

```bash
openclaw tui
```

再测试 Gateway 重启：

```bash
openclaw gateway restart
```



