#!/bin/bash
set -e

ROOTFS_PART="/dev/disk/by-partlabel/rootfs"
USERDATA_PART="/dev/disk/by-partlabel/userdata"
NEWROOT="/mnt/ramroot-fsck"
TMPFS_SIZE="256M"
BUSYBOX_STATIC="/usr/bin/busybox"

log() {
    echo "[offline_fsck] $(date '+%H:%M:%S') $*"
}

die() {
    log "FATAL: $*"
    exit 1
}

copy_binary_with_libs() {
    local bin="$1"
    local dest="$NEWROOT$bin"
    [ -x "$bin" ] || die "missing binary: $bin"
    mkdir -p "$(dirname "$dest")"
    cp -L "$bin" "$dest"
    ldd "$bin" 2>/dev/null | awk '{ for (i=1; i<=NF; i++) if ($i ~ /^\//) print $i }' | while read lib; do
        mkdir -p "$NEWROOT$(dirname "$lib")"
        cp -L "$lib" "$NEWROOT$lib"
    done
    if [ -e /lib/ld-linux-aarch64.so.1 ]; then
        mkdir -p "$NEWROOT/lib"
        cp -L /lib/ld-linux-aarch64.so.1 "$NEWROOT/lib/ld-linux-aarch64.so.1"
    fi
}

[ "$(id -u)" -eq 0 ] || die "must run as root"
[ -b "$ROOTFS_PART" ] || die "rootfs partition not found"
[ -b "$USERDATA_PART" ] || die "userdata partition not found"
[ -x "$BUSYBOX_STATIC" ] || die "busybox-static not found"
[ -x /usr/sbin/e2fsck ] || die "e2fsck not found"

ROOTFS_DEV="$(readlink -f "$ROOTFS_PART")"
USERDATA_DEV="$(readlink -f "$USERDATA_PART")"

log "rootfs=$ROOTFS_DEV userdata=$USERDATA_DEV"
log "stopping non-critical services"
for svc in factory-reset-monitor.service openclaw-factory-init.service NetworkManager bluetooth avahi-daemon cups dbus; do
    systemctl stop "$svc" 2>/dev/null || true
done
systemctl stop user@1000.service 2>/dev/null || true
systemctl stop user@1001.service 2>/dev/null || true
pkill -KILL -u user 2>/dev/null || true
pkill -KILL -u bearkey 2>/dev/null || true
sleep 2
sync

log "mounting tmpfs root"
umount "$NEWROOT" 2>/dev/null || true
mkdir -p "$NEWROOT"
mount -t tmpfs -o size="$TMPFS_SIZE" tmpfs "$NEWROOT"

log "building tmpfs root"
mkdir -p "$NEWROOT"/{bin,sbin,usr/sbin,dev,proc,sys,etc,lib,lib64,tmp,mnt,oldroot,run}
cp "$BUSYBOX_STATIC" "$NEWROOT/bin/busybox"
chmod +x "$NEWROOT/bin/busybox"
for cmd in sh sync reboot mount umount kill sleep echo cat mkdir mknod ls ps grep awk sed readlink sort date; do
    ln -sf busybox "$NEWROOT/bin/$cmd"
done
copy_binary_with_libs /usr/sbin/e2fsck
copy_binary_with_libs /usr/sbin/tune2fs
copy_binary_with_libs /usr/sbin/resize2fs 2>/dev/null || true

cat > "$NEWROOT/bin/stage2-fsck.sh" << 'STAGE2_EOF'
#!/bin/sh
export PATH=/bin:/sbin:/usr/sbin

ROOTFS_PART="__ROOTFS_PART__"
USERDATA_PART="__USERDATA_PART__"

log() {
    echo "[stage2-fsck] $*"
}

log "entered tmpfs root"
mount -t proc proc /proc 2>/dev/null
mount -t sysfs sysfs /sys 2>/dev/null
mount -t devtmpfs devtmpfs /dev 2>/dev/null

mkdir -p /data
mount --move /oldroot/data /data 2>/dev/null || mount "$USERDATA_PART" /data 2>/dev/null || true

log "killing processes still using old root"
MYPID=$$
for pid in $(ls /proc | grep -E '^[0-9]+$'); do
    [ "$pid" = "1" ] && continue
    [ "$pid" = "$MYPID" ] && continue
    root_link=$(readlink "/proc/$pid/root" 2>/dev/null)
    if echo "$root_link" | grep -q "oldroot"; then
        kill -9 "$pid" 2>/dev/null || true
    fi
done
sleep 1

log "unmounting old root children"
cat /proc/mounts | grep '/oldroot' | awk '{print $2}' | sort -r | while read mp; do
    umount "$mp" 2>/dev/null || umount -l "$mp" 2>/dev/null || true
done

log "unmounting old root"
umount /oldroot 2>/dev/null || umount -l /oldroot 2>/dev/null || true
sleep 1

if cat /proc/mounts | grep -q "$ROOTFS_PART"; then
    log "WARNING: rootfs still appears mounted; attempting lazy unmount"
    umount -l /oldroot 2>/dev/null || true
    sleep 1
fi

log "checking e2fsck availability"
ls -l /usr/sbin/e2fsck /lib/ld-linux-aarch64.so.1 2>/dev/null || true

log "running e2fsck -fy $ROOTFS_PART"
/usr/sbin/e2fsck -fy "$ROOTFS_PART"
FSCK_RC=$?
log "e2fsck exit code: $FSCK_RC"

log "post-check tune2fs state"
/usr/sbin/tune2fs -l "$ROOTFS_PART" 2>/dev/null | grep 'Filesystem state' || true
sync
sync
sync
log "rebooting"
sleep 2
reboot -f
STAGE2_EOF

sed -i "s|__ROOTFS_PART__|${ROOTFS_DEV}|g" "$NEWROOT/bin/stage2-fsck.sh"
sed -i "s|__USERDATA_PART__|${USERDATA_DEV}|g" "$NEWROOT/bin/stage2-fsck.sh"
chmod +x "$NEWROOT/bin/stage2-fsck.sh"

log "pivoting to tmpfs root"
mount --make-rprivate /
mount -t devtmpfs devtmpfs "$NEWROOT/dev"
cd "$NEWROOT"
pivot_root . oldroot
exec /bin/sh /bin/stage2-fsck.sh
