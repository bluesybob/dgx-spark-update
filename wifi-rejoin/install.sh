#!/bin/bash
# Installs wifi-rejoin on this Spark: copies the three files into place and
# enables the timer. Run as root, in one go: sudo bash install.sh
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "run as root: sudo bash $0" >&2; exit 1; }
here=$(cd "$(dirname "$0")" && pwd)
grep -q '^CONN=YOUR_WIFI' "$here/wifi-rejoin.sh" && { echo "set CONN (and check IFACE) at the top of wifi-rejoin.sh first; nothing installed" >&2; exit 1; }

install -m 755 -o root -g root "$here/wifi-rejoin.sh"      /usr/local/sbin/wifi-rejoin.sh
install -m 644 -o root -g root "$here/wifi-rejoin.service" /etc/systemd/system/wifi-rejoin.service
install -m 644 -o root -g root "$here/wifi-rejoin.timer"   /etc/systemd/system/wifi-rejoin.timer

systemctl daemon-reload
systemctl enable --now wifi-rejoin.timer
systemctl --no-pager list-timers wifi-rejoin.timer
echo "wifi-rejoin installed; journal: journalctl -t wifi-rejoin"
