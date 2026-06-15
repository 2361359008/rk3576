#!/bin/bash
echo "===home==="
ls -la /home/user 2>&1 | head -30
echo "===dot-openclaw==="
ls -la /home/user/.openclaw 2>&1 | head -40
echo "===symlinks==="
readlink -f /home/user/.openclaw/persistent-data 2>&1
echo "===linger==="
ls -l /var/lib/systemd/linger/ 2>&1
echo "===gateway-unit==="
ls -l /home/user/.config/systemd/user/openclaw-gateway.service 2>&1
echo "===runuser-status==="
runuser -u user -- env HOME=/home/user XDG_RUNTIME_DIR=/run/user/1000 PATH=/opt/node-v24.15.0-linux-arm64/bin:/usr/local/bin:/usr/bin:/bin systemctl --user is-active openclaw-gateway.service 2>&1
echo "===listen==="
ss -ltnp 2>/dev/null | grep 18789 || echo NO_18789_LISTEN
echo "===openclaw-version==="
openclaw --version 2>&1
echo "===node-version==="
node -v 2>&1
echo "===scripts==="
ls -l /usr/local/bin/factory_reset.sh /usr/local/bin/factory_reset_monitor.sh /usr/local/bin/openclaw_factory_init.sh /usr/local/bin/rebuild_openclaw_base.sh 2>&1
