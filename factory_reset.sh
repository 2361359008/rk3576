#!/bin/bash
set -e

# ===================== 配置区（根据实际分区修改） =====================
FACTORY_IMAGE="/data/factory/rootfs.img.gz"    # 存放出厂 rootfs 镜像的分区
ROOTFS_PART="/dev/disk/by-partlabel/rootfs"     # 当前 rootfs 分区
USERDATA_PART="/dev/disk/by-partlabel/userdata"
TMPFS_SIZE="512M"                 # tmpfs 大小（需容纳 busybox + 脚本）
BUSYBOX_STATIC="/usr/bin/busybox" # 静态编译 busybox 路径
NEWROOT="/mnt/ramroot"
DD_BS="4M"
QT_DISPLAY="/usr/local/bin/factory_reset_qt_display"
QT_STATUS="/run/factory_reset_ui.status"
QT_KMS_CONFIG="/run/factory_reset_qt_kms.json"
UI_REQUEST="/run/factory_reset_ui.request"
UI_CHOICE="/run/factory_reset_ui.choice"
DEFAULT_RESET_MODE="rootfs"
RESET_MODE=""
DRY_RUN="${FACTORY_RESET_DRY_RUN:-0}"
UI_LANG="en"
RESET_PROGRESS_START_TS=""
RESET_PROGRESS_TOTAL_SEC=""
# =====================================================================

log() {
    echo "[factory_reset] $(date '+%H:%M:%S') $*"
}

detect_ui_lang() {
    local account_lang=""
    if [ -f /var/lib/AccountsService/users/ivicoo ]; then
        account_lang="$(grep -E '^Languages=' /var/lib/AccountsService/users/ivicoo 2>/dev/null | head -1 | cut -d= -f2- || true)"
        if [ -n "$account_lang" ]; then
            if printf '%s\n' "$account_lang" | grep -Eiq '(^|[;_.-])zh([_;.-]|$)|zh_CN|zh_TW|zh_HK|zh_SG'; then
                printf 'zh_CN'
            else
                printf 'en'
            fi
            return
        fi
    fi
    local lang_text=""
    lang_text="$lang_text
${LANG:-}
$(locale 2>/dev/null | grep -E '^(LANG|LC_MESSAGES)=' || true)"
    if printf '%s\n' "$lang_text" | grep -Eiq '(^|[=;_.-])zh([_;.-]|$)|zh_CN|zh_TW|zh_HK|zh_SG'; then
        printf 'zh_CN'
    else
        printf 'en'
    fi
}

tr_title() {
    case "$1" in
        reset) [ "$UI_LANG" = "zh_CN" ] && printf '一键恢复设置' || printf 'ONE-CLICK RESTORE' ;;
        failed) [ "$UI_LANG" = "zh_CN" ] && printf '一键恢复设置失败' || printf 'ONE-CLICK RESTORE FAILED' ;;
        complete) [ "$UI_LANG" = "zh_CN" ] && printf '一键恢复设置完成' || printf 'ONE-CLICK RESTORE COMPLETE' ;;
    esac
}

write_qt_kms_config() {
    mkdir -p "$(dirname "$QT_KMS_CONFIG")"
    cat > "$QT_KMS_CONFIG" << 'EOF'
{
  "device": "/dev/dri/card0",
  "hwcursor": false,
  "pbuffers": true,
  "outputs": [
    { "name": "HDMI-A-1", "mode": "1920x1080" }
  ]
}
EOF
}

start_qt_ui() {
    [ -x "$QT_DISPLAY" ] || return 0
    [ -e /dev/dri/card0 ] || return 0
    if ps -ef | grep -F "$QT_DISPLAY" | grep -v grep >/dev/null 2>&1; then
        return 0
    fi
    write_qt_kms_config
    systemctl stop gdm3 2>/dev/null || systemctl stop gdm 2>/dev/null || systemctl stop display-manager 2>/dev/null || true
    QT_QPA_PLATFORM=eglfs QT_QPA_EGLFS_INTEGRATION=eglfs_kms QT_QPA_EGLFS_KMS_CONFIG="$QT_KMS_CONFIG" \
        "$QT_DISPLAY" "$(tr_title reset)" "$(tr_msg start)" 0 0 "$QT_STATUS" >/run/factory_reset_qt.log 2>&1 &
    sleep 1
}

stop_qt_ui() {
    rm -f "$UI_REQUEST"
    pkill -f "$QT_DISPLAY" 2>/dev/null || true
}

