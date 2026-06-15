#!/bin/bash
###############################################################################
# install_busybox_static.sh
# 在板子上安装一个 arm64 静态 busybox 到 /usr/bin/busybox。
# 优先 apt 安装 busybox-static；apt 不可用时回退到从 deb 离线提取。
# 适用于 RK3576 / Ubuntu 24.04 (noble) aarch64。
###############################################################################
set -e

TARGET="/usr/bin/busybox"
TMPDIR="/tmp/bb-install.$$"
ARCH="arm64"
SUITE="noble"

log() { echo "[install-busybox] $*"; }
die() { echo "[install-busybox] FATAL: $*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || die "必须以 root 运行"

# ---------- 禁用系统自动 suspend ----------
disable_suspend() {
    log "禁用系统自动 suspend..."
    mkdir -p /etc/systemd/logind.conf.d
    {
        echo "[Login]"
        echo "IdleAction=ignore"
        echo "IdleActionSec=0"
        echo "HandleLidSwitch=ignore"
        echo "HandleLidSwitchExternalPower=ignore"
        echo "HandleLidSwitchDocked=ignore"
        echo "HandleSuspendKey=ignore"
        echo "HandleHibernateKey=ignore"
    } > /etc/systemd/logind.conf.d/disable-suspend.conf
    systemctl restart systemd-logind 2>/dev/null || true
    systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target 2>/dev/null || true
    if id gdm >/dev/null 2>&1 && command -v dbus-run-session >/dev/null 2>&1 && command -v gsettings >/dev/null 2>&1; then
        runuser -u gdm -- dbus-run-session gsettings set org.gnome.settings-daemon.plugins.power sleep-inactive-ac-type "nothing" 2>/dev/null || true
        runuser -u gdm -- dbus-run-session gsettings set org.gnome.settings-daemon.plugins.power sleep-inactive-battery-type "nothing" 2>/dev/null || true
    fi
    log "suspend 已禁用"
}

disable_suspend

# ---------- 预检：保证 DNS 可用 ----------
ensure_dns() {
    # 如果能解析 ports.ubuntu.com 就什么都不做
    if getent hosts ports.ubuntu.com >/dev/null 2>&1; then
        log "DNS 正常"
        return 0
    fi
    log "DNS 不可用，写入 /etc/resolv.conf"

    # 如果 resolv.conf 是软链到 systemd-resolved 的 stub，但 stub 没生效，直接覆盖成静态文件
    if [ -L /etc/resolv.conf ]; then
        rm -f /etc/resolv.conf
    fi

    {
        echo "nameserver 223.5.5.5"
        echo "nameserver 119.29.29.29"
        echo "nameserver 8.8.8.8"
    } > /etc/resolv.conf

    # 再尝试解析；失败说明也没网络（路由/网关问题），交给用户排查
    if getent hosts ports.ubuntu.com >/dev/null 2>&1; then
        log "DNS 配置成功"
        return 0
    fi

    # 检查 IP 层是否通
    if command -v ping >/dev/null 2>&1; then
        if ! ping -c1 -W2 223.5.5.5 >/dev/null 2>&1; then
            die "无法 ping 通 223.5.5.5，板子可能没网，请检查 ip route / 网线"
        fi
    fi
    die "DNS 写入后仍解析失败，请手动检查 /etc/resolv.conf"
}

ensure_dns

# ---------- 0. 已经是 static 就直接退出 ----------
if [ -x "$TARGET" ] && file "$TARGET" 2>/dev/null | grep -q "statically linked"; then
    log "$TARGET 已存在且为静态链接，无需安装"
    "$TARGET" --help 2>&1 | head -1
    exit 0
fi

mkdir -p "$TMPDIR"
trap 'rm -rf "$TMPDIR"' EXIT

# ---------- 1. 优先走 apt ----------
if command -v apt-get >/dev/null 2>&1; then
    log "尝试 apt-get install busybox-static"
    if apt-get update -y && apt-get install -y --no-install-recommends busybox-static; then
        # Debian/Ubuntu 的 busybox-static 默认在 /bin/busybox
        SRC=""
        for cand in /bin/busybox /usr/bin/busybox /sbin/busybox; do
            if [ -x "$cand" ] && file "$cand" 2>/dev/null | grep -q "statically linked"; then
                SRC="$cand"; break
            fi
        done
        if [ -n "$SRC" ]; then
            # -ef：同 inode（Ubuntu 上 /bin 是 /usr/bin 的软链，二者其实是同一文件）
            if [ ! "$SRC" -ef "$TARGET" ]; then
                cp -a "$SRC" "$TARGET"
            fi
            chmod 755 "$TARGET"
            log "apt 安装成功：$TARGET"
            file "$TARGET"
            exit 0
        fi
        log "apt 安装完成但未找到静态二进制，回退离线方式"
    else
        log "apt 失败，回退离线方式"
    fi
fi

# ---------- 2. 离线：直接下载 deb 提取 ----------
URL_LIST="
http://ports.ubuntu.com/ubuntu-ports/pool/universe/b/busybox/
"

DEB=""
if command -v curl >/dev/null 2>&1; then
    log "通过 HTTP 抓取 busybox-static deb 列表"
    HTML="$(curl -fsSL http://ports.ubuntu.com/ubuntu-ports/pool/universe/b/busybox/ || true)"
    NAME="$(printf '%s' "$HTML" | grep -oE 'busybox-static_[^"]+_arm64\.deb' | sort -V | tail -1)"
    [ -n "$NAME" ] || die "未在 ports.ubuntu.com 找到 busybox-static_*_arm64.deb"
    log "下载 $NAME"
    curl -fsSL -o "$TMPDIR/bb.deb" "http://ports.ubuntu.com/ubuntu-ports/pool/universe/b/busybox/$NAME"
    DEB="$TMPDIR/bb.deb"
else
    die "没有 apt 也没有 curl，无法获取 busybox-static；请从 PC 推一份过来"
fi

# 提取 deb（不依赖 dpkg）
cd "$TMPDIR"
if command -v dpkg-deb >/dev/null 2>&1; then
    dpkg-deb -x "$DEB" extract
else
    ar x "$DEB"
    mkdir -p extract
    if [ -f data.tar.xz ]; then tar -C extract -xJf data.tar.xz
    elif [ -f data.tar.zst ]; then tar -C extract --zstd -xf data.tar.zst
    elif [ -f data.tar.gz ]; then tar -C extract -xzf data.tar.gz
    else die "未识别的 deb data.tar.*"
    fi
fi

SRC=""
for cand in extract/bin/busybox extract/usr/bin/busybox extract/sbin/busybox; do
    if [ -x "$cand" ]; then SRC="$cand"; break; fi
done
[ -n "$SRC" ] || die "deb 内未找到 busybox 二进制"

cp -a "$SRC" "$TARGET"
chmod 755 "$TARGET"

log "安装完成：$TARGET"
file "$TARGET"
"$TARGET" --help 2>&1 | head -1

# 验证 factory_reset.sh 里用到的 applet 是否齐全
log "验证 applet 可用性..."
MISSING=""
for a in sh dd sync reboot mount umount fuser kill sleep echo cat \
         mkdir mknod ls ps grep awk sed readlink sort gzip sha256sum basename; do
    "$TARGET" --list 2>/dev/null | grep -qx "$a" || MISSING="$MISSING $a"
done
if [ -n "$MISSING" ]; then
    log "WARNING: 缺少 applet:$MISSING"
else
    log "factory_reset.sh 所需 applet 全部就绪"
fi
