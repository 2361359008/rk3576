#!/bin/bash
set -u
LOG=/tmp/dump_userdata.log
OUT_DIR=/root
TMP="$OUT_DIR/userdata.img.gz.tmp"
FINAL="$OUT_DIR/userdata.img.gz"
DONE_MARK="$OUT_DIR/userdata.img.gz.DONE"
FAIL_MARK="$OUT_DIR/userdata.img.gz.FAIL"
SHA="$OUT_DIR/userdata.img.gz.sha256"
DEV=$(readlink -f /dev/disk/by-partlabel/userdata)

exec >"$LOG" 2>&1
echo "[dump] start $(date)"
echo "[dump] device=$DEV"
df -h / /data
rm -f "$TMP" "$FINAL" "$DONE_MARK" "$FAIL_MARK" "$SHA"
sync
if dd if="$DEV" bs=4M status=progress | gzip -1 > "$TMP"; then
    sync
    mv "$TMP" "$FINAL"
    cd "$OUT_DIR" && sha256sum userdata.img.gz > userdata.img.gz.sha256
    sync
    echo "[dump] OK $(date)"
    ls -lh "$FINAL" "$SHA"
    touch "$DONE_MARK"
else
    rc=$?
    echo "[dump] FAIL rc=$rc $(date)"
    touch "$FAIL_MARK"
    exit $rc
fi