restore_desktop() {
    systemctl start gdm3 2>/dev/null || systemctl start gdm 2>/dev/null || systemctl start display-manager 2>/dev/null || true
}

screen() {
    local title="$1"
    local line1="${2:-}"
    local progress="${3:-0}"
    mkdir -p "$(dirname "$QT_STATUS")"
    {
        printf '%s\n' "$title"
        printf '%s\n' "$line1"
        printf '%s\n' "$progress"
        printf '%s\n' "$UI_LANG"
    } > "$QT_STATUS"
    start_qt_ui
    command -v setterm >/dev/null 2>&1 && setterm -blank 0 -powerdown 0 -powersave off >/dev/tty2 2>/dev/null || true
    for tty in /dev/tty2 /dev/tty0 /dev/console; do
        [ -w "$tty" ] || continue
        {
            printf '\033c\033[2J\033[H'
            printf '\n\n'
            printf '============================================================\n'
            printf '                 %s\n' "$title"
            printf '============================================================\n\n'
            [ -n "$line1" ] && printf '  %s\n\n' "$line1"
            printf '  Progress: %s%%\n\n' "$progress"
            printf '  Time: %s\n' "$(date '+%Y-%m-%d %H:%M:%S')"
        } > "$tty" 2>/dev/null || true
    done
}

ask_reset_mode() {
    local left=600
    local choice=""

    rm -f "$UI_CHOICE" "$UI_REQUEST"
    printf 'select_mode\n' > "$UI_REQUEST"
    screen "$(tr_title reset)" "$([ "$UI_LANG" = "zh_CN" ] && printf '请选择一键恢复方式，60 秒后取消' || printf 'Select restore mode. Cancel in 60s.')" 0

    while [ "$left" -gt 0 ]; do
        if [ -f "$UI_CHOICE" ]; then
            choice="$(cat "$UI_CHOICE" 2>/dev/null || true)"
            case "$choice" in
                rootfs|userdata|all)
                    RESET_MODE="$choice"
                    RESET_PROGRESS_START_TS="$(date +%s)"
                    case "$RESET_MODE" in
                        rootfs) RESET_PROGRESS_TOTAL_SEC=95 ;;
                        userdata) RESET_PROGRESS_TOTAL_SEC=122 ;;
                        all) RESET_PROGRESS_TOTAL_SEC=217 ;;
                    esac
                    rm -f "$UI_REQUEST"
                    screen "$(tr_title reset)" "$(tr_msg preparing)" 0
                    log "用户选择恢复模式: $RESET_MODE"
                    return 0
                    ;;
            esac
        fi
        if ! ps -ef | grep -F "$QT_DISPLAY" | grep -v grep >/dev/null 2>&1; then
            rm -f "$UI_REQUEST"
            log "Qt 界面已退出，取消恢复出厂"
            restore_desktop
            exit 0
        fi
        sleep 0.1
        left=$((left - 1))
    done

    rm -f "$UI_REQUEST"
    log "60 秒内未收到用户选择，取消恢复出厂"
    stop_qt_ui
    restore_desktop
    exit 0
}

die() {
    log "FATAL: $*"
    screen "$(tr_title failed)" "$*" 100
    exit 1
}

finish_reset() {
    log "恢复出厂完成，准备重启"
    screen "$(tr_title complete)" "$(tr_msg completed)" 100
    sync
    sleep 2
    if [ "$DRY_RUN" = "1" ]; then
        log "DRY_RUN: skip reboot"
        stop_qt_ui
        restore_desktop
        return 0
    fi
    reboot
}

# ===================== A/B 恢复出厂配置 =====================
FACTORY_IMAGE="/data/factory/rootfs.img.gz"
USERDATA_PART="/dev/disk/by-partlabel/userdata"
DD_BS="4M"
UPDATE_ENGINE="/usr/bin/updateEngine"
# ===========================================================

