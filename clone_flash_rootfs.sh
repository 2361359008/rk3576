#!/bin/bash
###############################################################################
# clone_flash_rootfs.sh — 把 /tmp/rootfs.img.gz 刷到 /dev/disk/by-partlabel/rootfs
#
# 用途：在原厂 vendor Ubuntu 板上把当前 rootfs 替换成我们的 OpenClaw rootfs。
# 与 factory_reset.sh 区别：
#   - 镜像源为 /tmp/rootfs.img.gz（不是 /data/factory/rootfs.img.gz）
#   - 不写 /data/.factory_reset_pending（vendor /data 没有 openclaw-template，
#     避免 openclaw_factory_init.sh 被错误触发；新板上 /data 重建走另外的脚本）
#   - 自动安装 busybox-static（如缺失）
#
# 用法（在 vendor 板上 root 执行）：
#   1. 把 rootfs.img.gz / rootfs.img.gz.sha256 / 本脚本上传到 /tmp/
#   2. chmod +x /tmp/clone_flash_rootfs.sh && /tmp/clone_flash_rootfs.sh
#
###############################################################################
set -e

FACTORY_IMAGE="/tmp/rootfs.img.gz"
FACTORY_SHA="/tmp/rootfs.img.gz.sha256"
ROOTFS_PART="/dev/disk/by-partlabel/rootfs"
USERDATA_PART="/dev/disk/by-partlabel/userdata"
TMPFS_SIZE="128M"
BUSYBOX_STATIC="/usr/bin/busybox"
NEWROOT="/mnt/ramroot"
DD_BS="4M"

log() { echo "[clone_flash] $(date '+%H:%M:%S') $*"; }
die() { log "FATAL: $*"; exit 1; }

[ "$(id -u)" -eq 0 ] || die "必须以 root 运行"
[ -f "$FACTORY_IMAGE" ] || die "镜像不存在: $FACTORY_IMAGE"
[ -b "$ROOTFS_PART" ]   || die "找不到分区: $ROOTFS_PART"
[ -b "$USERDATA_PART" ] || die "找不到分区: $USERDATA_PART"

# busybox-static 自动安装
if [ ! -x "$BUSYBOX_STATIC" ]; then
    log "未找到 $BUSYBOX_STATIC，尝试 apt 安装 busybox-static..."
    DEBIAN_FRONTEND=noninteractive apt-get install -y busybox-static >/dev/null 2>&1 || die "apt 安装 busybox-static 失败，请先手动 apt-get install busybox-static"
    [ -x "$BUSYBOX_STATIC" ] || die "安装后仍找不到 $BUSYBOX_STATIC"
fi

# 校验 sha256（如有）
if [ -f "$FACTORY_SHA" ]; then
    log "校验 sha256..."
    ( cd /tmp && sha256sum -c "$(basename "$FACTORY_SHA")" ) || die "sha256 校验失败"
else
    log "WARNING: 未找到 $FACTORY_SHA，跳过校验"
fi

ROOTFS_DEV="$(readlink -f "$ROOTFS_PART")"
USERDATA_DEV="$(readlink -f "$USERDATA_PART")"

log "===== 开始刷写 rootfs ====="
log "镜像: $FACTORY_IMAGE"
log "目标: $ROOTFS_DEV"

# 0) 预置 /data/factory/，让新板第一次启动后长按 Recovery 立即可用
log "预置 /data/factory/ ..."
mkdir -p /data/factory
cp -f "$FACTORY_IMAGE" /data/factory/rootfs.img.gz.tmp
sync
mv /data/factory/rootfs.img.gz.tmp /data/factory/rootfs.img.gz
if [ -f "$FACTORY_SHA" ]; then
    cp -f "$FACTORY_SHA" /data/factory/rootfs.img.gz.sha256
fi
( cd /data/factory && sha256sum -c rootfs.img.gz.sha256 ) || die "/data/factory 复制后校验失败"
sync

log "停止非关键服务..."
for svc in NetworkManager bluetooth avahi-daemon cups dbus ModemManager wpa_supplicant systemd-resolved; do
    systemctl stop "$svc" 2>/dev/null || true
