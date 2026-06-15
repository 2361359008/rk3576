# RK3576 eMMC rootfs 恢复出厂方案

## 原理

通过 `pivot_root` 将根文件系统切换到 tmpfs（内存），释放 eMMC rootfs 分区，
然后用 `dd` 从预留的出厂镜像分区覆写 rootfs，最后重启完成恢复出厂。

## 文件说明

| 文件 | 用途 |
|------|------|
| `factory_reset.sh` | 核心恢复出厂脚本（pivot_root + dd） |
| `factory_reset_monitor.sh` | GPIO 按键监听守护进程 |
| `factory-reset-monitor.service` | systemd 服务单元文件 |

## 前置条件

1. **eMMC 分区表** 需预留一个 `factory` 分区存放出厂 rootfs 镜像
2. **静态编译的 busybox** — pivot_root 后在 tmpfs 中运行所有命令
3. **GPIO 按键** — DTS 中配置好 `gpio-keys` 节点

## 部署步骤

```bash
# 1. 准备静态编译 busybox（交叉编译或使用预编译版）
#    确保目标板上有 /usr/bin/busybox（静态链接版本）
file /usr/bin/busybox
# 输出应包含 "statically linked"

# 2. 拷贝脚本到目标板
scp factory_reset.sh       root@<device>:/usr/local/bin/
scp factory_reset_monitor.sh root@<device>:/usr/local/bin/
chmod +x /usr/local/bin/factory_reset*.sh

# 3. 安装 systemd 服务
scp factory-reset-monitor.service root@<device>:/etc/systemd/system/
ssh root@<device> "systemctl daemon-reload && systemctl enable --now factory-reset-monitor"

# 4. 确认 factory 分区已写入出厂镜像
#    在烧录固件时，factory 分区应包含原始 rootfs 镜像
dd if=rootfs.img of=/dev/mmcblk0p6 bs=4M conv=fsync
```

## 分区规划示例（parameter.txt）

```
# RK3576 分区表示例
CMDLINE: mtdparts=rk29xxnand:
0x00002000@0x00004000(uboot),
0x00002000@0x00006000(trust),
0x00010000@0x00008000(boot),
0x00200000@0x00018000(rootfs),
0x00100000@0x00218000(userdata),
0x00200000@0x00318000(factory),
-@0x00518000(unused)
```

## 注意事项

- `factory_reset.sh` 中的 `FACTORY_PART` 和 `ROOTFS_PART` 必须根据实际分区号修改
- **factory 分区大小必须 >= rootfs 分区大小**
- busybox 必须是 **静态链接** 版本，否则 pivot_root 后动态库不可用
- pivot_root 前尽量多停止服务，减少卸载旧根时的进程占用
- 如果使用 overlayfs，需要先卸载 overlay 再做 pivot_root
- 建议在 dd 前后加 LED 闪烁提示用户当前状态（避免误断电）