tr_msg() {
    case "$1" in
        start) [ "$UI_LANG" = "zh_CN" ] && printf '正在启动一键恢复设置流程...' || printf 'Starting one-click restore' ;;
        preparing) [ "$UI_LANG" = "zh_CN" ] && printf '正在准备一键恢复设置...' || printf 'Preparing one-click restore...' ;;
        select) [ "$UI_LANG" = "zh_CN" ] && printf '请选择一键恢复方式...' || printf 'Select restore mode...' ;;
        verifying) [ "$UI_LANG" = "zh_CN" ] && printf '正在校验出厂镜像...' || printf 'Verifying factory image...' ;;
        detecting) [ "$UI_LANG" = "zh_CN" ] && printf '正在检测当前启动槽...' || printf 'Detecting current slot...' ;;
        flashing) [ "$UI_LANG" = "zh_CN" ] && printf '正在刷写备用系统分区...' || printf 'Flashing inactive system slot...' ;;
        flashing_elapsed) [ "$UI_LANG" = "zh_CN" ] && printf '正在刷写备用系统分区... 已用时 %s 秒。' "$2" || printf 'Flashing inactive system slot... Elapsed %ss.' "$2" ;;
        checking) [ "$UI_LANG" = "zh_CN" ] && printf '正在检查文件系统...' || printf 'Checking filesystem...' ;;
        restoring_userdata) [ "$UI_LANG" = "zh_CN" ] && printf '正在恢复 /home 和 /opt 出厂数据...' || printf 'Restoring /home and /opt factory data...' ;;
        switching) [ "$UI_LANG" = "zh_CN" ] && printf '正在切换到恢复后的系统...' || printf 'Switching to restored system...' ;;
        completed) [ "$UI_LANG" = "zh_CN" ] && printf '一键恢复设置已完成，即将重启...' || printf 'One-click restore completed. Rebooting...' ;;
    esac
}

progress_msg() {
    local msg="$1"
    local elapsed="$2"
    [ "$UI_LANG" = "zh_CN" ] && printf '%s 已用时 %s 秒。' "$msg" "$elapsed" || printf '%s Elapsed %ss.' "$msg" "$elapsed"
}

progress_elapsed() {
    local now
    now="$(date +%s)"
    [ -n "$RESET_PROGRESS_START_TS" ] || RESET_PROGRESS_START_TS="$now"
    printf '%s' "$((now - RESET_PROGRESS_START_TS))"
}

progress_value() {
    local fallback="${1:-0}"
    local elapsed="${2:-0}"
    local value

    if [ -n "$RESET_PROGRESS_TOTAL_SEC" ] && [ "$RESET_PROGRESS_TOTAL_SEC" -gt 0 ] 2>/dev/null; then
        value=$((elapsed * 99 / RESET_PROGRESS_TOTAL_SEC))
        [ "$value" -lt 1 ] && value=1
        [ "$value" -gt 99 ] && value=99
        printf '%s' "$value"
        return 0
    fi

    [ "$fallback" -lt 0 ] && fallback=0
    [ "$fallback" -gt 99 ] && fallback=99
    printf '%s' "$fallback"
}

progress_screen() {
    local msg="$1"
    local progress="${2:-0}"
    local elapsed
    elapsed="$(progress_elapsed)"
    screen "$(tr_title reset)" "$(progress_msg "$msg" "$elapsed")" "$(progress_value "$progress" "$elapsed")"
}

run_fake_progress() {
    local start="$1"
    local end="$2"
    local step="$3"
    local msg="$4"
    shift 4
    local pid

    [ -n "$RESET_PROGRESS_START_TS" ] || RESET_PROGRESS_START_TS="$(date +%s)"
    "$@" &
    pid=$!

    while kill -0 "$pid" 2>/dev/null; do
        progress_screen "$msg" "$start"
        sleep 1
    done

    wait "$pid" || return 1

    progress_screen "$msg" "$end"
}

fake_task_sleep() {
    sleep "${1:-2}"
}

prepare_ab_devnodes() {
    mkdir -p /dev/block/by-name

    for p in misc boot_a boot_b system_a system_b userdata; do
        if [ -e "/dev/disk/by-partlabel/$p" ]; then
            ln -sf "/dev/disk/by-partlabel/$p" "/dev/block/by-name/$p"
        fi
    done
}

