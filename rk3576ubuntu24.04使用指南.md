# 1.打包固件

## 1.1 打包根目录

```shell
sudo /data/ivicoo_pack.sh -r
#输出路径为/data/rockdev/rootfs
```

## 1.2 打包用户数据

```shell
sudo /data/ivicoo_pack.sh -u
#输出路径为/data/rockdev/userdata
```

## 1.3 打包出厂镜像factory.img

出厂镜像包括rootfs.img /data/home /data/opt 这三个镜像或路径如果出厂时有修改都需要重新打包factory.img

```shell
sudo /data/ivicoo_pack.sh -f
#输出路径为/data/rockdev/factory
```

## 1.4 打包ota固件

当前ota升级主要分为三种包

```txt
incremental ：小文件增量包，用于从上一个版本升级到当前版本
full-file   ：文件全量包，用于从多个历史版本直接升级到当前版本
image-full  ：镜像全量包，用于打包rootfs.img.gz以及boot.img，作为兜底升级包
```

一般功能更新优先使用incremental以及full-file，只有需要整体替换rootfs.img.gz时才使用image-full。

### 1.4.1 打包小文件增量ota包

小文件增量包的默认输入目录为/data/ota_delta，目录结构如下

```txt
/data/ota_delta/
├── files/
├── delete.list
├── permissions.conf
└── post_install.sh
```

files目录中放需要更新到系统根目录的文件，路径需要按照根目录相对路径放置，例如

```txt
/data/ota_delta/files/usr/local/bin/test_ota_file
/data/ota_delta/files/etc/systemd/system/test.service
```

上述文件升级后会对应到系统中的如下路径

```txt
/usr/local/bin/test_ota_file
/etc/systemd/system/test.service
```

delete.list用于描述需要删除的文件或目录，一行一个路径，例如

```txt
/usr/local/bin/old_test_file
/etc/systemd/system/old.service
```

如果没有需要删除的文件，可以不创建delete.list，也可以创建空文件

permissions.conf用于描述需要修改权限的文件或目录，格式如下

```txt
路径 用户 组 权限 类型 是否递归
```

例如

```txt
/usr/local/bin/test_ota_file root root 0755 file no
/etc/systemd/system/test.service root root 0644 file no
/opt/test root root 0755 dir yes
```

如果没有需要修改权限的文件，可以不创建permissions.conf，也可以创建空文件

post_install.sh为可选文件，主要用于处理创建软链接、enable服务、特殊目录迁移等场景，如果没有特殊处理可以不创建

```shell
sudo /data/ivicoo_pack.sh -o --ota-type incremental \
  --version 1.0.2 --code 102 \
  --source-min-code 101 --source-max-code 101
#version : 版本号
#code ：ota升级使用的版本号
#source-min-code ：允许升级的最小版本号
#source-max-code ：允许升级的最大版本号
#输出路径为：/data/rockdev/ota/
```

打包后生成的文件类似如下

```txt
/data/rockdev/ota/rk3576-ubuntu-inc-v1.0.2.tar.gz
```

### 1.4.2 打包文件全量ota包

文件级全量包是由历史小文件增量包合成的包，默认输入目录为/data/ota_history

```txt
/data/ota_history/
├── rk3576-ubuntu-inc-v1.0.1.tar.gz
├── rk3576-ubuntu-inc-v1.0.2.tar.gz
├── rk3576-ubuntu-inc-v1.0.3.tar.gz
└── ...
```

打包时脚本会按照历史包中的BUILD_TIME从早到晚进行合并，日期靠前的先合并，日期靠后的后合并，这样可以保证后面的文件覆盖前面的文件

```shell
sudo /data/ivicoo_pack.sh -o --ota-type full-file \
  --version 1.0.4 --code 104 \
  --source-min-code 100 --source-max-code 103
#version : 目标版本号
#code ：目标ota版本号
#source-min-code ：允许升级的最小版本号
#source-max-code ：允许升级的最大版本号
#默认从/data/ota_history中查找历史增量包
#输出路径为：/data/rockdev/ota/
```

打包后生成的文件类似如下

```txt
/data/rockdev/ota/rk3576-ubuntu-full-v1.0.4.tar.gz
```

文件级全量包会把历史增量包中的files.tar.gz合并成最终状态，delete.list会保留历史删除操作并带上版本号标记，permissions.conf会保留最终权限状态

delete.list最终格式类似如下

```txt
[__code_102__][__v1.0.2__] /usr/local/bin/old_test_file
[__code_103__][__v1.0.3__] /etc/systemd/system/old.service
```

