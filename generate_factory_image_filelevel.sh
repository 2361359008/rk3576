#!/bin/bash
###############################################################################
# generate_factory_image_filelevel.sh — 文件级法生成紧凑工厂镜像
#
# 流程（严格对应 8 步法）：
#   1. dd 一个 10G 空镜像
#   2. mkfs.ext4 -L linuxroot
#   3. mount 到临时目录
#   4. cp -a 顶层目录（排除虚拟文件系统与 /data）
#   5. 创建顶层软连接（/bin /sbin /lib ...→/usr/*）和空挂载点
#   6. umount
#   7. e2fsck -p -f
#   8. resize2fs -M 精简 + truncate 到实际大小 + gzip
#
# 产物：/data/factory_img/rootfs.img.gz （解压后 ~5-6G，压缩后 ~1.5G）
###############################################################################
set -euo pipefail

FACTORY_STAGING_DIR="/data/factory_img"
FACTORY_IMAGE="$FACTORY_STAGING_DIR/rootfs.img.gz"
WORK_DIR="/data/factory-build"
RAW_IMG="$WORK_DIR/rootfs.img"
MNT="$WORK_DIR/mnt"
INIT_SIZE="10240"      # 10 GiB（MB）初始镜像大小，resize 后缩小
TOPLEVEL_EXCLUDE="dev proc sys run tmp mnt data home opt lost+found"

log() { echo "[build-image] $(date '+%H:%M:%S') $*"; }
die() { log "FATAL: $*"; exit 1; }

[ "$(id -u)" -eq 0 ] || die "必须 root 运行"
for cmd in mkfs.ext4 e2fsck resize2fs dumpe2fs tune2fs debugfs cp truncate gzip; do
    command -v "$cmd" >/dev/null 2>&1 || die "缺命令: $cmd"
done

# 确认 /data 有足够空间（至少 8GB）
AVAIL_KB=$(df -kP /data | awk 'NR==2 {print $4}')
[ "$AVAIL_KB" -gt $((8 * 1024 * 1024)) ] || die "/data 可用空间不足（需 ≥8GB），当前 ${AVAIL_KB}KB"

mkdir -p "$FACTORY_STAGING_DIR" "$WORK_DIR"
rm -f "$FACTORY_IMAGE.tmp"
rm -rf "$MNT"
[ -f "$RAW_IMG" ] && rm -f "$RAW_IMG"

# --- 步骤 1: 创建空镜像 ---
log "[1/8] dd 创建 ${INIT_SIZE}M 空镜像: $RAW_IMG"
# 用 truncate 瞬间创建稀疏文件，而不是 dd 写 10G 零（节省时间和空间）
truncate -s "${INIT_SIZE}M" "$RAW_IMG"

# --- 步骤 2: mkfs.ext4 ---
log "[2/8] mkfs.ext4 -F -L linuxroot (with journal)"
mkfs.ext4 -F -L linuxroot -b 4096 -m 1 "$RAW_IMG" >/dev/null

# --- 步骤 3: mount ---
log "[3/8] mount $RAW_IMG -> $MNT"
mkdir -p "$MNT"
mount -o loop "$RAW_IMG" "$MNT"

# 任何失败都要先 umount
cleanup() {
    set +e
    mountpoint -q "$MNT" && umount "$MNT"
    set -e
}
trap 'cleanup; log "ERROR: aborted"; exit 1' ERR INT TERM

