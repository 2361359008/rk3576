#!/bin/bash
set -u
LOG=/tmp/dump_userdata_small.log
OUT_DIR=/root
IMG_RAW="$OUT_DIR/userdata_small.img"
IMG_GZ="$OUT_DIR/userdata_small.img.gz"
IMG_GZ_TMP="$OUT_DIR/userdata_small.img.gz.tmp"
DONE_MARK="$OUT_DIR/userdata_small.img.gz.DONE"
FAIL_MARK="$OUT_DIR/userdata_small.img.gz.FAIL"
SHA="$OUT_DIR/userdata_small.img.gz.sha256"
MNT=/mnt/udsmall
SIZE_GB=4

exec >"$LOG" 2>&1
echo "[small] start $(date)"
df -h / /data

rm -f "$IMG_RAW" "$IMG_GZ" "$IMG_GZ_TMP" "$DONE_MARK" "$FAIL_MARK" "$SHA"

set -e
echo "[small] truncate ${SIZE_GB}G sparse file"
truncate -s ${SIZE_GB}G "$IMG_RAW"

echo "[small] mkfs.ext4"
mkfs.ext4 -F -L userdata "$IMG_RAW"

mkdir -p "$MNT"
echo "[small] mount loop"
mount -o loop "$IMG_RAW" "$MNT"

echo "[small] rsync /data -> loop"
rsync -aHAX --numeric-ids --info=stats2 /data/ "$MNT/"
sync

echo "[small] used inside loop:"
df -h "$MNT"

echo "[small] umount"
umount "$MNT"

echo "[small] gzip -1"
gzip -c -1 "$IMG_RAW" > "$IMG_GZ_TMP"
sync
mv "$IMG_GZ_TMP" "$IMG_GZ"

echo "[small] sha256sum"
cd "$OUT_DIR" && sha256sum userdata_small.img.gz > userdata_small.img.gz.sha256
sync

echo "[small] cleanup raw"
rm -f "$IMG_RAW"

ls -lh "$IMG_GZ" "$SHA"
echo "[small] OK $(date)"
touch "$DONE_MARK"
