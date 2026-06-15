#!/bin/bash
set -euo pipefail

DATA_DIR="/data"
OUT_DIR=""
WORK_DIR=""
ROOTFS_INIT_MB="10240"
USERDATA_INIT_MB="6144"

PRODUCT="rk3576-gkhz-v01"
BOARD="ivicoo"
OS_NAME="ubuntu"
OS_VERSION="24.04"
AB_SCHEMA="1"

DO_ROOTFS=0
DO_USERDATA=0
DO_FACTORY=0
DO_OTA=0

VERSION=""
CODE=""
MIN_CURRENT_CODE="100"
ALLOW_DOWNGRADE="0"
BOOT_IMG=""
ROOTFS_IMG_OVERRIDE=""
NO_ROOTFS_OTA=0
FACTORY_BASE_VERSION=""

log() { echo "[pack] $(date '+%H:%M:%S') $*"; }
die() { echo "[pack][ERROR] $*" >&2; exit 1; }

RUN_OUTPUTS=()
add_output() {
    local f
    for f in "$@"; do
        [ -n "$f" ] && RUN_OUTPUTS+=("$f")
    done
}

usage() {
    cat <<'EOF'
Usage:
  sudo ./ivicoo_pack.sh [options]

Build options:
  -A                 Build rootfs, userdata, factory and OTA
  -r                 Build rootfs image
  -u                 Build userdata image
  -f                 Build factory image
  -o                 Build OTA package

Path options:
  --out-dir DIR       Output base dir, default: /data/rockdev
  --work-dir DIR      Work dir, default: <out-dir>/.work
  --data-dir DIR      Data dir, default: /data

OTA options:
  --version VER       OTA firmware version, prompted only when -o is used
  --code CODE         OTA firmware code, prompted only when -o is used
  --min-current-code N
  --allow-downgrade 0|1
  --boot FILE         Add boot image into OTA
  --rootfs-img FILE   Use specified rootfs.img.gz
  --no-rootfs-ota     OTA does not include rootfs image

Image size options:
  --rootfs-size-mb N
  --userdata-size-mb N

Examples:
  sudo ./ivicoo_pack.sh -A --version 1.0.2 --code 102
  sudo ./ivicoo_pack.sh -r
  sudo ./ivicoo_pack.sh -u
  sudo ./ivicoo_pack.sh -f
  sudo ./ivicoo_pack.sh -o --version 1.0.2 --code 102
  sudo ./ivicoo_pack.sh -rfo --out-dir /mnt/usb/rockdev --version 1.0.2 --code 102
EOF
}

parse_short_opts() {
    local s="$1"
    local i c
    for ((i=0; i<${#s}; i++)); do
        c="${s:$i:1}"
        case "$c" in
            A) DO_ROOTFS=1; DO_USERDATA=1; DO_FACTORY=1; DO_OTA=1 ;;
            r) DO_ROOTFS=1 ;;
            u) DO_USERDATA=1 ;;
            f) DO_FACTORY=1 ;;
            o) DO_OTA=1 ;;
            h) usage; exit 0 ;;
            *) die "unknown option: -$c" ;;
        esac
    done
}

while [ $# -gt 0 ]; do
    case "$1" in
        -[!-]*) parse_short_opts "${1#-}"; shift ;;
        --out-dir) OUT_DIR="$2"; shift 2 ;;
        --work-dir) WORK_DIR="$2"; shift 2 ;;
        --data-dir) DATA_DIR="$2"; shift 2 ;;
        --version) VERSION="$2"; shift 2 ;;
        --code) CODE="$2"; shift 2 ;;
        --min-current-code) MIN_CURRENT_CODE="$2"; shift 2 ;;
        --allow-downgrade) ALLOW_DOWNGRADE="$2"; shift 2 ;;
        --boot) BOOT_IMG="$2"; shift 2 ;;
        --rootfs-img) ROOTFS_IMG_OVERRIDE="$2"; shift 2 ;;
        --no-rootfs-ota) NO_ROOTFS_OTA=1; shift ;;
        --rootfs-size-mb) ROOTFS_INIT_MB="$2"; shift 2 ;;
        --userdata-size-mb) USERDATA_INIT_MB="$2"; shift 2 ;;
        --help|-h) usage; exit 0 ;;
        *) die "unknown option: $1" ;;
    esac
