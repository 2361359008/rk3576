#!/bin/bash
set -e
echo "[persist-journal] before:"
ls -ld /var/log/journal 2>/dev/null || echo NO_PERSISTENT_JOURNAL
mkdir -p /var/log/journal
systemd-tmpfiles --create --prefix /var/log/journal
systemctl restart systemd-journald
sleep 2
echo "[persist-journal] after:"
ls -ld /var/log/journal
ls -l /var/log/journal | head -10
journalctl --list-boots --no-pager | tail -5
echo "[persist-journal] done"
