#!/bin/bash
set -euo pipefail

USER_OLD="bearkey"
USER_NEW="user"
NODE_VERSION="v24.15.0"
NODE_DIR="/opt/node-${NODE_VERSION}-linux-arm64"
NODE_URL="https://nodejs.org/dist/${NODE_VERSION}/node-${NODE_VERSION}-linux-arm64.tar.xz"
PERSIST_DIR="/data/openclaw-persist"
TEMPLATE_DIR="/data/openclaw-template"
FACTORY_TEMPLATE_DIR="/data/openclaw-template.factory"

log() {
    echo "[rebuild] $(date '+%H:%M:%S') $*"
}

die() {
    log "FATAL: $*"
    exit 1
}

[ "$(id -u)" -eq 0 ] || die "must run as root"
[ -d /data ] || die "/data is not mounted"

log "Stopping graphical/user sessions before user rename"
systemctl stop display-manager 2>/dev/null || true
systemctl stop gdm3 2>/dev/null || true
systemctl stop "user@1000.service" 2>/dev/null || true
pkill -KILL -u "$USER_OLD" 2>/dev/null || true
sleep 2

if getent passwd "$USER_OLD" >/dev/null && ! getent passwd "$USER_NEW" >/dev/null; then
    log "Renaming user $USER_OLD -> $USER_NEW"
    usermod -l "$USER_NEW" "$USER_OLD"
    groupmod -n "$USER_NEW" "$USER_OLD" 2>/dev/null || true
    usermod -d "/home/$USER_NEW" -m "$USER_NEW"
elif getent passwd "$USER_NEW" >/dev/null; then
    log "User $USER_NEW already exists"
else
    die "Neither $USER_OLD nor $USER_NEW exists"
fi

log "Ensuring user identity and home ownership"
usermod -u 1000 "$USER_NEW" 2>/dev/null || true
groupmod -g 1000 "$USER_NEW" 2>/dev/null || true
chown -R "$USER_NEW:$USER_NEW" "/home/$USER_NEW"

log "Installing base packages"
export DEBIAN_FRONTEND=noninteractive
printf 'nameserver 223.5.5.5\nnameserver 8.8.8.8\n' > /etc/resolv.conf
apt-get update
apt-get install -y --no-install-recommends ca-certificates wget git evtest busybox-static xz-utils gzip tar e2fsprogs

log "Installing Node ${NODE_VERSION}"
rm -rf "$NODE_DIR"
wget -O /tmp/node.tar.xz "$NODE_URL"
tar -C /opt -xf /tmp/node.tar.xz
rm -f /tmp/node.tar.xz
ln -sf "$NODE_DIR/bin/node" /usr/local/bin/node
ln -sf "$NODE_DIR/bin/npm" /usr/local/bin/npm
ln -sf "$NODE_DIR/bin/npx" /usr/local/bin/npx
ln -sf "$NODE_DIR/bin/corepack" /usr/local/bin/corepack
ln -sf "$NODE_DIR/bin/node" /usr/bin/node
ln -sf "$NODE_DIR/bin/npm" /usr/bin/npm
ln -sf "$NODE_DIR/bin/npx" /usr/bin/npx
ln -sf "$NODE_DIR/bin/corepack" /usr/bin/corepack

log "Installing OpenClaw globally"
export PATH="$NODE_DIR/bin:/usr/local/bin:$PATH"
npm config set fund false
npm config set audit false
npm install -g openclaw
ln -sf "$NODE_DIR/bin/openclaw" /usr/local/bin/openclaw

log "Preparing OpenClaw runtime state"
runuser -u "$USER_NEW" -- env HOME="/home/$USER_NEW" PATH="$NODE_DIR/bin:/usr/local/bin:/usr/bin:/bin" openclaw --version
runuser -u "$USER_NEW" -- env HOME="/home/$USER_NEW" PATH="$NODE_DIR/bin:/usr/local/bin:/usr/bin:/bin" openclaw onboard --mode local --non-interactive --accept-risk --auth-choice skip --workspace "/home/$USER_NEW/.openclaw/workspace" --skip-daemon --skip-channels --skip-search --skip-skills --skip-ui --skip-health
runuser -u "$USER_NEW" -- env HOME="/home/$USER_NEW" PATH="$NODE_DIR/bin:/usr/local/bin:/usr/bin:/bin" openclaw config validate
mkdir -p "$PERSIST_DIR"
chown "$USER_NEW:$USER_NEW" "$PERSIST_DIR"
chmod 700 "$PERSIST_DIR"
if [ -d "/home/$USER_NEW/.openclaw" ]; then
    rm -rf "/home/$USER_NEW/.openclaw/persistent-data"
    ln -s "$PERSIST_DIR" "/home/$USER_NEW/.openclaw/persistent-data"
    chown -h "$USER_NEW:$USER_NEW" "/home/$USER_NEW/.openclaw/persistent-data"
fi

log "Creating OpenClaw templates"
rm -rf "$TEMPLATE_DIR" "$FACTORY_TEMPLATE_DIR"
cp -a "/home/$USER_NEW/.openclaw" "$TEMPLATE_DIR"
rm -rf "$TEMPLATE_DIR/persistent-data"
chown -R "$USER_NEW:$USER_NEW" "$TEMPLATE_DIR"
cp -a "$TEMPLATE_DIR" "$FACTORY_TEMPLATE_DIR"
chown -R root:root "$FACTORY_TEMPLATE_DIR"

log "Installing Gateway user service and enabling linger"
loginctl enable-linger "$USER_NEW" || true
mkdir -p /var/lib/systemd/linger
touch "/var/lib/systemd/linger/$USER_NEW"
chmod 644 "/var/lib/systemd/linger/$USER_NEW"
systemctl start "user@1000.service" || true
sleep 5
runuser -u "$USER_NEW" -- env HOME="/home/$USER_NEW" XDG_RUNTIME_DIR=/run/user/1000 PATH="$NODE_DIR/bin:/usr/local/bin:/usr/bin:/bin" openclaw gateway install || true
runuser -u "$USER_NEW" -- env HOME="/home/$USER_NEW" XDG_RUNTIME_DIR=/run/user/1000 PATH="$NODE_DIR/bin:/usr/local/bin:/usr/bin:/bin" systemctl --user daemon-reload || true
runuser -u "$USER_NEW" -- env HOME="/home/$USER_NEW" XDG_RUNTIME_DIR=/run/user/1000 PATH="$NODE_DIR/bin:/usr/local/bin:/usr/bin:/bin" systemctl --user enable openclaw-gateway.service || true
runuser -u "$USER_NEW" -- env HOME="/home/$USER_NEW" XDG_RUNTIME_DIR=/run/user/1000 PATH="$NODE_DIR/bin:/usr/local/bin:/usr/bin:/bin" systemctl --user restart openclaw-gateway.service || true

log "Base OpenClaw rebuild complete"
node -v
npm -v
runuser -u "$USER_NEW" -- env HOME="/home/$USER_NEW" PATH="$NODE_DIR/bin:/usr/local/bin:/usr/bin:/bin" openclaw --version
loginctl show-user "$USER_NEW" -p Linger -p State -p RuntimePath || true
