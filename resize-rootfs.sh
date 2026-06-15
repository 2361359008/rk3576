#!/bin/bash
###############################################################################
# resize-rootfs.sh — 首次开机把 rootfs ext4 扩展到满分区
# 由 resize-rootfs.service 调用，仅运行一次（marker: /var/lib/resize-rootfs-done）
###############################################################################
set -e

ROOT_DEV="$(findmnt -no SOURCE /)"
[ -b "$ROOT_DEV" ] || { echo "[resize-rootfs] ERROR: cannot find root device"; exit 1; }

echo "[resize-rootfs] expanding $ROOT_DEV to fill partition..."
resize2fs "$ROOT_DEV"
echo "[resize-rootfs] done: $(df -h / | tail -1)"

touch /var/lib/resize-rootfs-done