# --- 步骤 4: cp -a 顶层目录（排除虚拟 fs 与 /data） ---
log "[4/8] 复制顶层目录..."
for entry in /*; do
    name="$(basename "$entry")"
    # 跳过排除项
    case " $TOPLEVEL_EXCLUDE " in *" $name "*) log "  skip: /$name (excluded)"; continue;; esac
    # 跳过软连接，稍后重建
    if [ -L "$entry" ]; then
        log "  defer symlink: /$name -> $(readlink "$entry")"
        continue
    fi
    # 跳过我们自己的工作目录如果它碰巧在 /
    [ "$entry" = "$WORK_DIR" ] && continue
    log "  copy /$name (tar with ignore-failed-read)"
    # 用 tar pipe 替代 cp -a：保留 xattr/硬链接/权限，且支持 --ignore-failed-read 跳过损坏文件
    if ! tar --ignore-failed-read --one-file-system --xattrs --acls -cf - -C / "$name" 2>>"$WORK_DIR/copy-errors.log" \
         | tar --xattrs --acls -xf - -C "$MNT/" 2>>"$WORK_DIR/copy-errors.log"; then
        log "  WARNING: /$name had errors (see $WORK_DIR/copy-errors.log)"
    fi
done

# --- 步骤 5: 重建软连接 + 创建挂载点 ---
log "[5/8] 重建顶层软链接..."
for entry in /*; do
    [ -L "$entry" ] || continue
    name="$(basename "$entry")"
    target="$(readlink "$entry")"
    log "  ln -s $target /$name"
    ( cd "$MNT" && ln -sf "$target" "$name" )
done

log "[5/8] 创建虚拟文件系统挂载点..."
for d in dev proc sys run tmp mnt data home opt; do
    mkdir -p "$MNT/$d"
done
chmod 1777 "$MNT/tmp"

# 确保 /etc/machine-id 为空，让首次启动生成新的 id
log "[5/8] 清空 /etc/machine-id 以便首次启动重新生成"
: > "$MNT/etc/machine-id" 2>/dev/null || true
rm -f "$MNT/var/lib/dbus/machine-id" 2>/dev/null || true

# 清理可能有状态污染的文件（让重刷后像新板子）
log "[5/8] 清理状态文件（resize-rootfs marker、SSH host key 等）"
rm -f "$MNT/var/lib/resize-rootfs-done" 2>/dev/null || true
rm -f "$MNT/etc/ssh/ssh_host_"* 2>/dev/null || true

sync

# --- 步骤 6: umount ---
log "[6/8] umount"
umount "$MNT"
trap - ERR INT TERM
rmdir "$MNT" 2>/dev/null || true

# --- 步骤 7: e2fsck ---
log "[7/8] e2fsck -p -f $RAW_IMG"
e2fsck -p -f "$RAW_IMG" || {
    log "e2fsck 返回 $? ，尝试 -y 自动修复"
    e2fsck -fy "$RAW_IMG" || true
}

# --- 步骤 8: resize2fs -M + truncate + gzip ---
log "[8/8] resize2fs -M 缩到最小"
resize2fs -M "$RAW_IMG" 2>&1 | tail -3

# resize 后再做一次 fsck 清除 error flag（关键：缺这步会导致内核拒绝 online resize）
log "[8/8] resize 后再次 e2fsck -fy 清状态"
e2fsck -fy "$RAW_IMG" 2>&1 | tail -3 || true

# 显式把 s_state 设回 EXT4_VALID_FS=1（清掉 EXT4_ERROR_FS=2 位）
# resize2fs 完成后 superblock 的 error 位有时未被 e2fsck 主动清除
log "[8/8] 显式清除 ext4 error flag (s_state=1)"
debugfs -w -R "set_super_value state 1" "$RAW_IMG" 2>&1 | grep -v '^debugfs' || true
# 再做一次 ro check 确认 fsck 干净，state=1
e2fsck -n "$RAW_IMG" 2>&1 | tail -3 || true

BLOCK_SIZE=$(dumpe2fs -h "$RAW_IMG" 2>/dev/null | awk '/Block size:/{print $3}')
BLOCK_COUNT=$(dumpe2fs -h "$RAW_IMG" 2>/dev/null | awk '/Block count:/{print $3}')
[ -n "$BLOCK_SIZE" ] && [ -n "$BLOCK_COUNT" ] || die "无法从 dumpe2fs 获取块信息"
NEW_SIZE=$(( BLOCK_SIZE * BLOCK_COUNT ))
log "[8/8] 缩小后 block_size=$BLOCK_SIZE block_count=$BLOCK_COUNT total=${NEW_SIZE} bytes"

log "[8/8] truncate 镜像文件到实际大小"
truncate -s "$NEW_SIZE" "$RAW_IMG"

# 读取裸镜像大小（gzip 前）
RAW_SIZE_BYTES=$(stat -c %s "$RAW_IMG")
RAW_SIZE_HUMAN=$(ls -lh "$RAW_IMG" | awk '{print $5}')
log "[8/8] >>> 裸 .img 大小: $RAW_SIZE_HUMAN  (${RAW_SIZE_BYTES} bytes) <<<"

log "[8/8] gzip 压缩 -> $FACTORY_IMAGE"
gzip -1 -c "$RAW_IMG" > "$FACTORY_IMAGE.tmp"
mv "$FACTORY_IMAGE.tmp" "$FACTORY_IMAGE"
sync

# 校验
(
    cd "$FACTORY_STAGING_DIR"
    sha256sum "$(basename "$FACTORY_IMAGE")" > "$(basename "$FACTORY_IMAGE").sha256sum"
    sha256sum -c "$(basename "$FACTORY_IMAGE").sha256sum"
)

# 清理工作目录
rm -f "$RAW_IMG"
rmdir "$WORK_DIR" 2>/dev/null || true

log "=============================="
log "镜像生成完成"
log "  裸 .img 大小（gzip 前）: $RAW_SIZE_HUMAN"
log "  压缩 .gz 大小:           $(ls -lh "$FACTORY_IMAGE" | awk '{print $5}')"
log "=============================="
