#!/bin/bash
###############################################################################
# clone_init_data.sh — 在已经刷过 OpenClaw rootfs 的新板上，重建 /data 的剩余内容
#
# 用法（重启进入 OpenClaw rootfs 后 root 执行）：
#   adb push clone_init_data.sh /tmp/clone_init_data.sh
#   adb shell 'chmod +x /tmp/clone_init_data.sh && /tmp/clone_init_data.sh'
#
# 假设 clone_flash_rootfs.sh 已经把 /data/factory/rootfs.img.gz 预置好。
###############################################################################
set -e
LOG=/tmp/clone_init_data.log
exec > >(tee -a "$LOG") 2>&1

log() { echo "[clone_init] $(date '+%H:%M:%S') $*"; }

[ "$(id -u)" -eq 0 ] || { log "FATAL: 需要 root"; exit 1; }

log "===== /data 重建开始 ====="
df -h / /data

# 1) /data/openclaw-persist
if [ ! -d /data/openclaw-persist ]; then
    log "新建 /data/openclaw-persist"
    mkdir -p /data/openclaw-persist
    chown user:user /data/openclaw-persist
    chmod 0775 /data/openclaw-persist
else
    log "/data/openclaw-persist 已存在，跳过"
fi

# 2) /data/openclaw-template (从 ~/.openclaw 拷)
if [ ! -d /data/openclaw-template ]; then
    if [ ! -d /home/user/.openclaw ]; then
        log "FATAL: /home/user/.openclaw 不存在，rootfs 不是预期的 OpenClaw 镜像"
        exit 1
    fi
    log "复制 /home/user/.openclaw -> /data/openclaw-template"
    mkdir -p /data/openclaw-template
    cp -a /home/user/.openclaw/. /data/openclaw-template/
    chown -R user:user /data/openclaw-template
else
    log "/data/openclaw-template 已存在，跳过"
fi

# 3) /data/openclaw-template.factory (root 拥有的镜像副本)
if [ ! -d /data/openclaw-template.factory ]; then
    log "复制 -> /data/openclaw-template.factory (root 拥有)"
    mkdir -p /data/openclaw-template.factory
    cp -a /data/openclaw-template/. /data/openclaw-template.factory/
    chown -R root:root /data/openclaw-template.factory
else
    log "/data/openclaw-template.factory 已存在，跳过"
fi

# 4) /data/factory/rootfs.img.gz 校验（应已由 clone_flash_rootfs.sh 预置）
if [ -f /data/factory/rootfs.img.gz ] && [ -f /data/factory/rootfs.img.gz.sha256 ]; then
    log "校验 /data/factory/rootfs.img.gz"
    ( cd /data/factory && sha256sum -c rootfs.img.gz.sha256 ) || { log "FATAL: 校验失败"; exit 1; }
else
    log "WARN: /data/factory/rootfs.img.gz 缺失，长按 Recovery 将不可用"
    log "      可通过下面命令手动重新生成（耗时约 5 分钟）："
    log "      mkdir -p /data/factory && dd if=/dev/disk/by-partlabel/rootfs bs=4M status=progress | gzip -1 > /data/factory/rootfs.img.gz && cd /data/factory && sha256sum rootfs.img.gz > rootfs.img.gz.sha256"
fi

log "===== 最终状态 ====="
ls -la /data
ls -lh /data/factory/ 2>/dev/null
ls -ld /data/openclaw-persist /data/openclaw-template /data/openclaw-template.factory
echo "---persistent-data 软链---"
ls -l /home/user/.openclaw/persistent-data 2>/dev/null
readlink -f /home/user/.openclaw/persistent-data 2>/dev/null
echo "---Gateway 状态---"
runuser -u user -- env HOME=/home/user XDG_RUNTIME_DIR=/run/user/1000 \
    PATH=/opt/node-v24.15.0-linux-arm64/bin:/usr/local/bin:/usr/bin:/bin \
    systemctl --user is-active openclaw-gateway.service 2>&1 || true
ss -ltnp 2>/dev/null | grep 18789 || echo "(18789 暂未监听，可能 gateway 还未拉起)"

log "===== 完成 ====="
