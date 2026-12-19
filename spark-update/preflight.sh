#!/usr/bin/env bash
#
# preflight.sh: read-only readings of one Spark, printed as a Markdown record.
#
# It runs ON the Spark (run-preflight.sh pipes it there over ssh). It uses no
# sudo, installs nothing, refreshes nothing and stops nothing. The upgrade is
# only simulated (apt-get -s), which a normal user may do.
#
# One argument: the lane the list is for (lane1, lane2 or lane3). The list of
# what is on offer is always complete; the lane is only written on the page.

LANE=${1:-lane2}
CABLE_IF=enp1s0f0np0          # the cable port both Sparks use today
SECOND_IF=enP2p1s0f0np0       # the second fabric port (linked, no address)

# Each section starts with a heading; command output goes in a code block so
# it pastes cleanly into chat.
h()   { echo; echo "## $*"; echo; }
run() { echo '```'; "$@" 2>&1; echo '```'; }
sh_() { echo '```'; bash -c "$1" 2>&1; echo '```'; }

echo "# $(hostname) preflight, $(date '+%Y-%m-%d %H:%M %Z'), for $LANE"
echo
echo "Read-only. Nothing was installed, refreshed, stopped or restarted."

# ── What runs now ───────────────────────────────────────────────────────
h "Kernel, GPU driver, DGX OS"
sh_ 'echo "kernel: $(uname -r)"
     echo "driver: $(cat /proc/driver/nvidia/version 2>/dev/null | head -1)"
     nvidia-smi --query-gpu=name,driver_version --format=csv,noheader
     lsb_release -ds
     grep -E "DGX_(SWBUILD_VERSION|SWBUILD_DATE|OTA_VERSION|OTA_DATE|PLATFORM)" /etc/dgx-release'

# ── Firmware, as fwupd sees it (no refresh: that would need root) ────────
h "Firmware, every device fwupdmgr shows"
sh_ 'fwupdmgr get-devices --no-unreported-check 2>&1 | grep -E "^[^ ]|Device ID|Current version|Vendor|Update State|Problems|Flags" | grep -v "^$"'

h "Firmware updates fwupdmgr offers (from its last metadata download)"
sh_ 'fwupdmgr get-remotes 2>&1 | grep -E "Title|Enabled|Age" | sed "s/^[^A-Z]*//" | head -12
     echo
     fwupdmgr get-updates --no-unreported-check --no-metadata-check 2>&1 | head -80'

