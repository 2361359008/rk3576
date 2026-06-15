#!/bin/bash
set -u
LOG=/tmp/rebuild_data_dirs.log
DONE=/tmp/rebuild_data_dirs.DONE
FAIL=/tmp/rebuild_data_dirs.FAIL
exec >"$LOG" 2>&1

echo "[rebuild] start $(date)"
df -h / /data
rm -f "$DONE" "$FAIL"

set -e

echo "[rebuild] /data/openclaw-persist"
mkdir -p /data/openclaw-persist
chown ivicoo:ivicoo /data/openclaw-persist
chmod 0775 /data/openclaw-persist

echo "[rebuild] /data/openclaw-template (cp -a from ~/.openclaw)"
rm -rf /data/openclaw-template
mkdir -p /data/openclaw-template
cp -a /home/ivicoo/.openclaw/. /data/openclaw-template/
chown -R ivicoo:ivicoo /data/openclaw-template

echo "[rebuild] /data/openclaw-template.factory (mirror of template, root-owned)"
rm -rf /data/openclaw-template.factory
mkdir -p /data/openclaw-template.factory
cp -a /data/openclaw-template/. /data/openclaw-template.factory/
chown -R root:root /data/openclaw-template.factory

echo "[rebuild] /data/factory rootfs image"
# 注意：直接 dd 挂载中的 rootfs 会得到 ext4 journal 不一致的镜像，目标板启动会 panic。
# 必须用 generate_factory_image.sh 走 pivot+umount+dd 路径。本脚本不再生成镜像。
mkdir -p /data/factory
if [ -f /data/factory/rootfs.img.gz ] && [ -f /data/factory/rootfs.img.gz.sha256 ]; then
    echo "[rebuild] /data/factory/rootfs.img.gz 已存在，仅校验"
    ( cd /data/factory && sha256sum -c rootfs.img.gz.sha256 )
else
    echo "[rebuild] /data/factory/rootfs.img.gz 未生成"
    echo "[rebuild] ★ 下一步运行：sudo /usr/local/bin/generate_factory_image.sh"
fi

echo "[rebuild] verify symlink"
ls -l /home/ivicoo/.openclaw/persistent-data
readlink -f /home/ivicoo/.openclaw/persistent-data

echo "[rebuild] final state of /data"
ls -la /data
ls -lh /data/factory/

echo "[rebuild] OK $(date)"
touch "$DONE"
