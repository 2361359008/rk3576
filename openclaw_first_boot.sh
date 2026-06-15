#!/bin/bash
###############################################################################
# openclaw_first_boot.sh — 新板首启自动化（由 openclaw-first-boot.service 拉起）
#
# 做的事（幂等）：
#   1. 建 /data/openclaw-persist（user:user, 0775）
#   2. 复制 ~/.openclaw → /data/openclaw-template
#   3. 复制 /data/openclaw-template → /data/openclaw-template.factory（root:root）
#   4. exec generate_factory_image.sh：pivot+umount+dd+reboot 生成 /data/factory/rootfs.img.gz
#
# Service 的 ConditionPathExists=!/data/factory/rootfs.img.gz 决定本脚本是否被调起；
# 镜像生成后 reboot 回来，条件为假，本脚本不会再执行。
###############################################################################
set -u
LOG=/var/log/openclaw_first_boot.log
exec > >(tee -a "$LOG") 2>&1

log() { echo "[first-boot] $(date '+%H:%M:%S') $*"; }
die() { log "FATAL: $*"; exit 1; }

log "===== start ====="
df -h / /data 2>&1 || true

[ "$(id -u)" -eq 0 ] || die "must run as root"
[ -d /home/user/.openclaw ] || die "/home/user/.openclaw missing"
[ -b /dev/disk/by-partlabel/rootfs ] || die "rootfs partition missing"
[ -x /usr/local/bin/generate_factory_image.sh ] || die "generate_factory_image.sh missing"

# 1) /data/openclaw-persist
if [ ! -d /data/openclaw-persist ]; then
    log "creating /data/openclaw-persist"
    mkdir -p /data/openclaw-persist
    chown user:user /data/openclaw-persist
    chmod 0775 /data/openclaw-persist
fi

# 2) /data/openclaw-template
if [ ! -d /data/openclaw-template ]; then
    log "creating /data/openclaw-template"
    mkdir -p /data/openclaw-template
    cp -a /home/user/.openclaw/. /data/openclaw-template/
    chown -R user:user /data/openclaw-template
fi

# 3) /data/openclaw-template.factory
if [ ! -d /data/openclaw-template.factory ]; then
    log "creating /data/openclaw-template.factory"
    mkdir -p /data/openclaw-template.factory
    cp -a /data/openclaw-template/. /data/openclaw-template.factory/
    chown -R root:root /data/openclaw-template.factory
fi

sync; sync

# 4) Factory image — 这步会 pivot+umount+dd+reboot
if [ ! -f /data/factory/rootfs.img.gz ] || [ ! -f /data/factory/rootfs.img.gz.sha256 ]; then
    # 清理可能残留的不完整 .tmp
    rm -f /data/factory/rootfs.img.gz.tmp /data/factory/rootfs.img.gz.sha256.tmp
    log "calling generate_factory_image.sh (board will reboot in ~7 min)"
    sync
    exec /usr/local/bin/generate_factory_image.sh
fi

log "===== nothing to do ====="
