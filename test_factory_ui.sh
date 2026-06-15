#!/bin/sh
set -eu

UI_STATUS=/run/factory_reset_ui.status
UI_REQUEST=/run/factory_reset_ui.request
UI_CHOICE=/run/factory_reset_ui.choice
UI_LOG=/run/factory_reset_qt_choice_test.log
UI_BIN=/usr/local/bin/factory_reset_qt_display
KMS_CONFIG=/run/factory_reset_qt_kms.json
ui_pid=""

cleanup() {
    rm -f "$UI_REQUEST"
    if [ -n "$ui_pid" ]; then
        kill "$ui_pid" 2>/dev/null || true
    fi
    systemctl start gdm3 2>/dev/null || systemctl start display-manager 2>/dev/null || true
}
trap cleanup EXIT INT TERM

[ -x "$UI_BIN" ] || { echo "missing $UI_BIN"; exit 1; }
[ -e /dev/dri/card0 ] || { echo "missing /dev/dri/card0"; exit 1; }
[ -f "$KMS_CONFIG" ] || { echo "missing $KMS_CONFIG"; exit 1; }

mkdir -p /run
rm -f "$UI_CHOICE" "$UI_REQUEST" "$UI_LOG"
printf '请选择一键恢复方式\n请选择一键恢复方式，30 秒后默认重置系统\n0\nzh_CN\n' > "$UI_STATUS"

systemctl stop gdm3 2>/dev/null || systemctl stop display-manager 2>/dev/null || true
sleep 2

QT_QPA_PLATFORM=eglfs \
QT_QPA_EGLFS_INTEGRATION=eglfs_kms \
QT_QPA_EGLFS_KMS_CONFIG="$KMS_CONFIG" \
FACTORY_RESET_UI_REQUEST="$UI_REQUEST" \
FACTORY_RESET_UI_CHOICE="$UI_CHOICE" \
FACTORY_RESET_UI_TIMEOUT=30 \
"$UI_BIN" '一键恢复设置' '请选择一键恢复方式' 0 0 "$UI_STATUS" >"$UI_LOG" 2>&1 &
ui_pid=$!

sleep 1
if ! kill -0 "$ui_pid" 2>/dev/null; then
    echo 'UI exited immediately:'
    cat "$UI_LOG" 2>/dev/null || true
    exit 1
fi

echo select_mode > "$UI_REQUEST"
echo 'UI started. Please select on HDMI screen within 30 seconds.'

left=30
while [ "$left" -gt 0 ]; do
    if [ -f "$UI_CHOICE" ]; then
        choice="$(cat "$UI_CHOICE")"
        echo "choice=$choice"
        exit 0
    fi
    sleep 1
    left=$((left - 1))
    printf 'waiting... %ss left\n' "$left"
done

echo 'timeout: no choice file written'
echo 'Qt log:'
cat "$UI_LOG" 2>/dev/null || true
exit 2
