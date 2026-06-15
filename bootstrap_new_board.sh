#!/bin/bash
###############################################################################
# bootstrap_new_board.sh — 新板首次启动后配置 /data 目录
#
# 适用场景：
#   1. 用 RKDevTool 烧录 OpenClaw 定制 rootfs.img 到新板
#   2. 板子启动 ADB 通了（vendor 的 toybrick.service 自启 USB-ADB gadget）
#   3. /data 仍然是 vendor 出厂状态（少量 demo 文件，没有 OpenClaw 模板）
#   4. 在板子上 root 跑一次本脚本，配置 /data 目录
#   5. 接着跑 /usr/local/bin/generate_factory_image.sh，生成 /data/factory/rootfs.img.gz
#      （它会 pivot+umount+dd+reboot，得到 ext4 journal 干净的镜像）
#
# 为什么不在本脚本里直接 dd 出厂镜像？
#   dd 一个挂载中的 ext4 分区，会捕获到"事务进行中"的 journal 状态，
#   新板 mount 时 replay journal 失败 → kernel panic。
#   generate_factory_image.sh 通过 pivot 到 tmpfs 后干净 umount 再 dd，
#   保证抓到的是 clean 状态的快照。
#
# 用法：
#   adb push bootstrap_new_board.sh /tmp/
#   adb shell 'chmod +x /tmp/bootstrap_new_board.sh && /tmp/bootstrap_new_board.sh'
#   adb shell '/usr/local/bin/generate_factory_image.sh'   # 接着跑这个
#
# 操作幂等：已存在的目录默认跳过；要强制重建可加  --force
###############################################################################
set -u
LOG=/tmp/bootstrap_new_board.log
DONE=/tmp/bootstrap_new_board.DONE
FAIL=/tmp/bootstrap_new_board.FAIL
exec > >(tee "$LOG") 2>&1

FORCE=0
[ "${1:-}" = "--force" ] && FORCE=1

log() { echo "[bootstrap] $(date '+%H:%M:%S') $*"; }
die() { log "FATAL: $*"; touch "$FAIL"; exit 1; }

[ "$(id -u)" -eq 0 ] || die "需要 root"
rm -f "$DONE" "$FAIL"

log "===== 开始 ====="
df -h / /data

# 0) 烧录后的健全性检查
[ -d /home/user/.openclaw ] || die "/home/user/.openclaw 不存在；rootfs 不是 OpenClaw 定制版"
[ -x /usr/local/bin/factory_reset.sh ] || die "/usr/local/bin/factory_reset.sh 不存在；rootfs 不完整"
[ -x /usr/local/bin/generate_factory_image.sh ] || die "/usr/local/bin/generate_factory_image.sh 不存在；rootfs 不完整"
[ -b /dev/disk/by-partlabel/rootfs ] || die "/dev/disk/by-partlabel/rootfs 不存在"
log "rootfs OK：openclaw / factory_reset / generate_factory_image 均在位"

# 1) /data/openclaw-persist
if [ "$FORCE" = 1 ] || [ ! -d /data/openclaw-persist ]; then
    log "建 /data/openclaw-persist"
    rm -rf /data/openclaw-persist
    mkdir -p /data/openclaw-persist
    chown user:user /data/openclaw-persist
    chmod 0775 /data/openclaw-persist
else
    log "/data/openclaw-persist 已存在，跳过（--force 可强制）"
fi

# 2) /data/openclaw-template ← /home/user/.openclaw
if [ "$FORCE" = 1 ] || [ ! -d /data/openclaw-template ]; then
    log "复制 /home/user/.openclaw → /data/openclaw-template"
    rm -rf /data/openclaw-template
    mkdir -p /data/openclaw-template
    cp -a /home/user/.openclaw/. /data/openclaw-template/
    chown -R user:user /data/openclaw-template
else
    log "/data/openclaw-template 已存在，跳过"
fi

# 3) /data/openclaw-template.factory（root 拥有的镜像副本）
if [ "$FORCE" = 1 ] || [ ! -d /data/openclaw-template.factory ]; then
    log "建 /data/openclaw-template.factory"
    rm -rf /data/openclaw-template.factory
    mkdir -p /data/openclaw-template.factory
    cp -a /data/openclaw-template/. /data/openclaw-template.factory/
    chown -R root:root /data/openclaw-template.factory
else
    log "/data/openclaw-template.factory 已存在，跳过"
fi

# 4) /data/factory/rootfs.img.gz —— 注意：本脚本不直接生成！
#    必须由 generate_factory_image.sh 走 pivot+umount+dd 路径生成，
#    否则镜像里的 ext4 journal 不一致，会导致目标板启动时 panic。
if [ -f /data/factory/rootfs.img.gz ] && [ -f /data/factory/rootfs.img.gz.sha256 ]; then
    log "/data/factory/rootfs.img.gz 已存在，仅校验"
    ( cd /data/factory && sha256sum -c rootfs.img.gz.sha256 ) || die "出厂镜像 sha 校验失败"
else
    log "/data/factory/rootfs.img.gz 尚未生成（这是正常的）"
    log "  ★ 下一步：运行  sudo /usr/local/bin/generate_factory_image.sh"
    log "     它会 pivot 到 tmpfs → 干净 umount rootfs → dd → 重启，约 5-7 分钟"
fi

# 5) 验证 ~/.openclaw/persistent-data 软链
PERSIST_LINK=/home/user/.openclaw/persistent-data
if [ -L "$PERSIST_LINK" ]; then
    target=$(readlink -f "$PERSIST_LINK")
    if [ "$target" != "/data/openclaw-persist" ]; then
        log "WARN: persistent-data 软链指向 $target，期望 /data/openclaw-persist"
    else
        log "persistent-data 软链 OK"
    fi
else
    log "WARN: $PERSIST_LINK 不是软链，请手动处理"
fi

# 6) 关键服务状态
log "===== 服务状态 ====="
systemctl is-enabled factory-reset-monitor.service openclaw-factory-init.service 2>&1
systemctl is-active  factory-reset-monitor.service 2>&1

# 7) Gateway active 检查（user 服务）
log "===== Gateway 状态 ====="
runuser -u user -- env HOME=/home/user XDG_RUNTIME_DIR=/run/user/1000 \
    PATH=/opt/node-v24.15.0-linux-arm64/bin:/usr/local/bin:/usr/bin:/bin \
    systemctl --user is-active openclaw-gateway.service 2>&1 || true
ss -ltnp 2>/dev/null | grep 18789 || log "(18789 暂未监听，可能 user 还未登录或 gateway 未拉起)"

# 8) 总结
log "===== 最终目录 ====="
ls -la /data
ls -lh /data/factory/

log "===== /data 配置完成 ====="
if [ ! -f /data/factory/rootfs.img.gz ]; then
    log ""
    log "★★★ 下一步：生成出厂镜像（必须）★★★"
    log "    sudo /usr/local/bin/generate_factory_image.sh"
    log "    （板子会 pivot+dd+重启，约 5-7 分钟，重启回来后长按 Recovery 即可恢复出厂）"
else
    log "出厂镜像已就绪。长按 Recovery 5s 触发恢复出厂。"
fi
touch "$DONE"
