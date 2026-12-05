#!/usr/bin/env bash
set -euo pipefail
[[ $EUID == 0 ]]
systemctl disable --now so-mirror.service
rm -f /etc/systemd/system/so-mirror.service /usr/local/libexec/so-mirror
systemctl daemon-reload
echo "Configuration retained at /etc/so-mirror.conf"
