#!/bin/bash
set -e
systemctl stop gdm3 2>/dev/null || systemctl stop gdm 2>/dev/null || true
sleep 2
mkdir -p /run
printf 'ONE-CLICK RESTORE\nDry-run: preparing recovery...\n10\n' > /run/factory_reset_ui.status
QT_QPA_PLATFORM=eglfs QT_QPA_EGLFS_INTEGRATION=eglfs_kms QT_QPA_EGLFS_KMS_CONFIG=/tmp/qt-eglfs-kms.json \
  /usr/local/bin/factory_reset_qt_display ONE_CLICK_RESTORE STARTING 10 0 /run/factory_reset_ui.status >/tmp/qt-status-test.log 2>&1 &
pid=$!
sleep 4
printf 'ONE-CLICK RESTORE\nDry-run: preparing rootfs partition...\n45\n' > /run/factory_reset_ui.status
sleep 4
printf 'ONE-CLICK RESTORE\nDry-run: flashing rootfs image... Elapsed 0s.\n70\n' > /run/factory_reset_ui.status
sleep 4
printf 'ONE-CLICK RESTORE COMPLETE\nDry-run completed. Rebooting would happen now.\n100\n' > /run/factory_reset_ui.status
sleep 6
kill "$pid" 2>/dev/null || true
wait "$pid" 2>/dev/null || true
systemctl start gdm3 2>/dev/null || systemctl start gdm 2>/dev/null || true
echo DONE
cat /tmp/qt-status-test.log | tail -80