detect_current_slot() {
    local cmdline root_src root_label

    cmdline="$(cat /proc/cmdline)"

    case "$cmdline" in
        *android_slotsufix=_a*|*androidboot.slot_suffix=_a*)
            CURRENT_SLOT="a"
            TARGET_SLOT="b"
            return 0
            ;;
        *android_slotsufix=_b*|*androidboot.slot_suffix=_b*)
            CURRENT_SLOT="b"
            TARGET_SLOT="a"
            return 0
            ;;
    esac

    #根据当前 / 挂载的 PARTLABEL 判断
    root_src="$(findmnt -no SOURCE / 2>/dev/null || true)"
    root_src="$(readlink -f "$root_src" 2>/dev/null || printf '%s' "$root_src")"

    root_label="$(lsblk -no PARTLABEL "$root_src" 2>/dev/null | head -1 || true)"
    case "$root_label" in
        system_a)
            CURRENT_SLOT="a"
            TARGET_SLOT="b"
            ;;
        system_b)
            CURRENT_SLOT="b"
            TARGET_SLOT="a"
            ;;
        *)
            die "无法判断当前 A/B slot，cmdline=$cmdline root=$root_src label=$root_label"
            ;;
    esac
}

check_not_mounted() {
    local dev="$1"
    local realdev

    realdev="$(readlink -f "$dev")"

    if findmnt -rn -S "$dev" >/dev/null 2>&1 || findmnt -rn -S "$realdev" >/dev/null 2>&1; then
        die "目标分区仍被挂载，禁止刷写: $dev -> $realdev"
    fi
}

check_image_size() {
    local img="$1"
    local dev="$2"
    local img_size dev_size
    [ -b "$dev" ] || die "目标分区不存在: $dev"
}

flash_rootfs_gz() {
    local img="$1"
    local dev="$2"
    local start_progress="${3:-0}"

    if [ "$DRY_RUN" = "1" ]; then
        run_fake_progress "$start_progress" 95 5 "$(tr_msg flashing)" fake_task_sleep 2
        log "DRY_RUN: skip flashing $img to $dev"
        return 0
    fi

    run_fake_progress "$start_progress" 95 5 "$(tr_msg flashing)" bash -c "set -o pipefail; gzip -dc \"\$1\" | dd of=\"\$2\" bs=\"\$3\" conv=fsync status=none" bash "$img" "$dev" "$DD_BS" || die "刷写 rootfs 镜像失败"
    sync
    blockdev --flushbufs "$dev" 2>/dev/null || true
}

post_check_ext4() {
    local dev="$1"

    progress_screen "$(tr_msg checking)" 0

    if [ "$DRY_RUN" = "1" ]; then
        sleep 1
        progress_screen "$(tr_msg checking)" 0
        log "DRY_RUN: skip filesystem check for $dev"
        return 0
    fi

    if command -v e2fsck >/dev/null 2>&1; then
        e2fsck -fy "$dev" || log "WARNING: e2fsck 返回非 0，继续尝试后续流程"
    fi

    if command -v debugfs >/dev/null 2>&1; then
        printf 'set_super_value state 1\nq\n' | debugfs -w "$dev" || true
    fi

    sync
    blockdev --flushbufs "$dev" 2>/dev/null || true
}

show_mount_users() {
    local path="$1"

    log "检查占用 $path 的进程..."

    if command -v fuser >/dev/null 2>&1; then
        fuser -vm "$path" || true
    fi

    if command -v lsof >/dev/null 2>&1; then
        lsof +f -- "$path" || true
    fi
}

umount_bind_or_kill() {
    local path="$1"

    if ! findmnt "$path" >/dev/null 2>&1; then
        return 0
    fi

    log "尝试卸载 $path"
    if umount "$path"; then
        log "卸载 $path 成功"
        return 0
    fi

    log "第一次卸载 $path 失败，打印占用进程"
    show_mount_users "$path"

    if [ "${FACTORY_RESET_BY_SERVICE:-0}" = "1" ]; then
        if command -v fuser >/dev/null 2>&1; then
            log "服务模式：终止占用 $path 的进程"
            fuser -km "$path" 2>/dev/null || true
            sleep 2
        fi

        log "再次尝试卸载 $path"
        if umount "$path"; then
            log "卸载 $path 成功"
            return 0
        fi

        show_mount_users "$path"
        die "卸载 $path 失败，仍有进程占用"
    else
        die "卸载 $path 失败。当前是手动执行模式，不自动杀用户会话；请使用 systemctl start factory-reset.service"
    fi
}

