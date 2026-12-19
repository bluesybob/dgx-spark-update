#!/bin/bash
# Removes wifi-rejoin from this Spark: disables the timer and removes exactly the
# three installed files (and the counter it keeps in /run). Run as root, in
# one go: sudo bash uninstall.sh
set -uo pipefail
[ "$(id -u)" = 0 ] || { echo "run as root: sudo bash $0" >&2; exit 1; }

systemctl disable --now wifi-rejoin.timer
systemctl stop wifi-rejoin.service 2>/dev/null
rm -f /usr/local/sbin/wifi-rejoin.sh \
      /etc/systemd/system/wifi-rejoin.service \
      /etc/systemd/system/wifi-rejoin.timer \
      /run/wifi-rejoin.count
systemctl daemon-reload
echo "wifi-rejoin removed"
