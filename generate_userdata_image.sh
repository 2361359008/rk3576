#!/bin/bash
###############################################################################
# generate_userdata_image.sh — 打包 /data 目录生成 userdata 工厂镜像
#
# 流程（与 rootfs 镜像构建对称）：
#   1. truncate 创建空镜像（默认 8G，可缩到实际大小）
#   2. mkfs.ext4 -L userdata
#   3. mount 到临时目录
#   4. tar -C /data 拷贝（排除：factory-build / lost+found / 输出文件本身）
#   5. umount + e2fsck -p -f
#   6. resize2fs -M
#   7. e2fsck -fy + debugfs s_state=1（清掉 ERROR 位，与 rootfs 镜像保持一致）
#   8. truncate + gzip
#
# 产物：/data/userdata_img/userdata.img.gz （+ .sha256）
#
# 烧录到目标分区（mmcblk?p8）：
#   gzip -dc userdata.img.gz | dd of=/dev/mmcblk?p8 bs=4M conv=fsync && sync
###############################################################################
set -euo pipefail

USERDATA_STAGING_DIR="/data/userdata_img"
USERDATA_IMAGE_GZ="$USERDATA_STAGING_DIR/userdata.img.gz"
WORK_DIR="/data/userdata-build"           # 放在 /data（空间充裕），tar 时排掉这个目录避免递归
RAW_IMG="$WORK_DIR/userdata.img"
MNT="$WORK_DIR/mnt"
INIT_SIZE="6144"                          # 6 GiB 初始大小，/data 实际 2.4G 够用；resize2fs -M 会缩小

# 排除项：构建中间产物、丢失簇目录、输出文件自身、运行时 marker
TAR_EXCLUDES=(
    --exclude='./userdata-build'
    --exclude='./userdata-build/*'
    --exclude='./userdata_img'
    --exclude='./userdata_img/*'
    --exclude='./userdata-build.log'
    --exclude='./userdata-check'
    --exclude='./userdata-check/*'
    --exclude='./factory-build'
    --exclude='./factory-build/*'
    --exclude='./lost+found'
    --exclude='./factory'
    --exclude='./factory/*'
    --exclude='./.factory_reset_pending'
)

log() { echo "[ud-image] $(date '+%H:%M:%S') $*"; }
die() { log "FATAL: $*"; exit 1; }

[ "$(id -u)" -eq 0 ] || die "必须 root 运行"
for cmd in mkfs.ext4 e2fsck resize2fs dumpe2fs debugfs tar truncate gzip; do
    command -v "$cmd" >/dev/null 2>&1 || die "缺命令: $cmd"
done

# 检查 /data 可用空间
DATA_AVAIL_KB=$(df -kP /data | awk 'NR==2 {print $4}')
NEED_KB=$(( INIT_SIZE * 1024 ))
[ "$DATA_AVAIL_KB" -gt "$NEED_KB" ] || die "/data 可用空间不足，需 ${INIT_SIZE}M (实际 ${DATA_AVAIL_KB}K)"

mkdir -p "$USERDATA_STAGING_DIR" "$WORK_DIR"
rm -f "$USERDATA_IMAGE_GZ.tmp"
rm -rf "$MNT"
[ -f "$RAW_IMG" ] && rm -f "$RAW_IMG"

# --- 1. 创建空镜像 ---
log "[1/8] truncate ${INIT_SIZE}M 空镜像: $RAW_IMG"
truncate -s "${INIT_SIZE}M" "$RAW_IMG"

# --- 2. mkfs.ext4 ---
log "[2/8] mkfs.ext4 -F -L userdata"
mkfs.ext4 -F -L userdata -b 4096 -m 1 "$RAW_IMG" >/dev/null

# --- 3. mount ---
log "[3/8] mount $RAW_IMG -> $MNT"
mkdir -p "$MNT"
mount -o loop "$RAW_IMG" "$MNT"

