#!/bin/bash
echo "---toybrick-services---"
systemctl list-unit-files --no-pager | grep -i toybrick
ls /usr/bin/toybrick* /usr/local/bin/toybrick* /etc/systemd/system/toybrick*.service /usr/lib/systemd/system/toybrick*.service 2>/dev/null
echo "---reboot-related-grep---"
grep -RIls -e reboot -e poweroff -e shutdown /etc/cron.d /etc/cron.daily /etc/cron.hourly /etc/cron.weekly /etc/systemd/system /etc/init.d /usr/local/bin /usr/lib/systemd/system 2>/dev/null | head -80
echo "---watchdog---"
ls /dev/watchdog* 2>/dev/null
systemctl list-units --type=service --no-pager | grep -i watchdog
grep -E "RuntimeWatchdogSec|RebootWatchdogSec|ShutdownWatchdogSec" /etc/systemd/system.conf 2>/dev/null
echo "---persistent-journal---"
ls -ld /var/log/journal 2>/dev/null
grep -E "^(Storage|MaxRetentionSec)" /etc/systemd/journald.conf 2>/dev/null
echo "---enabled-units---"
systemctl list-unit-files --state=enabled --no-pager | grep -viE "getty|systemd|networkmanager|wpa|alsa|udev|cups|bluetooth|user@|gdm|graphical|sddm|fwupd|console|udisks|polkit|dbus|man-db|cron"
echo "---last-pwr-ev---"
last -x reboot shutdown 2>/dev/null | head -20
