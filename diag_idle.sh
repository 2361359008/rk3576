#!/bin/bash
echo "---uptime---"
uptime
who
date
echo "---logind-conf---"
grep -E "^(IdleAction|IdleActionSec|HandlePowerKey|HandleLidSwitch|HandleSuspendKey)" /etc/systemd/logind.conf 2>/dev/null
echo "---logind-runtime---"
loginctl 2>/dev/null
loginctl show-seat seat0 2>/dev/null | head -20
echo "---sleep-targets-state---"
for t in sleep.target suspend.target hibernate.target hybrid-sleep.target; do
    state=$(systemctl is-enabled "$t" 2>&1)
    masked=$(systemctl is-masked "$t" 2>&1)
    echo "$t enabled=$state masked=$masked"
done
echo "---running-power-services---"
systemctl list-units --type=service --state=running --no-pager | grep -iE "sleep|suspend|hibernate|power|idle|tlp|upower"
echo "---cron---"
crontab -l 2>/dev/null
ls -la /etc/cron.d /etc/cron.hourly /etc/cron.daily /etc/cron.weekly /etc/cron.monthly /var/spool/cron/crontabs 2>/dev/null
echo "---rc-local---"
ls -l /etc/rc.local /etc/init.d/rc.local 2>/dev/null
cat /etc/rc.local 2>/dev/null | head -40
echo "---toybrick-usb---"
ls -l /usr/local/bin/toybrick-usb.sh /etc/systemd/system/toybrick-usb.service /lib/systemd/system/toybrick-usb.service 2>/dev/null
systemctl status toybrick-usb.service 2>/dev/null | head -20
echo "---adbd---"
ps -ef | grep -E "adbd|usb-gadget" | grep -v grep
systemctl status adbd 2>/dev/null | head -20
echo "---usb-autosuspend---"
cat /sys/module/usbcore/parameters/autosuspend 2>/dev/null
echo "---power-events-log---"
journalctl -b --no-pager | grep -iE "suspend|hibernate|poweroff|shutdown|going down|halting|idle action|adbd.*stop|usb.*disconn|power.button" | tail -80
echo "---last-reboot---"
last -x reboot shutdown 2>/dev/null | head -20
