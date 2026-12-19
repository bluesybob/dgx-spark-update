#!/usr/bin/env bash
#
# firmware-template.sh: the template for one Spark's lane3 (firmware) update.
#
# The skill copies this to update-records/<date>-<spark>-lane3.sh and fills
# in the lines under "Filled in by the skill" from the owner's go line. The owner
# runs that copy with sudo. Firmware goes through fwupdmgr only, and there is
# no way back from firmware.
#
# While it runs and through the reboot:
#   - NEVER cut the power.
#   - A blank screen through several resets is normal. Wait 30 minutes
#     before calling it stuck.

set -u

# ── Filled in by the skill ──────────────────────────────────────────────
SPARK=@SPARK@          # the hostname of the Spark this copy is for
# One line per approved update: "<Device ID>|<new version>", exactly as the
# preflight listed it. Matched by Device ID, not by name: two devices on each
# Spark are both called "UEFI Device Firmware".
APPROVED=$(cat <<'EOF'
@APPROVED@
EOF
)

[ "$(id -u)" -eq 0 ] || { echo "Run this with sudo."; exit 2; }
[ "$(hostname)" = "$SPARK" ] || { echo "This script is for $SPARK, and this is $(hostname). Nothing changed."; exit 2; }

LOG=/var/log/spark-update-$(date +%Y%m%d-%H%M%S)-lane3.log
trap '' HUP                         # keep going if the terminal drops
exec > >(tee -p -a "$LOG") 2>&1
echo "spark-update lane3 on $SPARK, $(date), log $LOG"

# 1. Fresh firmware metadata.
fwupdmgr refresh --force || { echo "=== REFUSED: fwupdmgr refresh failed. Nothing changed. ==="; exit 1; }

# 2. What is on offer, as "<Device ID>|<version>" lines, compared with the go line.
#    The names are printed beside them for reading only.
OFFER=$(fwupdmgr get-updates --json --no-unreported-check 2>/dev/null | python3 -c '
import json, sys
d = json.load(sys.stdin)
for dev in d.get("Devices", []):
    for r in dev.get("Releases", [])[:1]:
        print(dev.get("DeviceId", "?") + "|" + r.get("Version", "?") + "|" + dev.get("Name", "?"))
' | sort)
echo "On offer (Device ID|version|name):"; echo "$OFFER" | sed 's/^/  /'
NAMES=$OFFER
OFFER=$(echo "$OFFER" | cut -d'|' -f1,2)
echo "Approved:"; echo "$APPROVED" | sort | sed 's/^/  /'
if [ "$OFFER" != "$(echo "$APPROVED" | sort)" ]; then
  echo "=== REFUSED: what fwupdmgr offers differs from the go line. Nothing changed. ==="; exit 1
fi
echo "$NAMES" | cut -d"|" -f2,3 | grep -q 590 && { echo "=== REFUSED: 590 appears. Nothing changed. ==="; exit 1; }

# 3. Install. fwupdmgr stages capsule updates for the next boot.
echo; echo "Installing. Do not cut the power from here on."
# One device at a time, by Device ID, so only the approved devices are touched.
for id in $(echo "$APPROVED" | cut -d'|' -f1); do
  echo "updating $(echo "$NAMES" | grep "^$id|" | cut -d'|' -f3) ($id)"
  fwupdmgr update --assume-yes --no-reboot-check "$id" || { echo "=== fwupdmgr update failed on $id. No reboot. Tell Claude. ==="; exit 1; }
done

# 4. Reboot to apply. Blank screen through several resets is normal: wait 30 minutes.
echo; echo "Rebooting in 10 seconds to apply the firmware. Never cut the power."
echo "A blank screen through several resets is normal. Wait 30 minutes before calling it stuck. Then tell Claude: done"
sleep 10
systemctl reboot