cleanup() {
    set +e
    mountpoint -q "$MNT" && umount "$MNT"
    set -e
}
trap 'cleanup; log "ERROR: aborted"; exit 1' ERR INT TERM

# --- 4. tar 拷贝 /data ---
log "[4/8] tar 拷贝 /data 内容（排除 factory-build / 输出本身）..."
tar --ignore-failed-read --xattrs --acls --one-file-system \
    "${TAR_EXCLUDES[@]}" \
    -cf - -C /data . 2>>"$WORK_DIR/copy-errors.log" \
  | tar --xattrs --acls -xf - -C "$MNT/" 2>>"$WORK_DIR/copy-errors.log" \
  || log "WARNING: 拷贝中有错误，详见 $WORK_DIR/copy-errors.log"

# 修正 ownership（保留原样，因为 tar 已经 -p 默认保留权限/owner）
sync

# --- 5. umount + 初次 fsck ---
log "[5/8] umount"
umount "$MNT"
trap - ERR INT TERM
rmdir "$MNT" 2>/dev/null || true

log "[5/8] e2fsck -p -f"
e2fsck -p -f "$RAW_IMG" || {
    log "e2fsck 退出非零，尝试 -y 自动修复"
    e2fsck -fy "$RAW_IMG" || true
}

# --- 6. resize2fs -M ---
log "[6/8] resize2fs -M 缩到最小"
resize2fs -M "$RAW_IMG" 2>&1 | tail -3

# --- 7. 二次 fsck + 强制清 state ---
log "[7/8] resize 后 e2fsck -fy"
e2fsck -fy "$RAW_IMG" 2>&1 | tail -3 || true

log "[7/8] debugfs 强制 s_state=1"
printf 'set_super_value state 1\nq\n' | debugfs -w "$RAW_IMG" 2>&1 | grep -v '^debugfs' || true

log "[7/8] 只读 fsck 校验"
e2fsck -n "$RAW_IMG" 2>&1 | tail -3 || true

# --- 8. truncate + gzip ---
BLOCK_SIZE=$(dumpe2fs -h "$RAW_IMG" 2>/dev/null | awk '/Block size:/{print $3}')
BLOCK_COUNT=$(dumpe2fs -h "$RAW_IMG" 2>/dev/null | awk '/Block count:/{print $3}')
[ -n "$BLOCK_SIZE" ] && [ -n "$BLOCK_COUNT" ] || die "无法读取 dumpe2fs"
NEW_SIZE=$(( BLOCK_SIZE * BLOCK_COUNT ))
log "[8/8] 缩小后 size=$NEW_SIZE bytes"

truncate -s "$NEW_SIZE" "$RAW_IMG"
RAW_SIZE_HUMAN=$(ls -lh "$RAW_IMG" | awk '{print $5}')
log "[8/8] >>> 裸 userdata.img 大小: $RAW_SIZE_HUMAN ($NEW_SIZE bytes) <<<"

log "[8/8] gzip -1 -> $USERDATA_IMAGE_GZ"
gzip -1 -c "$RAW_IMG" > "$USERDATA_IMAGE_GZ.tmp"
mv "$USERDATA_IMAGE_GZ.tmp" "$USERDATA_IMAGE_GZ"
sync

(
    cd "$USERDATA_STAGING_DIR"
    sha256sum userdata.img.gz > userdata.img.gz.sha256
    sha256sum -c userdata.img.gz.sha256
)

rm -f "$RAW_IMG"
rmdir "$WORK_DIR" 2>/dev/null || true

log "=============================="
log "userdata 镜像生成完成"
log "  裸 .img 大小（gzip 前）: $RAW_SIZE_HUMAN"
log "  压缩 .gz 大小:           $(ls -lh "$USERDATA_IMAGE_GZ" | awk '{print $5}')"
log "  位置:                    $USERDATA_IMAGE_GZ"
log "=============================="
log "烧录命令（在新板子上）："
log "  gzip -dc /data/userdata_img/userdata.img.gz | dd of=<userdata分区> bs=4M conv=fsync && sync"
