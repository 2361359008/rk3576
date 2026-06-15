#!/bin/bash
# 后处理 /data/factory/rootfs.img.gz：清掉 ext4 superblock 的 EXT4_ERROR_FS 位
set -e
cd /data/factory

if [ ! -f rootfs.img ]; then
    echo "[fix] 解压镜像..."
    gunzip -k -f rootfs.img.gz
fi
ls -lh rootfs.img

echo "[fix] 修复前 superblock state:"
tune2fs -l rootfs.img | grep -iE 'state|error count'

echo "[fix] 用 debugfs 把 state 设为 1 (EXT4_VALID_FS, 清掉 ERROR 位)..."
printf 'set_super_value state 1\nq\n' | debugfs -w rootfs.img

echo "[fix] 修复后 superblock state:"
tune2fs -l rootfs.img | grep -iE 'state|error count'

echo "[fix] 只读 fsck 验证一致性:"
e2fsck -n rootfs.img | tail -5

echo "[fix] 重新 gzip..."
gzip -1 -f rootfs.img
sha256sum rootfs.img.gz > rootfs.img.gz.sha256
echo "[fix] DONE"
ls -lh rootfs.img.gz
