#!/usr/bin/env bash
#
# menu-visible.sh: make the start-up (GRUB) menu show for 10 seconds, so a
# spare kernel can be picked at boot. The owner's hand step before any lane2
# run, on each Spark. Run with sudo. Claude never does.
#
# Today both Sparks hide the menu with a wait of 0 seconds, set in
# /etc/default/grub.d/ (menu.cfg and no-grubmenu.cfg). Those files are left
# as they are. This script adds one file whose name sorts last, so its
# settings win, and then rebuilds the menu with update-grub.
#
# To undo: sudo rm /etc/default/grub.d/zz-spark-update-menu.cfg && sudo update-grub

set -u
[ "$(id -u)" -eq 0 ] || { echo "Run this with sudo."; exit 2; }

F=/etc/default/grub.d/zz-spark-update-menu.cfg
cat > "$F" <<'EOF'
# Added by the spark-update skill (menu-visible.sh): show the start-up menu
# for 10 seconds so a spare kernel can be picked. Remove this file and run
# update-grub to hide it again.
GRUB_TIMEOUT_STYLE=menu
GRUB_TIMEOUT=10
GRUB_RECORDFAIL_TIMEOUT=10
EOF
echo "wrote $F"

update-grub || { echo "=== update-grub failed. Tell Claude. ==="; exit 1; }

# Show what wins now, the same way the preflight reads it.
( . /etc/default/grub; for f in /etc/default/grub.d/*.cfg; do . "$f"; done
  echo "now: GRUB_TIMEOUT_STYLE=$GRUB_TIMEOUT_STYLE GRUB_TIMEOUT=$GRUB_TIMEOUT GRUB_RECORDFAIL_TIMEOUT=$GRUB_RECORDFAIL_TIMEOUT" )
echo "Kernels the menu offers:"
grep -E "^\s*(menuentry|submenu) " /boot/grub/grub.cfg | sed "s/'\([^']*\)'.*/\1/; s/^\s*/  /"
echo "Done. Tell Claude: done"
