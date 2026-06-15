#!/bin/bash
set -euo pipefail
stamp="$(date +%s)"
files=(
  /etc/subuid
  /etc/subgid
  /etc/passwd-
  /etc/group-
  /etc/shadow-
  /etc/gshadow-
  /etc/gdm3/custom.conf
)

for f in "${files[@]}"; do
  [ -e "$f" ] || continue
  cp -a "$f" "$f.bak-clean-${stamp}"
  sed -i \
    -e 's/^bearkey:/ivicoo:/g' \
    -e 's#:/home/user:#:/home/ivicoo:#g' \
    -e 's#/home/user#/home/ivicoo#g' \
    -e 's#/home/bearkey#/home/ivicoo#g' \
    -e 's#AutomaticLogin = bearkey#AutomaticLogin = ivicoo#g' \
    -e 's#AutomaticLogin=bearkey#AutomaticLogin=ivicoo#g' \
    "$f"
done

echo '=== target files after clean ==='
grep -n 'bearkey\|/home/user\|/home/bearkey\|AutomaticLogin' \
  /etc/subuid /etc/subgid /etc/passwd- /etc/group- /etc/shadow- /etc/gshadow- /etc/gdm3/custom.conf \
  2>/dev/null || true