# ── The ConnectX-7 (the cable) ──────────────────────────────────────────
h "ConnectX-7 firmware and cable link"
sh_ "for i in $CABLE_IF $SECOND_IF; do
       echo \"\$i: state \$(cat /sys/class/net/\$i/operstate 2>/dev/null), speed \$(cat /sys/class/net/\$i/speed 2>/dev/null) Mb/s, mtu \$(cat /sys/class/net/\$i/mtu 2>/dev/null)\"
       ethtool -i \$i 2>/dev/null | grep -E 'driver|firmware-version'
       ip -br addr show \$i 2>/dev/null
     done
     for d in /sys/class/infiniband/*; do echo \"\$(basename \$d): fw \$(cat \$d/fw_ver)\"; done"

# ── Memory the kernel reports at boot ───────────────────────────────────
h "Memory the kernel reports at boot"
sh_ 'm=$(journalctl -k -b --no-pager 2>/dev/null | grep -m1 -E "Memory: [0-9]+K/[0-9]+K")
     if [ -n "$m" ]; then echo "from this boot'"'"'s kernel log: ${m#*kernel: }"
     else echo "kernel log not readable without root; MemTotal instead: $(grep MemTotal /proc/meminfo)"; fi
     free -g | head -2'

# ── Disk, holds, package lists ──────────────────────────────────────────
h "Free disk"
run df -h / /boot /boot/efi

h "Packages on hold"
run apt-mark showhold

h "Age of the package lists"
sh_ 'for s in /var/lib/apt/periodic/update-success-stamp /var/lib/apt/periodic/update-stamp; do
       [ -e "$s" ] && echo "$(basename $s): $(date -r $s "+%Y-%m-%d %H:%M") ($(( ($(date +%s) - $(date -r $s +%s)) / 3600 )) hours ago)"
     done
     systemctl list-timers apt-daily.timer --no-pager 2>/dev/null | head -2
     echo
     echo "unattended-upgrades: $(systemctl is-enabled unattended-upgrades 2>/dev/null), $(systemctl is-active unattended-upgrades 2>/dev/null)"
     apt-config dump 2>/dev/null | grep -E "APT::Periodic::(Update-Package-Lists|Unattended-Upgrade|Download-Upgradeable)|Unattended-Upgrade::Remove-Unused-Kernel|Unattended-Upgrade::Automatic-Reboot "'

# ── Kernels and the way back ────────────────────────────────────────────
h "Installed kernels, and whether each has 580 driver modules"
sh_ 'for k in /boot/vmlinuz-*; do
       v=${k#/boot/vmlinuz-}
       if dpkg -l "linux-modules-nvidia-580-open-$v" 2>/dev/null | grep -q "^ii"; then nv="580 modules installed"
       elif ls /lib/modules/$v/updates/dkms/nvidia*.ko* >/dev/null 2>&1; then nv="580 modules by DKMS"
       else nv="NO nvidia modules"; fi
       [ "$v" = "$(uname -r)" ] && cur=" (running)" || cur=""
       echo "$v$cur: $nv"
     done'

h "Does the GRUB menu show at boot?"
sh_ '( . /etc/default/grub 2>/dev/null; for f in /etc/default/grub.d/*.cfg; do . "$f" 2>/dev/null; done
       echo "GRUB_DEFAULT=$GRUB_DEFAULT GRUB_TIMEOUT_STYLE=$GRUB_TIMEOUT_STYLE GRUB_TIMEOUT=$GRUB_TIMEOUT GRUB_RECORDFAIL_TIMEOUT=$GRUB_RECORDFAIL_TIMEOUT" )
     echo "(settings after /etc/default/grub and every /etc/default/grub.d/*.cfg; the last one wins)"
     grep -l -E "TIMEOUT" /etc/default/grub.d/*.cfg 2>/dev/null | sed "s/^/set in: /"'

# ── What an upgrade would change (simulated, nothing installs) ──────────
# Two simulations:
#  1. as the box stands, honouring the holds that are set today;
#  2. ignoring every hold, so the list shows everything on offer.
# dist-upgrade is used because a new kernel arrives under new package names.
SIM_HELD=$(apt-get -s -o Debug::NoLocking=1 dist-upgrade 2>&1)
SIM_ALL=$(apt-get -s -o Debug::NoLocking=1 --ignore-hold dist-upgrade 2>&1)

# group_of (the five groups, by package name) comes from groups.sh, which
# run-preflight.sh puts in front of this file. Its reasons are written there.

# Print the simulation as five lists. Each line: what apt would do,
# the package, the version now, the version on offer.
five_groups() {
  local lines
  lines=$(echo "$1" | awk '/^(Inst|Remv) /{
      act=$1; pkg=$2; now=""; new="";
      # The version now is the [..] right after the name; a new package has
      # none (its only [..] is the architecture, inside the parentheses).
      if (match($0, "^" act " [^ ]+ \\[[^]]*\\]")) { s=substr($0, RSTART, RLENGTH); sub(/.*\[/, "", s); sub(/\]$/, "", s); now=s }
      if (match($0, /\([^ )]+/)) new=substr($0, RSTART+1, RLENGTH-1);
      print act, pkg, (now==""?"(new)":now), (new==""?"-":new) }')
  # Kept in a variable, not a file: the preflight writes nothing on the Spark.
  for g in kernel firmware docker base other; do
    case $g in
      kernel)   echo "### Kernel and driver" ;;
      firmware) echo "### Firmware and firmware updaters" ;;
      docker)   echo "### Docker and container toolkit" ;;
      base)     echo "### Network, logins, boot and NCCL (kept out of lane1 and lane2)" ;;
      other)    echo "### Everything else" ;;
    esac
    n=0; echo '```'
    while read -r act pkg now new; do
      [ "$(group_of "$pkg")" = "$g" ] || continue
      n=$((n+1))
      if [ "$act" = Remv ]; then echo "REMOVE $pkg $now"
      elif [ "$now" = "(new)" ]; then echo "new    $pkg $new"
      else echo "up     $pkg $now -> $new"; fi
    done <<< "$lines"
    [ $n -eq 0 ] && echo "(nothing)"
    echo '```'; echo "$n in this group."; echo
  done
}

h "What would change, everything on offer (holds ignored)"
five_groups "$SIM_ALL"
echo "$SIM_ALL" | grep -E "^[0-9]+ upgraded" | sed 's/^/apt says: /'

h "What would change with today's holds kept"
echo "$SIM_HELD" | grep -E "^[0-9]+ upgraded" | sed 's/^/apt says: /'
echo "$SIM_HELD" | grep -A30 "kept back" | grep -E "^  " | head -20 | sed 's/^ */kept back: /'

# Any 590 driver on offer is a hard stop; so is anything apt wants to remove.
h "Stop signs"
echo '```'
if echo "$SIM_ALL" | grep -E "^(Inst|Remv) " | grep -E -- "-590|590\.[0-9]"; then
  echo "590 IS ON OFFER: hard stop"
else
  echo "no 590 package or version on offer"
fi
if echo "$SIM_ALL" | grep -qE "^Remv "; then echo "apt would REMOVE packages (listed above)"; else echo "apt would remove nothing"; fi
echo '```'
