#!/bin/bash
echo "===artifacts==="
ls -lh /data/factory/rootfs.img.gz /data/factory/rootfs.img.gz.sha256 2>&1
echo "---verify-sha---"
( cd /data/factory && sha256sum -c rootfs.img.gz.sha256 ) 2>&1

echo "===scripts==="
ls -l /usr/local/bin/factory_reset.sh /usr/local/bin/factory_reset_monitor.sh /usr/local/bin/openclaw_factory_init.sh 2>&1

echo "===units==="
systemctl is-enabled factory-reset-monitor.service openclaw-factory-init.service 2>&1
systemctl is-active factory-reset-monitor.service 2>&1

echo "===monitor-script-config==="
grep -E '^(LONG_PRESS_SEC|EVENT_DEV|EVENT_NAME|KEYCODE)' /usr/local/bin/factory_reset_monitor.sh 2>&1 | head -10
echo "---input devices---"
ls -l /dev/input/by-path/ 2>&1
echo "---adc-keys probe---"
[ -e /dev/input/by-path/platform-adc-keys-event ] && echo OK_ADC_KEYS_EVENT_PRESENT || echo MISSING_ADC_KEYS_EVENT

echo "===monitor-running==="
ps -eo pid,cmd 2>&1 | grep -E "factory_reset_monitor|factory-reset-monitor" | grep -v grep

echo "===monitor-log==="
journalctl -u factory-reset-monitor.service --no-pager -n 30 2>&1

echo "===template==="
ls -la /data/openclaw-template 2>&1 | head -15
echo "---factory-fallback---"
ls -la /data/openclaw-template.factory 2>&1 | head -15

echo "===persist==="
ls -la /data/openclaw-persist 2>&1
readlink -f /home/user/.openclaw/persistent-data 2>&1

echo "===marker==="
ls /data/.factory_reset_pending 2>/dev/null && echo MARKER_PRESENT || echo NO_MARKER

echo "===init-service-last-boot-log==="
journalctl -u openclaw-factory-init.service -b 0 --no-pager 2>&1 | tail -30