ota升级时会根据当前系统版本号来执行对应版本之后的删除操作，例如当前版本为102，目标版本为104，那么只会执行code大于102并且小于等于104的删除项

post_install.sh在增量包中是单个文件，在full-file包中会被整理成post_install.d目录

```txt
post_install.d/
├── code_102_v1.0.2.sh
├── code_103_v1.0.3.sh
└── code_104_v1.0.4.sh
```

ota升级时会根据当前系统版本号执行对应版本之后的post_install脚本，例如当前版本为102，目标版本为104，那么只会执行code_103以及code_104对应的脚本

### 1.4.3 打包镜像全量ota包

镜像全量包用于打包rootfs.img.gz镜像，默认打包镜像的路径为/data/rockdev/rootfs/rootfs.img.gz

```shell
sudo /data/ivicoo_pack.sh -o --ota-type image-full --version 1.0.1 --code 101
#version : 版本号
#code ：ota升级使用的版本号
#输出路径为：/data/rockdev/ota/
```

如果要指定打包的rootfs.img.gz镜像的路径，使用如下命令

```shell
sudo /data/ivicoo_pack.sh -o --ota-type image-full --version 1.0.1 --code 101 \
  --rootfs-img /mnt/usb/rootfs.img.gz
#rootfs-img ：用于指定rootfs镜像路径
```

如果同时打包boot.img以及rootfs.img.gz，那么使用如下命令

```shell
sudo /data/ivicoo_pack.sh -o --ota-type image-full --version 1.0.1 --code 101 --boot /mnt/1/boot.img \
  --rootfs-img /mnt/1/rootfs.img.gz
```

一般来说不会需要打包boot.img

## 1.5 全量打包

直接打包出rootfs.img、userdata.img、factory.img、ota升级包

```shell
sudo /data/ivicoo_pack.sh -A --version 1.0.1 --code 101
```

如果使用-A参数，ota包默认按照image-full方式打包。如果需要打包小文件增量包或者文件级全量包，建议单独使用-o参数进行打包

# 2.ota升级

ota升级接口只提供本地升级入口，服务端和客户端下载ota包后，只需要调用本地升级脚本即可

本地升级脚本只负责检查ota包、复制到/data/ota/cache、生成recovery升级命令并重启到recovery，真正的升级动作在recovery中完成

recovery升级时会先把当前active slot同步到inactive slot，然后在inactive slot上执行删除、覆盖、权限修正、post_install处理，最后切换到inactive slot启动

## 2.1 本地升级

```shell
sudo /usr/local/bin/ota_local_update.sh --package /data/rockdev/ota/rk3576-ubuntu-inc-v1.0.2.tar.gz
```

可以升级文件级全量包

```shell
sudo /usr/local/bin/ota_local_update.sh --package /data/rockdev/ota/rk3576-ubuntu-full-v1.0.4.tar.gz
```

可以升级镜像全量包

```shell
sudo /usr/local/bin/ota_update.sh --package /data/rockdev/ota/rk3576-ubuntu-image-full-v1.0.5.tar.gz
```

升级脚本会自动生成如下文件

```txt
/data/ota/state/recovery_command.conf
```

该文件内容类似如下

```txt
ACTION=ota
PACKAGE=/mnt/data/ota/cache/rk3576-ubuntu-inc-v1.0.2.tar.gz
PACKAGE_SHA256=xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx
PACKAGE_TYPE=incremental
TARGET_VERSION=1.0.2
TARGET_CODE=102
SOURCE_SLOT=a
TARGET_SLOT=b
REBOOT_AFTER=1
```

recovery升级成功后会删除该文件，如果升级失败则会保留该文件用于调试

## 2.2 查看升级

升级后可以使用命令查看版本

```shell
cat /etc/ivicoo_version
```

![image-20260528102209846](D:\software\Typora\img\image-20260528102209846.png)

## 2.3 查看升级日志

系统层本地升级入口日志如下

```shell
cat /data/ota/logs/ota_local_update.log
```

recovery ota升级日志如下

```shell
cat /data/ota/logs/recovery_ota_update.log
```

升级成功确认日志如下

```shell
cat /data/ota/logs/ota_confirm.log
```

# 3.恢复出厂设置

## 3.1 系统层恢复

背面：

![image-20260602120101872](D:\software\Typora\img\image-20260602120101872.png)

按住recovery键5秒以后进入恢复出厂设置界面

![fe96e1b180a7bd8146d81921dc8a3498](D:\software\Typora\img\fe96e1b180a7bd8146d81921dc8a3498.jpg)

可用鼠标键盘选择对应的选项进行恢复，倒计时60秒后若没有选择，则默认恢复系统

## 3.2 底层恢复

