#!/bin/bash
echo "===date==="
date
echo "===uptime==="
uptime
echo "===df==="
df -h / /data
echo "===os-release==="
head -3 /etc/os-release
echo "===data-ls==="
ls -la /data
echo "===bin-presence==="
which openclaw node htop 2>&1
echo "===users==="
getent passwd user bearkey 1000 2>&1
echo "===toybrick-services==="
systemctl list-unit-files --no-pager | grep -i toybrick
echo "===openclaw-services==="
systemctl list-unit-files --no-pager | grep -iE 'openclaw|factory'
