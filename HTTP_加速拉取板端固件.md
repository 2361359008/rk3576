# HTTP 加速拉取板端固件到共享目录

## 适用场景

当 `adb pull` 拉取大文件速度很慢时，可以在 RK3576 板子上临时启动 HTTP 文件服务器，然后在 Windows 侧用 `curl.exe` 通过局域网下载文件。

这种方式适合传输：

```text
rootfs.img.gz
userdata.img.gz
factory.img
```

## 前提条件

- 板子和 Windows 电脑在同一局域网。
- Windows 可以访问目标共享目录。
- 板子有 `python3`。
- 板子的 IP 可通过 `ifconfig` 或 `ip addr` 查看。

示例板子 IP：

```text
192.168.2.36
```

目标共享目录示例：

```text
\\192.168.2.250\软件发布\ftp_临时固件\2.各人员临时固件\fengxl\rk3576\rk3576_ubuntu24.04-2026.5.26
```

## 1. 确认固件产物

在板子上检查：

```sh
ls -lh \
  /data/rockdev/rootfs/rootfs.img.gz \
  /data/rockdev/rootfs/rootfs.img.gz.sha256sum \
  /data/rockdev/userdata/userdata.img.gz \
  /data/rockdev/userdata/userdata.img.gz.sha256 \
  /data/rockdev/factory/factory.img
```

## 2. 在板子上启动 HTTP 服务

在 Windows PowerShell 中执行：

```powershell
adb shell "cd /data/rockdev && python3 -m http.server 8000 --bind 0.0.0.0"
```

该命令会保持运行，不要关闭窗口。

看到类似输出即表示启动成功：

```text
Serving HTTP on 0.0.0.0 port 8000 (http://0.0.0.0:8000/) ...
```

## 3. 在 Windows 侧测试连通性

新开一个 PowerShell 窗口执行：

```powershell
curl.exe -I --max-time 5 "http://192.168.2.36:8000/rootfs/rootfs.img.gz"
```

如果返回：

```text
HTTP/1.0 200 OK
```

说明可以下载。

## 4. 下载到共享目录

在 Windows PowerShell 中执行：

```powershell
$dst='\\192.168.2.250\软件发布\ftp_临时固件\2.各人员临时固件\fengxl\rk3576\rk3576_ubuntu24.04-2026.5.26'

curl.exe -L --fail --retry 3 -C - --output "$dst\rootfs.img.gz" "http://192.168.2.36:8000/rootfs/rootfs.img.gz"
curl.exe -L --fail --retry 3 -C - --output "$dst\userdata.img.gz" "http://192.168.2.36:8000/userdata/userdata.img.gz"
curl.exe -L --fail --retry 3 -C - --output "$dst\factory.img" "http://192.168.2.36:8000/factory/factory.img"
```

参数说明：

- `-L`：允许重定向。
- `--fail`：HTTP 错误时返回失败。
- `--retry 3`：失败时重试 3 次。
- `-C -`：支持断点续传。

## 5. 复制校验文件

校验文件很小，也可以直接用 `adb pull` 或 HTTP 下载。

HTTP 下载方式：

```powershell
curl.exe -L --fail --retry 3 --output "$dst\rootfs.img.gz.sha256sum" "http://192.168.2.36:8000/rootfs/rootfs.img.gz.sha256sum"
curl.exe -L --fail --retry 3 --output "$dst\userdata.img.gz.sha256" "http://192.168.2.36:8000/userdata/userdata.img.gz.sha256"
```

## 6. 确认目标目录文件

```powershell
Get-ChildItem $dst | Where-Object Name -in @(
  'rootfs.img.gz',
  'rootfs.img.gz.sha256sum',
  'userdata.img.gz',
  'userdata.img.gz.sha256',
  'factory.img'
) | Select-Object Name,Length,LastWriteTime
```

## 7. 关闭临时 HTTP 服务

回到运行 HTTP 服务的 PowerShell 窗口，按：

```text
Ctrl+C
```

或者执行：

```powershell
adb shell "pkill -f 'python3 -m http.server 8000' 2>/dev/null || true"
```

## 常见问题

### 1. Windows 连接不上 8000 端口

先确认板子服务是否启动：

```sh
ps -ef | grep 'http.server 8000'
ss -ltnp | grep 8000
```

再确认板子 IP：

```sh
ifconfig
# 或
ip -4 addr
```

### 2. 后台启动 HTTP 服务后马上退出

部分 ADB shell 后台进程会随 shell 退出被关闭。推荐直接前台运行：

```powershell
adb shell "cd /data/rockdev && python3 -m http.server 8000 --bind 0.0.0.0"
```

保持该窗口不要关闭。

### 3. `adb pull` 直接到 UNC 共享目录失败

`adb pull` 对 UNC 路径和大文件不稳定，可能报：

```text
adb: error: cannot create file/directory ... No such file or directory
```

推荐使用本文 HTTP + `curl.exe` 方式。

## 本次实测结果

本次传输文件：

```text
rootfs.img.gz      约 1.8G
userdata.img.gz    约 781M
factory.img        约 2.4G
```

实测速度约：

```text
11MB/s - 13MB/s
```
