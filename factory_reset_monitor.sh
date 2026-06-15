#!/bin/bash
###############################################################################
# factory_reset_monitor.sh — 监听 GPIO 按键长按，触发恢复出厂
# 部署方式：作为 systemd 服务运行
###############################################################################

# ===================== 配置 =====================
GPIO_KEY_EVENT="/dev/input/by-path/platform-adc-keys-event"  # gpio-keys 对应的 input 设备，需根据实际调整
KEY_CODE=115                       # KEY_RESTART=0x198 (408)，根据 DTS 中定义修改
LONG_PRESS_SEC=5                     # 长按秒数阈值
RESET_SCRIPT="/usr/local/bin/factory_reset.sh"
LED_GPIO=""                          # 可选：状态 LED GPIO 编号
# =================================================

log() {
    echo "[monitor] $(date '+%H:%M:%S') $*"
    logger -t factory_reset_monitor "$*"
}

screen() {
    local title="$1"
    local line1="${2:-}"
    local line2="${3:-}"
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
            [ -n "$line2" ] && printf '  %s\n\n' "$line2"
            printf '  Time: %s\n' "$(date '+%Y-%m-%d %H:%M:%S')"
        } > "$tty" 2>/dev/null || true
    done
}

# 方案 A：使用 evtest + input 事件（推荐）
# 需要安装 evtest 或使用 busybox 的 input 事件读取
monitor_input_event() {
    log "监听 $GPIO_KEY_EVENT 按键事件 (长按 ${LONG_PRESS_SEC}s 触发恢复出厂)"

    PRESS_TIME=0

    evtest "$GPIO_KEY_EVENT" 2>/dev/null | while read line; do
        # 按键按下
        if echo "$line" | grep -q "type 1.*code ${KEY_CODE}.*value 1"; then
            PRESS_TIME=$(date +%s)
            log "检测到按键按下"
        fi

        # 按键释放
        if echo "$line" | grep -q "type 1.*code ${KEY_CODE}.*value 0"; then
            if [ "$PRESS_TIME" -gt 0 ]; then
                RELEASE_TIME=$(date +%s)
                DURATION=$((RELEASE_TIME - PRESS_TIME))
                log "按键释放，持续 ${DURATION}s"
                if [ "$DURATION" -ge "$LONG_PRESS_SEC" ]; then
                    log "长按 >= ${LONG_PRESS_SEC}s 确认！触发恢复出厂！"
                    screen "FACTORY RESET" "Recovery key long press detected." "Factory reset is starting. Do not power off."
                    exec "$RESET_SCRIPT"
                fi
            fi
            PRESS_TIME=0
        fi
    done
}

# 方案 B：使用 GPIO sysfs 轮询（不需要额外工具）
GPIO_PIN="${1:-100}"   # 默认 GPIO 编号，按实际修改
POLL_INTERVAL="0.2"    # 轮询间隔（秒）

monitor_gpio_poll() {
    # 导出 GPIO（如果尚未导出）
    if [ ! -d "/sys/class/gpio/gpio${GPIO_PIN}" ]; then
        echo "$GPIO_PIN" > /sys/class/gpio/export 2>/dev/null
        sleep 0.1
    fi
    echo "in" > "/sys/class/gpio/gpio${GPIO_PIN}/direction"

    log "轮询 GPIO${GPIO_PIN} (长按 ${LONG_PRESS_SEC}s 触发恢复出厂)"

    PRESS_START=0
    while true; do
        VAL=$(cat "/sys/class/gpio/gpio${GPIO_PIN}/value")

        if [ "$VAL" = "0" ]; then  # 按键按下（低有效）
            if [ "$PRESS_START" -eq 0 ]; then
                PRESS_START=$(date +%s)
                log "检测到按键按下"
            else
                NOW=$(date +%s)
                HELD=$((NOW - PRESS_START))
                if [ "$HELD" -ge "$LONG_PRESS_SEC" ]; then
                    log "长按 >= ${LONG_PRESS_SEC}s 确认！触发恢复出厂！"
                    screen "FACTORY RESET" "Recovery key long press detected." "Factory reset is starting. Do not power off."
                    exec "$RESET_SCRIPT"
                fi
            fi
        else
            if [ "$PRESS_START" -gt 0 ]; then
                log "按键释放（未达到 ${LONG_PRESS_SEC}s）"
            fi
            PRESS_START=0
        fi

        sleep "$POLL_INTERVAL"
    done
}

# 选择监听方式
WAITED=0
while [ ! -e "$GPIO_KEY_EVENT" ] && [ "$WAITED" -lt 60 ]; do
    log "等待 $GPIO_KEY_EVENT 出现..."
    sleep 1
    WAITED=$((WAITED + 1))
done

if [ -e "$GPIO_KEY_EVENT" ]; then
    monitor_input_event
else
    log "未找到 $GPIO_KEY_EVENT，回退到 GPIO sysfs 轮询方式"
    monitor_gpio_poll
fi