stop_user_and_app_services() {
    log "停止可能占用 /home 和 /opt 的服务..."

    cd /

    systemctl stop display-manager 2>/dev/null || true
    systemctl stop gdm3 2>/dev/null || true
    systemctl stop gdm 2>/dev/null || true

    systemctl stop openclaw.service 2>/dev/null || true
    systemctl stop openclaw-agent.service 2>/dev/null || true
    systemctl stop nxserver.service 2>/dev/null || true
    systemctl stop nomachine.service 2>/dev/null || true

    if [ "${FACTORY_RESET_BY_SERVICE:-0}" = "1" ]; then
        if command -v loginctl >/dev/null 2>&1; then
            loginctl terminate-user ivicoo 2>/dev/null || true
        fi

        if id ivicoo >/dev/null 2>&1; then
            local uid
            uid="$(id -u ivicoo)"
            systemctl stop "user@${uid}.service" 2>/dev/null || true
        fi
    else
        log "当前不是 systemd service 模式，跳过 loginctl terminate-user，避免杀掉当前终端会话"
    fi

    sync
    sleep 2
}

restore_home_opt_factory_impl() {
    FACTORY_HOMEOPT="/data/factory/homeopt.tar.gz"
    FACTORY_HOMEOPT_SHA="/data/factory/homeopt.tar.gz.sha256"

    TS="$(date '+%Y%m%d_%H%M%S')"
    WORKDIR="/data/.factory_homeopt_new_${TS}"
    BACKUPDIR="/data/.factory_homeopt_backup_${TS}"

    [ -f "$FACTORY_HOMEOPT" ] || die "出厂 home/opt 包不存在: $FACTORY_HOMEOPT"

    if [ -f "$FACTORY_HOMEOPT_SHA" ]; then
        (
            cd "$(dirname "$FACTORY_HOMEOPT")"
            sha256sum -c "$(basename "$FACTORY_HOMEOPT").sha256"
        ) || die "home/opt 出厂包 sha256 校验失败"
    fi

    tar -tzf "$FACTORY_HOMEOPT" | while read -r name; do
        case "$name" in
            /*|*../*|../*)
                echo "非法 tar 路径: $name"
                exit 1
                ;;
            home|home/*|opt|opt/*)
                ;;
            *)
                echo "tar 包内存在非 home/opt 内容: $name"
                exit 1
                ;;
        esac
    done || die "home/opt 出厂包内容检查失败"

    rm -rf "$WORKDIR"
    mkdir -p "$WORKDIR"

    tar --numeric-owner -xzpf "$FACTORY_HOMEOPT" -C "$WORKDIR" || die "解压 home/opt 出厂包失败"

    [ -d "$WORKDIR/home" ] || die "出厂包中缺少 home 目录"
    [ -d "$WORKDIR/opt" ] || die "出厂包中缺少 opt 目录"

    sync

    stop_user_and_app_services

    umount_bind_or_kill /opt
    umount_bind_or_kill /home

    rm -rf "$BACKUPDIR"
    mkdir -p "$BACKUPDIR"

    if [ -e /data/home ]; then
        mv /data/home "$BACKUPDIR/home" || die "备份旧 /data/home 失败"
    fi

    if [ -e /data/opt ]; then
        mv /data/opt "$BACKUPDIR/opt" || die "备份旧 /data/opt 失败"
    fi

    mv "$WORKDIR/home" /data/home || {
        [ -d "$BACKUPDIR/home" ] && mv "$BACKUPDIR/home" /data/home
        die "恢复 /data/home 失败"
    }

    mv "$WORKDIR/opt" /data/opt || {
        [ -d "$BACKUPDIR/opt" ] && mv "$BACKUPDIR/opt" /data/opt
        die "恢复 /data/opt 失败"
    }

    rm -rf "$WORKDIR"

    mkdir -p /home /opt

    mount --bind /data/home /home || die "重新 bind /data/home 到 /home 失败"
    mount --bind /data/opt /opt || die "重新 bind /data/opt 到 /opt 失败"

    sync

    rm -rf "$BACKUPDIR"

    sync
}

restore_home_opt_factory() {
    local start_progress="${1:-40}"

    if [ "$DRY_RUN" = "1" ]; then
        run_fake_progress "$start_progress" 95 5 "$(tr_msg restoring_userdata)" fake_task_sleep 2
        log "DRY_RUN: skip restoring /home and /opt from /data/factory/homeopt.tar.gz"
        return 0
    fi

    run_fake_progress "$start_progress" 95 5 "$(tr_msg restoring_userdata)" restore_home_opt_factory_impl || die "恢复 /home 和 /opt 出厂数据失败"
}

prepare_system_restore() {
    prepare_ab_devnodes

    progress_screen "$(tr_msg detecting)" 0
    if [ "$DRY_RUN" = "1" ]; then
        CURRENT_SLOT="${FACTORY_RESET_DRY_CURRENT_SLOT:-a}"
        TARGET_SLOT="${FACTORY_RESET_DRY_TARGET_SLOT:-b}"
    else
        detect_current_slot
    fi

    TARGET_SYSTEM="/dev/disk/by-partlabel/system_${TARGET_SLOT}"

    log "当前 slot: $CURRENT_SLOT"
    log "目标 slot: $TARGET_SLOT"
    log "目标 system 分区: $TARGET_SYSTEM"

    if [ "$DRY_RUN" = "1" ]; then
        return 0
    fi

    [ -b "$TARGET_SYSTEM" ] || die "目标 system 分区不存在: $TARGET_SYSTEM"

    check_not_mounted "$TARGET_SYSTEM"
    check_image_size "$FACTORY_IMAGE" "$TARGET_SYSTEM"

    if [ -f "$FACTORY_IMAGE.sha256" ]; then
        progress_screen "$(tr_msg verifying)" 0
        (
            cd "$(dirname "$FACTORY_IMAGE")"
            sha256sum -c "$(basename "$FACTORY_IMAGE").sha256"
        ) || die "出厂镜像 sha256 校验失败"
    fi
}

restore_system_factory() {
    local start_progress="${1:-0}"
    prepare_system_restore

    flash_rootfs_gz "$FACTORY_IMAGE" "$TARGET_SYSTEM" "$start_progress"
    post_check_ext4 "$TARGET_SYSTEM"
}

restore_openclaw_from_data_template() {
    local template="/data/openclaw-template"
    local target="/home/ivicoo/.openclaw"

    if [ ! -d "$template" ]; then
        log "openclaw-template 不存在，跳过恢复: $template"
        return 0
    fi

    if [ "$DRY_RUN" = "1" ]; then
        log "DRY_RUN: skip restoring $template to $target"
        return 0
    fi

    mkdir -p /home/ivicoo
    rm -rf "$target"
    mkdir -p "$target"
    cp -a "$template"/. "$target"/ || die "恢复 openclaw-template 到 $target 失败"
    chown -R ivicoo:ivicoo "$target" 2>/dev/null || true
    sync
    log "已恢复 $template 到 $target"
}

switch_to_restored_system() {
    progress_screen "$(tr_msg switching)" 0
    prepare_ab_devnodes

    rm -f "/data/ota/state/slot_${TARGET_SLOT}.conf"

    if [ "$DRY_RUN" = "1" ]; then
        sleep 1
        progress_screen "$(tr_msg switching)" 0
        log "DRY_RUN: skip updateEngine --misc=other"
        return 0
    fi

    /usr/bin/updateEngine --misc=other || die "设置下次启动到另一个 slot 失败"
}

# ===================== 主流程 =====================
UI_LANG="$(detect_ui_lang)"

[ "$(id -u)" -eq 0 ] || die "必须以 root 运行"

mkdir -p /data/ota/state /data/ota/state/failed /data/ota/logs

rm -f /data/ota/state/pending.conf
rm -f /data/ota/pending_ota.conf

rm -rf /data/ota/package 2>/dev/null || true
rm -rf /data/ota/work/* 2>/dev/null || true
rm -f /data/ota/rootfs.raw.img 2>/dev/null || true
rm -f /data/ota/*.raw.img 2>/dev/null || true

log "===== 开始 A/B 恢复出厂 ====="
ask_reset_mode

case "$RESET_MODE" in
    rootfs|all)
        if [ "$DRY_RUN" != "1" ]; then
            [ -f "$FACTORY_IMAGE" ] || die "出厂镜像不存在: $FACTORY_IMAGE"
            [ -x "$UPDATE_ENGINE" ] || die "找不到 updateEngine: $UPDATE_ENGINE"
        fi
        ;;
esac

case "$RESET_MODE" in
    rootfs)
        log "执行模式: 恢复系统"
        restore_system_factory 0
        switch_to_restored_system
        ;;
    userdata)
        log "执行模式: 恢复用户数据"
        restore_home_opt_factory 0
        restore_openclaw_from_data_template
        ;;
    all)
        log "执行模式: 恢复所有"
        restore_system_factory 0
        restore_home_opt_factory 95
        restore_openclaw_from_data_template
        switch_to_restored_system
        ;;
    *)
        die "未知恢复模式: $RESET_MODE"
        ;;
esac

finish_reset
