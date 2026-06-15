#!/bin/sh
set -eu

SCRIPT=/usr/local/bin/factory_reset.sh
UI_CHOICE=/run/factory_reset_ui.choice
UI_REQUEST=/run/factory_reset_ui.request
UI_STATUS=/run/factory_reset_ui.status
LOG_DIR=/tmp/factory_reset_mode_logs
PENDING=/data/factory_reset_pending
PENDING_BAK=/tmp/factory_reset_pending.dryrun.bak

mkdir -p "$LOG_DIR"

if [ -f "$PENDING" ]; then
    cp -a "$PENDING" "$PENDING_BAK"
fi

cleanup() {
    rm -f "$PENDING"
    if [ -f "$PENDING_BAK" ]; then
        cp -a "$PENDING_BAK" "$PENDING"
        rm -f "$PENDING_BAK"
    fi
}
trap cleanup EXIT INT TERM

run_mode() {
    mode="$1"
    log="$LOG_DIR/${mode}.log"
    status_log="$LOG_DIR/${mode}.status.log"

    rm -f "$UI_CHOICE" "$UI_REQUEST" "$UI_STATUS" "$log" "$status_log"
    printf '%s\n' "$mode" > "$UI_CHOICE"

    FACTORY_RESET_DRY_RUN=1 "$SCRIPT" > "$log" 2>&1 &
    pid=$!

    last=""
    while kill -0 "$pid" 2>/dev/null; do
        if [ -f "$UI_STATUS" ]; then
            cur="$(tr '\n' '|' < "$UI_STATUS")"
            if [ "$cur" != "$last" ]; then
                printf '%s\n' "$cur" >> "$status_log"
                last="$cur"
            fi
        fi
        sleep 0.2
    done

    wait "$pid"

    if [ -f "$UI_STATUS" ]; then
        cur="$(tr '\n' '|' < "$UI_STATUS")"
        if [ "$cur" != "$last" ]; then
            printf '%s\n' "$cur" >> "$status_log"
        fi
    fi

    echo "===== MODE: $mode ====="
    echo "--- log tail ---"
    tail -30 "$log" || true
    echo "--- status transitions ---"
    cat "$status_log" || true
    if [ -f "$PENDING" ]; then
        echo "--- pending marker ---"
        cat "$PENDING"
    else
        echo "--- pending marker ---"
        echo "none"
    fi
    echo
}

run_mode rootfs
run_mode userdata
run_mode all
