#!/bin/bash
# wifi-rejoin: brings a Spark's Wi-Fi back when NetworkManager does not.
# Run once a minute as root by wifi-rejoin.timer. Installed as
# /usr/local/sbin/wifi-rejoin.sh by install.sh.
#
#   connected               -> reset the counter, exit
#   not connected 2+ checks -> nmcli --wait 60 connection up <CONN>, every check
#   not connected 5 checks  -> once: restart wpa_supplicant, then the same connection up
#
# Every action writes one line to the journal under the tag wifi-rejoin.
# It never reloads the Wi-Fi driver, reboots, restarts NetworkManager, or
# changes a NetworkManager or power-save setting.

# Set these two before installing (install.sh refuses until CONN is set).
IFACE=wlP9s9          # the Wi-Fi interface (`nmcli device`); wlP9s9 on the boxes this ran on
CONN=YOUR_WIFI        # the NetworkManager connection name (`nmcli connection show`)
COUNT_FILE=${WIFI_REJOIN_COUNT_FILE:-/run/wifi-rejoin.count}

say() { logger -t wifi-rejoin -- "$*"; }

# NetworkManager's device state number: 100 is connected, 20 unavailable.
state() { nmcli -g GENERAL.STATE device show "$IFACE" 2>/dev/null | cut -d' ' -f1; }
connected() { [ "$(state)" = 100 ]; }

# One connection up, then whether the Wi-Fi is connected.
up() {
    nmcli --wait 60 connection up "$CONN" >/dev/null 2>&1
    connected
}

count=$(cat "$COUNT_FILE" 2>/dev/null)
case $count in ''|*[!0-9]*) count=0 ;; esac

if connected; then
    [ "$count" -gt 0 ] && say "$IFACE connected again after $count checks without Wi-Fi"
    rm -f "$COUNT_FILE"
    exit 0
fi

count=$((count + 1))

if [ "$count" -eq 5 ]; then
    systemctl restart wpa_supplicant
    say "$IFACE not connected for 5 checks: restarted wpa_supplicant (exit $?)"
    # Give the device up to 20 s to leave "unavailable" before asking for the connection.
    for _ in $(seq 20); do
        s=$(state)
        [ -n "$s" ] && [ "$s" -gt 20 ] && break
        sleep 1
    done
fi

if [ "$count" -ge 2 ]; then
    if up; then
        say "$IFACE not connected for $count checks: nmcli connection up $CONN: connected"
        rm -f "$COUNT_FILE"
        exit 0
    fi
    say "$IFACE not connected for $count checks: nmcli connection up $CONN: still not connected (state $(state))"
fi

echo "$count" > "$COUNT_FILE"
exit 0
