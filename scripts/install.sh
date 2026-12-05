#!/usr/bin/env bash
set -euo pipefail
[[ $EUID == 0 ]] || { echo "root required" >&2; exit 1; }
cd "$(dirname "$0")/.."
for cmd in ip tc python3 systemctl; do command -v "$cmd" >/dev/null; done
[[ -f /etc/so-mirror.conf ]] || { echo "Create /etc/so-mirror.conf first" >&2; exit 1; }
if systemctl is-active --quiet so-mirror; then echo "Stop existing service first" >&2; exit 1; fi
install -D -m 0755 scripts/mirror.sh /usr/local/libexec/so-mirror
install -m 0644 systemd/so-mirror.service /etc/systemd/system/so-mirror.service
systemctl daemon-reload
echo "Installed; start manually after reviewing configuration."