在上电时按下recovery键5秒进入恢复出厂设置界面，类似进入loader烧录模式，可用如下方式进入

正面：

![image-20260602120008354](D:\software\Typora\img\image-20260602120008354.png)

背面：

![image-20260602120042718](D:\software\Typora\img\image-20260602120042718.png)

先按住recovery键，然后按下reset键，等待进入恢复出厂设置界面后松开recovery键即可

![eca7ff9d41453a415725ef69971d4382](D:\software\Typora\img\eca7ff9d41453a415725ef69971d4382.jpg)

可用鼠标键盘选择对应的选项进行恢复，倒计时10秒后若没有选择，则默认恢复系统

# 4.rean_sn工具

系统内置读板级信息工具

```shell
read_sn
```

![image-20260602120222697](D:\software\Typora\img\image-20260602120222697.png)

# 5. OpenClaw 基础运维与用户配置定制

系统内集成了基于 Node.js 的 **OpenClaw 智能硬件网关应用**。该应用包含后台守护进程（Gateway 服务）、插件系统、配置控制台（TUI）和数据持久化机制。在批量部署或恢复出厂时，可对 OpenClaw 的默认配置进行固化定制。

## 5.1 OpenClaw 状态与初始化检测方法

在日常维护或系统首启后，可以使用以下几种方法快速确定 OpenClaw 服务是否正常、配置是否已成功初始化：

### 方法一：使用 TUI 控制台检测（直观）
在终端以主用户 `ivicoo` 的权限运行 `openclaw tui`（终端用户界面）。若能成功进入图形化控制台并显示系统概览，则说明 OpenClaw 配置与环境完全正常。
```shell
# 建议切换为 ivicoo 用户执行
su ivicoo
openclaw tui
```

### 方法二：检查并重启 Gateway 用户服务（标准 systemd）
OpenClaw 核心网关是以 systemd 用户级守护进程（`openclaw-gateway.service`）运行的。可以使用以下命令确认其运行状态并尝试重启：
```shell
su ivicoo
openclaw gateway restart

```
若网关成功重启且终端没有抛出配置文件解析错误，说明配置正常。

### 方法三：查看出厂自引导服务日志
在首次开机或恢复出厂重启后，系统会运行 `openclaw-factory-init.service` 服务来自动校验和生成基础环境。可以查看其日志判定初始化流程：
```shell
journalctl -b -u openclaw-factory-init.service
```

---

## 5.2 定制 OpenClaw 配置文件如何实现替换

在批量烧录设备或为客户定制固件时，通常需要固化一套默认的 OpenClaw 配置（例如预设 API Key、自定义默认技能 Skills、预设设备连接信息等），并在用户执行恢复出厂设置后**依然保留这套定制配置**。

系统通过 **“主目录运行时配置” + “`/data` 分区备份模板”** 的冷备替换机制来实现此功能。

### 5.2.1 目录数据划分

| 路径 | 角色与用途 | 恢复出厂时的行为 |
| :--- | :--- | :--- |
| `/home/ivicoo/.openclaw` | **运行时配置主目录**。包含当前设备在线运行的密钥、配置文件、日志等。 | 会被完全清空，并由备份模板重新覆盖。 |
| `/data/openclaw-template` | **用户/出厂默认配置模板**。用于在恢复出厂时恢复给运行时。 | **不被清除**。这是用户固化自定义默认配置的。 |
| `/data/openclaw-persist` | **核心数据持久化目录**。存放体积巨大的本地知识库、大模型及数据库。 | **不被清除**。恢复出厂不会破坏该目录，确保重置后无需重新下载模型。 |

> **提示**：运行时目录通过软链接方式实现无感挂载，从而隔离了配置数据和模型数据：
> `/home/ivicoo/.openclaw/persistent-data` $\rightarrow$ `/data/openclaw-persist`

### 5.2.2 恢复出厂时的自动覆盖替换机制

当用户长按 Recovery 键 5 秒触发恢复出厂设置并选择 `all`（恢复所有）或 `userdata`（恢复用户数据）时：
1. 系统的出厂重置程序 `/usr/local/bin/factory_reset.sh` 会自动被调起。
2. 脚本会在卸载用户分区、重置前调用内建函数 `restore_openclaw_from_data_template`：
3. 该流程会自动清空当前失效的 `/home/ivicoo/.openclaw`，并把之前固化在 `/data/openclaw-template` 里的默认自定义配置完美复制回运行时，自动修复权限。
4. **效果**：系统重启后，OpenClaw 立即加载包含你预设参数的配置重新上线，无需重新手动激活与配置，实现了零门槛的自定义出厂恢复。
