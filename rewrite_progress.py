from pathlib import Path

p = Path('factory_reset.sh')
s = p.read_text(encoding='utf-8')
start = s.index('restore_home_opt_factory() {')
end = s.index('\nprepare_system_restore() {', start)
new = r'''restore_home_opt_factory_impl() {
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
    local p="$start_progress"
    local elapsed=0

    if [ "$DRY_RUN" = "1" ]; then
        while [ "$p" -lt 95 ]; do
            screen "$(tr_title reset)" "$(progress_msg "$(tr_msg restoring_userdata)" "$elapsed")" "$p"
            sleep 1
            p=$((p + 5))
            elapsed=$((elapsed + 1))
        done
        screen "$(tr_title reset)" "$(progress_msg "$(tr_msg restoring_userdata)" "$elapsed")" 95
        log "DRY_RUN: skip restoring /home and /opt from /data/factory/homeopt.tar.gz"
        return 0
    fi

    run_fake_progress "$start_progress" 95 5 "$(tr_msg restoring_userdata)" restore_home_opt_factory_impl || die "恢复 /home 和 /opt 出厂数据失败"
}
'''
p.write_text(s[:start] + new + s[end:], encoding='utf-8', newline='\n')