done

# 1) tmpfs + busybox 工具集
log "挂载 tmpfs ($TMPFS_SIZE)..."
mkdir -p "$NEWROOT"
mount -t tmpfs -o size="$TMPFS_SIZE" tmpfs "$NEWROOT"

log "构建临时根..."
mkdir -p "$NEWROOT"/{bin,sbin,dev,proc,sys,etc,lib,tmp,mnt,oldroot,run,data}
cp "$BUSYBOX_STATIC" "$NEWROOT/bin/busybox"
chmod +x "$NEWROOT/bin/busybox"
for cmd in sh dd sync reboot mount umount fuser kill sleep echo cat \
           mkdir mknod ls ps grep awk sed readlink sort gzip sha256sum basename; do
    ln -sf busybox "$NEWROOT/bin/$cmd"
done

# 把镜像也搬进 tmpfs，避免 pivot 后 /tmp 不可达
# 但 2.6G 太大装不进 128M tmpfs，所以另一种方式：把镜像放到 /run（也是 tmpfs，更大）
# 或者 bind 挂载 /tmp 到 newroot/host_tmp
mkdir -p "$NEWROOT/host_tmp"
mount --bind /tmp "$NEWROOT/host_tmp"

# 2) stage2 脚本
cat > "$NEWROOT/bin/stage2.sh" << 'STAGE2_EOF'
#!/bin/sh
###############################################################################
# stage2.sh — pivot 后执行
###############################################################################
export PATH=/bin:/sbin
FACTORY_IMAGE="/host_tmp/rootfs.img.gz"
ROOTFS_PART="__ROOTFS_PART__"
USERDATA_PART="__USERDATA_PART__"
DD_BS="__DD_BS__"

log() { echo "[stage2] $*"; }

log "已进入 tmpfs 根"
mount -t proc  proc  /proc 2>/dev/null
mount -t sysfs sysfs /sys  2>/dev/null
mount -t devtmpfs devtmpfs /dev 2>/dev/null

log "终止仍使用旧根的进程..."
MYPID=$$
for pid in $(ls /proc | grep -E '^[0-9]+$'); do
    [ "$pid" = "1" ] && continue
    [ "$pid" = "$MYPID" ] && continue
    root_link=$(readlink "/proc/$pid/root" 2>/dev/null)
    if echo "$root_link" | grep -q "oldroot"; then
        kill -9 "$pid" 2>/dev/null || true
    fi
done
sleep 1

log "卸载旧根子挂载点..."
cat /proc/mounts | grep '/oldroot' | awk '{print $2}' | sort -r | while read mp; do
    umount "$mp" 2>/dev/null || umount -l "$mp" 2>/dev/null || true
done
log "卸载旧根..."
umount /oldroot 2>/dev/null || umount -l /oldroot 2>/dev/null

if cat /proc/mounts | grep -q "$ROOTFS_PART"; then
    log "WARN: rootfs 仍挂载，lazy unmount 兜底"
    umount -l /oldroot 2>/dev/null || true
    sleep 1
fi

log "=============================="
log "dd: $FACTORY_IMAGE -> $ROOTFS_PART"
log "=============================="
gzip -dc "$FACTORY_IMAGE" | dd of="$ROOTFS_PART" bs="$DD_BS" conv=fsync 2>&1

log "sync..."
sync; sync; sync
log "刷写完成，重启..."
sleep 2
reboot -f
STAGE2_EOF

sed -i "s|__ROOTFS_PART__|${ROOTFS_DEV}|g"   "$NEWROOT/bin/stage2.sh"
sed -i "s|__USERDATA_PART__|${USERDATA_DEV}|g" "$NEWROOT/bin/stage2.sh"
sed -i "s|__DD_BS__|${DD_BS}|g"                "$NEWROOT/bin/stage2.sh"
chmod +x "$NEWROOT/bin/stage2.sh"

# 3) pivot
log "pivot_root..."
mount --make-rprivate /
mount -t devtmpfs devtmpfs "$NEWROOT/dev"
cd "$NEWROOT"
pivot_root . oldroot
exec /bin/sh /bin/stage2.sh
