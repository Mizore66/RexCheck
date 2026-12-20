#!/bin/bash
# RexCheck first boot on a fresh Ubuntu 24.04 Lightsail instance.
#
# OpenTofu passes this file as the instance's user_data (a launch script).
# It runs once, as root, and holds no secrets. It:
#   1. adds a 2 GB swap file (the 2 GB plan needs it for image builds)
#   2. installs Docker Engine and the compose plugin from Docker's apt repo
#   3. clones the repo to /opt/rexcheck
#   4. installs rexcheck.service, which starts the stack on every boot once
#      deploy/lightsail/.env exists
#
# The stack does not start until you copy the .env file onto the box (see
# DEPLOY.md). Output is in /var/log/rexcheck-first-boot.log.
#
# Without OpenTofu, paste this into the Lightsail console's "launch script"
# box after replacing the two template values below by hand.
#
# Note for editors: OpenTofu's templatefile() renders this file, so write
# shell variables as $NAME, never with braces.
set -euxo pipefail
exec > >(tee -a /var/log/rexcheck-first-boot.log) 2>&1

REPO_URL="${repo_url}"
REPO_REF="${repo_ref}"
APP_DIR=/opt/rexcheck

export DEBIAN_FRONTEND=noninteractive

# 1. Swap -----------------------------------------------------------------------
if [ ! -f /swapfile ]; then
  fallocate -l 2G /swapfile
  chmod 600 /swapfile
  mkswap /swapfile
  swapon /swapfile
  echo '/swapfile none swap sw 0 0' >> /etc/fstab
fi
# Use swap as overflow, not as working memory.
echo 'vm.swappiness=10' > /etc/sysctl.d/99-rexcheck.conf
# Redis recommends this so background saves do not fail under memory pressure.
echo 'vm.overcommit_memory=1' >> /etc/sysctl.d/99-rexcheck.conf
sysctl --system

# 2. Docker -----------------------------------------------------------------------
apt-get update
apt-get install -y ca-certificates curl git unattended-upgrades
install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
chmod a+r /etc/apt/keyrings/docker.asc
. /etc/os-release
echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu $VERSION_CODENAME stable" \
  > /etc/apt/sources.list.d/docker.list
apt-get update
apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
systemctl enable --now docker
usermod -aG docker ubuntu

# Cap container logs so they cannot fill the 60 GB disk.
cat > /etc/docker/daemon.json <<'JSON'
{
  "log-driver": "json-file",
  "log-opts": { "max-size": "10m", "max-file": "3" }
}
JSON
systemctl restart docker

# 3. Code -------------------------------------------------------------------------
if [ ! -d "$APP_DIR/.git" ]; then
  git clone --branch "$REPO_REF" "$REPO_URL" "$APP_DIR"
fi
chown -R ubuntu:ubuntu "$APP_DIR"

# 4. Service ----------------------------------------------------------------------
cat > /etc/systemd/system/rexcheck.service <<'UNIT'
[Unit]
Description=RexCheck docker compose stack
Requires=docker.service
After=docker.service network-online.target
Wants=network-online.target
# Secrets are copied by hand; until then there is nothing to start.
ConditionPathExists=/opt/rexcheck/deploy/lightsail/.env

[Service]
Type=oneshot
RemainAfterExit=yes
WorkingDirectory=/opt/rexcheck/deploy/lightsail
ExecStart=/usr/bin/docker compose up -d --build --remove-orphans
ExecStop=/usr/bin/docker compose stop
TimeoutStartSec=1800

[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable rexcheck.service

echo "first boot done; copy deploy/lightsail/.env and run: sudo systemctl start rexcheck"