done

[ "$DO_ROOTFS" = "1" ] || [ "$DO_USERDATA" = "1" ] || [ "$DO_FACTORY" = "1" ] || [ "$DO_OTA" = "1" ] || { usage; exit 1; }
[ "$(id -u)" -eq 0 ] || die "please run as root"

OUT_DIR="${OUT_DIR:-$DATA_DIR/rockdev}"
WORK_DIR="${WORK_DIR:-$OUT_DIR/.work}"
FACTORY_BASE_VERSION="${FACTORY_BASE_VERSION:-$DATA_DIR/factory/ivicoo_base_version}"

ROOTFS_OUT_DIR="$OUT_DIR/rootfs"
USERDATA_OUT_DIR="$OUT_DIR/userdata"
FACTORY_OUT_DIR="$OUT_DIR/factory"
OTA_OUT_DIR="$OUT_DIR/ota"

ROOTFS_GZ="$ROOTFS_OUT_DIR/rootfs.img.gz"
USERDATA_GZ="$USERDATA_OUT_DIR/userdata.img.gz"
FACTORY_IMG="$FACTORY_OUT_DIR/factory.img"

if [ "$(pwd -P)" != "$DATA_DIR" ]; then
    die "please run this script under $DATA_DIR, current: $(pwd -P)"
fi

check_cmds() {
    local missing=0
    for cmd in "$@"; do
        command -v "$cmd" >/dev/null 2>&1 || { echo "missing command: $cmd" >&2; missing=1; }
    done
    [ "$missing" = "0" ] || exit 1
}

prepare_dirs() {
    mkdir -p "$ROOTFS_OUT_DIR" "$USERDATA_OUT_DIR" "$FACTORY_OUT_DIR" "$OTA_OUT_DIR" "$WORK_DIR"
}

quiesce_system_for_pack() {
    log "quiesce system before packaging"

    for svc in factory-reset-monitor.service gdm3 gdm openclaw.service openclaw-agent.service nxserver.service nomachine.service NetworkManager bluetooth avahi-daemon cups; do
        systemctl stop "$svc" >/dev/null 2>&1 || true
    done

    systemctl stop user@1000.service >/dev/null 2>&1 || true

    pkill -TERM -u ivicoo -f openclaw >/dev/null 2>&1 || true
    pkill -TERM -u ivicoo -f node >/dev/null 2>&1 || true
    pkill -TERM -u ivicoo -f ibus >/dev/null 2>&1 || true
    sleep 2
    pkill -KILL -u ivicoo -f openclaw >/dev/null 2>&1 || true
    pkill -KILL -u ivicoo -f node >/dev/null 2>&1 || true
    pkill -KILL -u ivicoo -f ibus >/dev/null 2>&1 || true

    sync
}

cleanup_mount() {
    local mnt="$1"
    set +e
    mountpoint -q "$mnt" && umount "$mnt"
    set -e
}

