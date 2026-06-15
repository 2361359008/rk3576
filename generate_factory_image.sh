#!/bin/bash
###############################################################################
# generate_factory_image.sh — 生成紧凑 rootfs 工厂镜像
# 使用 e2image -rp（稀疏模式）直接在 live 系统上运行，只复制实际使用的块，
# 无需 pivot_root 或 resize2fs，生成与原厂同等大小的紧凑镜像。
###############################################################################
set -e

FACTORY_IMAGE="/data/factory/rootfs.img.gz"

log() {
    echo "[factory_image] $(date '+%H:%M:%S') $*"
}

die() {
    log "FATAL: $*"
    exit 1
}

[ "$(id -u)" -eq 0 ] || die "must run as root"
command -v e2image >/dev/null 2>&1 || die "e2image not found (apt install e2fsprogs)"

# 不依赖 by-partlabel（udev 可能未生成符号链接）
ROOTFS_DEV="$(findmnt -no SOURCE /)"
USERDATA_DEV="$(blkid -L userdata 2>/dev/null || blkid --match-token PARTLABEL=userdata -o device 2>/dev/null | head -1)"
[ -b "$ROOTFS_DEV" ]   || die "unable to resolve rootfs (findmnt /)"
[ -b "$USERDATA_DEV" ] || die "unable to resolve userdata block device (blkid -L userdata)"
log "resolved: rootfs=$ROOTFS_DEV  userdata=$USERDATA_DEV"

mkdir -p /data/factory
rm -f "$FACTORY_IMAGE.tmp" "$FACTORY_IMAGE.sha256.tmp"

log "stopping non-critical services to reduce filesystem writes..."
for svc in factory-reset-monitor.service openclaw-factory-init.service NetworkManager bluetooth avahi-daemon cups; do
    systemctl stop "$svc" 2>/dev/null || true
done
systemctl stop user@1000.service 2>/dev/null || true
pkill -KILL -u ivicoo 2>/dev/null || true
sleep 1
sync

log "creating compact factory image via e2image -rp (live sparse capture)..."
log "source: $ROOTFS_DEV -> $FACTORY_IMAGE.tmp"

# 尝试 remount rootfs 为只读以保证镜像一致性；失败则用 -f 强制
REMOUNTED_RO=0
restore_rw() {
    if [ "$REMOUNTED_RO" = "1" ]; then
        mount -o remount,rw / 2>/dev/null || log "WARNING: failed to remount rw, reboot recommended"
        REMOUNTED_RO=0
    fi
}
trap restore_rw EXIT INT TERM

if mount -o remount,ro / 2>/dev/null; then
    log "rootfs remounted read-only for consistent image"
    REMOUNTED_RO=1
    E2IMAGE_FLAGS="-ra"
else
    log "WARNING: cannot remount / read-only, using -f (image may have minor inconsistencies)"
    E2IMAGE_FLAGS="-raf"
fi

# -r: raw image（可直接 dd 回分区）
# -a: 包含所有数据块（默认只复制 metadata）
# 输出到 stdout（-），通过管道 gzip 压缩
set +e
set -o pipefail
e2image $E2IMAGE_FLAGS "$ROOTFS_DEV" - | gzip -1 > "$FACTORY_IMAGE.tmp"
RC=$?
set +o pipefail
set -e

restore_rw
trap - EXIT INT TERM

[ "$RC" -eq 0 ]              || die "e2image pipeline failed (rc=$RC)"
[ -s "$FACTORY_IMAGE.tmp" ]  || die "image is empty"
sync

mv "$FACTORY_IMAGE.tmp" "$FACTORY_IMAGE"
log "image written: $(ls -lh $FACTORY_IMAGE | awk '{print $5}')"

log "writing checksum..."
(
    cd /data/factory
    sha256sum "$(basename "$FACTORY_IMAGE")" > "$(basename "$FACTORY_IMAGE").sha256"
    sha256sum -c "$(basename "$FACTORY_IMAGE").sha256"
)
sync

log "=============================="
log "factory image complete: $FACTORY_IMAGE"
log "=============================="
