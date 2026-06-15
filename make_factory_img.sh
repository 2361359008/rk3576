#!/bin/bash
set -euo pipefail

# 用法：
#   cd /data
#   sudo bash make_factory_img.sh
#
# 可选指定输出路径：
#   sudo bash make_factory_img.sh /data/factory.img

DATA_DIR="/data"
OLD_FACTORY_DIR="${DATA_DIR}/factory_img"
MOUNTED_FACTORY_DIR="${DATA_DIR}/factory"
OUTPUT_IMG="${1:-${DATA_DIR}/factory.img}"

WORK_DIR="/tmp/factory_build"
STAGING_DIR="${WORK_DIR}/factory_src"
HOMEOPT_TMP="/tmp/homeopt.tar.gz"

if [ "$(id -u)" -ne 0 ]; then
    echo "[factory][ERROR] 请使用 root 执行，例如：sudo $0"
    exit 1
fi

if ! command -v mksquashfs >/dev/null 2>&1; then
    echo "[factory][ERROR] 找不到 mksquashfs，请先安装："
    echo "  sudo apt update"
    echo "  sudo apt install squashfs-tools"
    exit 1
fi

if [ ! -d "${DATA_DIR}/home" ]; then
    echo "[factory][ERROR] ${DATA_DIR}/home 不存在"
    exit 1
fi

if [ ! -d "${DATA_DIR}/opt" ]; then
    echo "[factory][ERROR] ${DATA_DIR}/opt 不存在"
    exit 1
fi

if [ ! -d "${OLD_FACTORY_DIR}" ]; then
    echo "[factory] ${OLD_FACTORY_DIR} 不存在，创建目录"
    mkdir -p "${OLD_FACTORY_DIR}"
fi

if [ ! -f "${OLD_FACTORY_DIR}/rootfs.img.gz" ]; then
    echo "[factory][ERROR] 缺少 ${OLD_FACTORY_DIR}/rootfs.img.gz"
    exit 1
fi

if [ ! -f "${OLD_FACTORY_DIR}/ivicoo_base_version" ]; then
    if [ -f "${MOUNTED_FACTORY_DIR}/ivicoo_base_version" ]; then
        cp -a "${MOUNTED_FACTORY_DIR}/ivicoo_base_version" "${OLD_FACTORY_DIR}/"
    else
        echo "[factory][ERROR] 缺少 ${OLD_FACTORY_DIR}/ivicoo_base_version"
        exit 1
    fi
fi

echo "[factory] 清理临时目录..."
rm -rf "${WORK_DIR}"
mkdir -p "${STAGING_DIR}"

echo "[factory] 打包 /data/home 和 /data/opt -> ${HOMEOPT_TMP}"

cd "${DATA_DIR}"

tar --numeric-owner -czpf "${HOMEOPT_TMP}" home opt

echo "[factory] homeopt.tar.gz 大小："
ls -lh "${HOMEOPT_TMP}"

echo "[factory] 准备 factory 源目录：${STAGING_DIR}"

cp -a "${OLD_FACTORY_DIR}/rootfs.img.gz" "${STAGING_DIR}/"
cp -a "${OLD_FACTORY_DIR}/ivicoo_base_version" "${STAGING_DIR}/"
cp -a "${HOMEOPT_TMP}" "${STAGING_DIR}/homeopt.tar.gz"

echo "[factory] 生成 sha256sum 校验文件..."

cd "${STAGING_DIR}"

sha256sum rootfs.img.gz > rootfs.img.gz.sha256sum
sha256sum homeopt.tar.gz > homeopt.tar.gz.sha256sum

echo "[factory] factory 源目录内容："
ls -lh "${STAGING_DIR}"

echo "[factory] 校验 rootfs.img.gz..."
sha256sum -c rootfs.img.gz.sha256sum

echo "[factory] 校验 homeopt.tar.gz..."
sha256sum -c homeopt.tar.gz.sha256sum

if [ -f "${OUTPUT_IMG}" ]; then
    echo "[factory] 删除旧镜像：${OUTPUT_IMG}"
    rm -f "${OUTPUT_IMG}"
fi

echo "[factory] 生成 SquashFS 镜像：${OUTPUT_IMG}"

mksquashfs "${STAGING_DIR}" "${OUTPUT_IMG}" \
    -comp gzip \
    -b 1M \
    -noappend \
    -all-root \
    -no-xattrs

sync

echo "[factory] 生成完成："
ls -lh "${OUTPUT_IMG}"

echo "[factory] ===== factory.img 制作完成 ====="