build_rootfs() {
    check_cmds mkfs.ext4 e2fsck resize2fs dumpe2fs debugfs tar truncate gzip sha256sum
    prepare_dirs

    local work="$WORK_DIR/rootfs-build"
    local raw="$work/rootfs.img"
    local mnt="$work/mnt"
    local tmp="$ROOTFS_GZ.tmp"
    local excludes="dev proc sys run tmp mnt data home opt userdata lost+found"

    log "build rootfs image -> $ROOTFS_GZ"
    rm -rf "$work"
    mkdir -p "$mnt"
    rm -f "$tmp"

    truncate -s "${ROOTFS_INIT_MB}M" "$raw"
    mkfs.ext4 -F -L linuxroot -b 4096 -m 1 "$raw" >/dev/null
    mount -o loop "$raw" "$mnt"
    trap 'cleanup_mount "$mnt"; exit 1' ERR INT TERM

    for entry in /*; do
        local name
        name="$(basename "$entry")"
        case " $excludes " in *" $name "*) log "skip /$name"; continue ;; esac
        [ -L "$entry" ] && continue
        log "copy /$name"
        tar --ignore-failed-read --warning=no-file-ignored --one-file-system --xattrs --acls -cf - -C / "$name" 2>>"$work/copy-errors.log" \
            | tar --xattrs --acls -xf - -C "$mnt/" 2>>"$work/copy-errors.log" \
            || log "WARN: copy /$name had errors, see $work/copy-errors.log"
    done

    for entry in /*; do
        [ -L "$entry" ] || continue
        local name target
        name="$(basename "$entry")"
        target="$(readlink "$entry")"
        ( cd "$mnt" && ln -sf "$target" "$name" )
    done

    for d in dev proc sys run tmp mnt data home opt userdata; do
        mkdir -p "$mnt/$d"
    done
    chmod 1777 "$mnt/tmp"
    : > "$mnt/etc/machine-id" 2>/dev/null || true
    rm -f "$mnt/var/lib/dbus/machine-id" 2>/dev/null || true
    rm -f "$mnt/var/lib/resize-rootfs-done" 2>/dev/null || true
    rm -f "$mnt/etc/ssh/ssh_host_"* 2>/dev/null || true

    sync
    umount "$mnt"
    trap - ERR INT TERM

    e2fsck -p -f "$raw" || e2fsck -fy "$raw" || true
    resize2fs -M "$raw" >/dev/null
    e2fsck -fy "$raw" >/dev/null || true
    printf 'set_super_value state 1\nq\n' | debugfs -w "$raw" >/dev/null 2>&1 || true

    local block_size block_count new_size raw_human
    block_size="$(dumpe2fs -h "$raw" 2>/dev/null | awk '/Block size:/{print $3}')"
    block_count="$(dumpe2fs -h "$raw" 2>/dev/null | awk '/Block count:/{print $3}')"
    [ -n "$block_size" ] && [ -n "$block_count" ] || die "cannot read rootfs image size"
    new_size=$(( block_size * block_count ))
    truncate -s "$new_size" "$raw"
    raw_human="$(ls -lh "$raw" | awk '{print $5}')"

    gzip -1 -c "$raw" > "$tmp"
    mv "$tmp" "$ROOTFS_GZ"
    ( cd "$ROOTFS_OUT_DIR" && sha256sum rootfs.img.gz > rootfs.img.gz.sha256sum && sha256sum -c rootfs.img.gz.sha256sum )

    rm -rf "$work"
    log "rootfs done: raw=$raw_human gz=$(ls -lh "$ROOTFS_GZ" | awk '{print $5}')"
    add_output "$ROOTFS_GZ" "$ROOTFS_GZ.sha256sum"
}

build_userdata() {
    check_cmds mkfs.ext4 e2fsck resize2fs dumpe2fs debugfs tar truncate gzip sha256sum
    prepare_dirs

    [ -d "$DATA_DIR/home" ] || die "$DATA_DIR/home not found"
    [ -d "$DATA_DIR/opt" ] || die "$DATA_DIR/opt not found"

    local work="$WORK_DIR/userdata-build"
    local raw="$work/userdata.img"
    local mnt="$work/mnt"
    local tmp="$USERDATA_GZ.tmp"

    log "build userdata image -> $USERDATA_GZ"
    rm -rf "$work"
    mkdir -p "$mnt"
    rm -f "$tmp"

    truncate -s "${USERDATA_INIT_MB}M" "$raw"
    mkfs.ext4 -F -L userdata -b 4096 -m 1 "$raw" >/dev/null
    mount -o loop "$raw" "$mnt"
    trap 'cleanup_mount "$mnt"; exit 1' ERR INT TERM

    mkdir -p "$mnt/factory" "$mnt/ota" "$mnt/recovery"
    tar --numeric-owner --xattrs --acls -cpf - -C "$DATA_DIR" home opt \
        | tar --xattrs --acls -xpf - -C "$mnt"

    sync
    umount "$mnt"
    trap - ERR INT TERM

    e2fsck -p -f "$raw" || e2fsck -fy "$raw" || true
    resize2fs -M "$raw" >/dev/null
    e2fsck -fy "$raw" >/dev/null || true
    printf 'set_super_value state 1\nq\n' | debugfs -w "$raw" >/dev/null 2>&1 || true

    local block_size block_count new_size raw_human
    block_size="$(dumpe2fs -h "$raw" 2>/dev/null | awk '/Block size:/{print $3}')"
    block_count="$(dumpe2fs -h "$raw" 2>/dev/null | awk '/Block count:/{print $3}')"
    [ -n "$block_size" ] && [ -n "$block_count" ] || die "cannot read userdata image size"
    new_size=$(( block_size * block_count ))
    truncate -s "$new_size" "$raw"
    raw_human="$(ls -lh "$raw" | awk '{print $5}')"

    gzip -1 -c "$raw" > "$tmp"
    mv "$tmp" "$USERDATA_GZ"
    ( cd "$USERDATA_OUT_DIR" && sha256sum userdata.img.gz > userdata.img.gz.sha256 && sha256sum -c userdata.img.gz.sha256 )

    rm -rf "$work"
    log "userdata done: raw=$raw_human gz=$(ls -lh "$USERDATA_GZ" | awk '{print $5}')"
    add_output "$USERDATA_GZ" "$USERDATA_GZ.sha256"
}

build_factory() {
    check_cmds mksquashfs tar sha256sum
    prepare_dirs

    local rootfs_src="${ROOTFS_IMG_OVERRIDE:-$ROOTFS_GZ}"
    local work="$WORK_DIR/factory-build"
    local staging="$work/factory_src"
    local homeopt="$staging/homeopt.tar.gz"

    [ -f "$rootfs_src" ] || die "rootfs image not found: $rootfs_src, build rootfs first or use --rootfs-img"
    [ -f "$FACTORY_BASE_VERSION" ] || die "ivicoo_base_version not found: $FACTORY_BASE_VERSION"
    [ -d "$DATA_DIR/home" ] || die "$DATA_DIR/home not found"
    [ -d "$DATA_DIR/opt" ] || die "$DATA_DIR/opt not found"

    log "build factory image -> $FACTORY_IMG"
    rm -rf "$work"
    mkdir -p "$staging" "$FACTORY_OUT_DIR"

    cp -a "$rootfs_src" "$staging/rootfs.img.gz"
    cp -a "$FACTORY_BASE_VERSION" "$staging/ivicoo_base_version"
    tar --numeric-owner -czpf "$homeopt" -C "$DATA_DIR" home opt

    (
        cd "$staging"
        sha256sum rootfs.img.gz > rootfs.img.gz.sha256sum
        sha256sum homeopt.tar.gz > homeopt.tar.gz.sha256sum
        sha256sum -c rootfs.img.gz.sha256sum
        sha256sum -c homeopt.tar.gz.sha256sum
    )

    rm -f "$FACTORY_IMG"
    mksquashfs "$staging" "$FACTORY_IMG" -comp gzip -b 1M -noappend -all-root -no-xattrs >/dev/null
    sync
    rm -rf "$work"
    log "factory done: $(ls -lh "$FACTORY_IMG" | awk '{print $5}') $FACTORY_IMG"
    add_output "$FACTORY_IMG"
}

prompt_ota_info() {
    if [ -z "$VERSION" ]; then
        read -r -p "Input OTA firmware version: " VERSION
    fi
    if [ -z "$CODE" ]; then
        read -r -p "Input OTA firmware code: " CODE
    fi
    [ -n "$VERSION" ] || die "empty OTA version"
    [ -n "$CODE" ] || die "empty OTA code"
}

build_ota() {
    check_cmds tar sha256sum
    prepare_dirs
    prompt_ota_info

    local rootfs_src="${ROOTFS_IMG_OVERRIDE:-$ROOTFS_GZ}"
    local update_boot=0
    local update_rootfs=0
    local outdir="$WORK_DIR/ota_${VERSION}_${CODE}"
    local outpkg="$OTA_OUT_DIR/rk3576-ubuntu-ota-v${VERSION}.tar.gz"
    local boot_base=""
    local rootfs_base=""

    if [ -n "$BOOT_IMG" ]; then
        [ -f "$BOOT_IMG" ] || die "boot image not found: $BOOT_IMG"
        update_boot=1
    fi

    if [ "$NO_ROOTFS_OTA" = "0" ]; then
        [ -f "$rootfs_src" ] || die "rootfs image not found for OTA: $rootfs_src"
        update_rootfs=1
    fi

    [ "$update_boot" = "1" ] || [ "$update_rootfs" = "1" ] || die "OTA needs boot image or rootfs image"

    log "build OTA package -> $outpkg"
    rm -rf "$outdir"
    mkdir -p "$outdir" "$OTA_OUT_DIR"

    if [ "$update_boot" = "1" ]; then
        boot_base="$(basename "$BOOT_IMG")"
        cp -a "$BOOT_IMG" "$outdir/$boot_base"
    fi

    if [ "$update_rootfs" = "1" ]; then
        rootfs_base="$(basename "$rootfs_src")"
        cp -a "$rootfs_src" "$outdir/$rootfs_base"
    fi

    local build_time
    build_time="$(date '+%F_%H%M')"

    cat > "$outdir/manifest.conf" <<EOF_MANIFEST
PRODUCT=$PRODUCT
BOARD=$BOARD
OS=$OS_NAME
OS_VERSION=$OS_VERSION
FIRMWARE_VERSION=$VERSION
FIRMWARE_CODE=$CODE
AB_SCHEMA=$AB_SCHEMA
BUILD_TIME=$build_time
MIN_CURRENT_CODE=$MIN_CURRENT_CODE
ALLOW_DOWNGRADE=$ALLOW_DOWNGRADE

UPDATE_BOOT=$update_boot
BOOT_IMG=$boot_base

UPDATE_ROOTFS=$update_rootfs
ROOTFS_IMG=$rootfs_base
ROOTFS_COMPRESS=gzip
EOF_MANIFEST

    (
        cd "$outdir"
        local sha_files="manifest.conf"
        [ "$update_boot" = "1" ] && sha_files="$sha_files $boot_base"
        [ "$update_rootfs" = "1" ] && sha_files="$sha_files $rootfs_base"
        sha256sum $sha_files > manifest.sha256
    )

    rm -f "$outpkg"
    tar -czf "$outpkg" -C "$outdir" .
    rm -rf "$outdir"
    log "OTA done: $(ls -lh "$outpkg" | awk '{print $5}') $outpkg"
    add_output "$outpkg"
}

prepare_dirs

log "data dir: $DATA_DIR"
log "output dir: $OUT_DIR"
log "work dir: $WORK_DIR"

[ "$DO_ROOTFS" = "1" ] && build_rootfs
[ "$DO_USERDATA" = "1" ] && build_userdata
[ "$DO_FACTORY" = "1" ] && build_factory
[ "$DO_OTA" = "1" ] && build_ota

log "all selected tasks completed"
log "outputs generated in this run:"
if [ "${#RUN_OUTPUTS[@]}" -eq 0 ]; then
    log "no output files recorded"
else
    printf '%s\n' "${RUN_OUTPUTS[@]}" | awk '!seen[$0]++'
fi
