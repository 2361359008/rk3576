#!/bin/bash
mkdir -p /tmp/pwr
date > /tmp/pwr/date.txt
uptime > /tmp/pwr/uptime.txt
who > /tmp/pwr/who.txt 2>&1
last -x reboot shutdown > /tmp/pwr/last.txt 2>&1
journalctl --list-boots --no-pager > /tmp/pwr/boots.txt 2>&1
journalctl -b --no-pager > /tmp/pwr/journal_current.txt 2>&1
journalctl -k --no-pager > /tmp/pwr/journal_kernel.txt 2>&1
dmesg > /tmp/pwr/dmesg.txt 2>&1
systemctl list-timers --all --no-pager > /tmp/pwr/timers.txt 2>&1
systemctl list-unit-files --no-pager | grep -iE "power|sleep|suspend|hibernate|toybrick|watchdog|idle|tlp|upower|gnome-power" > /tmp/pwr/units_power.txt 2>&1
ps -ef > /tmp/pwr/ps.txt 2>&1
cat /proc/cmdline > /tmp/pwr/cmdline.txt 2>&1
cat /proc/uptime > /tmp/pwr/proc_uptime.txt 2>&1
ls /sys/firmware 2>/dev/null > /tmp/pwr/firmware.txt
for f in /sys/power/state /sys/power/disk /sys/power/wakeup_count /sys/module/usbcore/parameters/autosuspend; do
    [ -e "$f" ] && echo "==> $f" && cat "$f" 2>/dev/null
done > /tmp/pwr/power_sysfs.txt 2>&1
grep -iE "reset|reboot|panic|oops|wdt|watchdog|temperature|thermal|cooling|under-?volt|brownout|over-?heat|throttl|emerg|critical|killed|oom-kill|oom_reaper|signal" /tmp/pwr/journal_kernel.txt | head -200 > /tmp/pwr/kernel_redflags.txt
grep -iE "reset|reboot|panic|oops|wdt|watchdog|temperature|thermal|cooling|under-?volt|brownout|over-?heat|throttl|emerg|critical|killed|oom-kill|oom_reaper|signal" /tmp/pwr/dmesg.txt | head -200 > /tmp/pwr/dmesg_redflags.txt
grep -iE "shutdown|poweroff|halt|reboot|going down|idle action|power button|key.*power|key.*135|key.*116" /tmp/pwr/journal_current.txt | head -200 > /tmp/pwr/journal_pwr.txt
ls -l /tmp/pwr
echo "[snapshot_power] DONE"
