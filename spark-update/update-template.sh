#!/usr/bin/env bash
#
# update-template.sh: the template for one Spark's lane1 or lane2 update.
#
# The skill copies this file to update-records/<date>-<spark>-<lane>.sh,
# fills in the lines under "Filled in by the skill" from the owner's go line,
# and pastes groups.sh in at the @GROUPS@ line. The owner runs that copy with
# sudo. Claude never does.
#
# How it runs:
#   - sudo asks for the password once. The script then starts itself again as
#     a systemd job of its own (systemd-run), so it carries on by itself if
#     the terminal, ssh or the Wi-Fi drops. The window only follows the log.
#   - Everything goes to a log on the Spark, /var/log/spark-update-*.log,
#     readable without sudo. Its last line is DONE or FAILED.
#   - It never stops to ask: a package that asks about a changed settings
#     file keeps the file that is there.
#   - It restarts no services during the run (a temporary policy-rc.d says
#     no, and needrestart is suspended). The Spark restarts once at the end.
#
# Steps, in order:
#   1. refresh the package lists
#   2. set real holds on everything the lane keeps out
#   3. simulate, and REFUSE (putting the holds back as they were, so nothing
#      has changed) if what apt offers differs from the go line, if anything
#      590 appears, if anything kept out would move, or if apt wants to remove
#      anything the go line did not name
#   4. switch off NVIDIA's nvidia-spark-run-apt-upgrade-once service (masked),
#      so it can never run a full upgrade by itself
#   5. upgrade, with no service restarts
#   6. holds on everything outside "other", left in place
#   7. DONE, and the Spark restarts
#
# It never runs autoremove: older kernels stay installed.
#
# lane2: a driver change cannot be undone. Ubuntu keeps only its newest 580
# build, so the old driver cannot be installed again. The way back is a spare
# kernel with GPU modules built for the NEW driver, installed in the same run.

set -u

# ── Filled in by the skill ──────────────────────────────────────────────
SPARK=@SPARK@               # the hostname of the Spark this copy is for: the script refuses on any other
LANE=@LANE@                 # lane1 or lane2
KERNEL=@KERNEL@             # lane2: the new kernel build, e.g. 7.0.0-1025-nvidia; lane1: none
SPARE=@SPARE@               # lane2: the spare kernel build, with GPU modules for the new driver,
                            #   e.g. 6.17.0-1032-nvidia; lane1: none
DRIVER=@DRIVER@             # lane2: the approved 580 driver version, e.g. 580.178.04; lane1: none
REMOVE="@REMOVE@"           # lane2: the removals the go line names, space separated; lane1: empty
ALLOWED_FILE=@ALLOWED@      # the package names approved for this lane, one per line (absolute path)

# ── The groups, pasted in from groups.sh ────────────────────────────────
# @GROUPS@

POLICY=/usr/sbin/policy-rc.d
ONCE=nvidia-spark-run-apt-upgrade-once.service

# ════════════════════════════════════════════════════════════════════════
# Part A: what the owner's window runs. Checks, starts the job, follows the log.
# ════════════════════════════════════════════════════════════════════════
if [ "${1:-}" != --run ]; then
  [ "$(id -u)" -eq 0 ] || { echo "Run this with sudo. Nothing changed."; exit 2; }
  [ "$(hostname)" = "$SPARK" ] || { echo "This script is for $SPARK, and this is $(hostname). Nothing changed."; exit 2; }
  # lane2 left this template on 2026-12-19: it runs from staged/ (SKILL.md, step 4b).
  case $LANE in
    lane1) ;;
    lane2) echo "lane2 no longer runs from this template. Use the staged scripts (SKILL.md, step 4b). Nothing changed."; exit 2 ;;
    *) echo "Unknown lane $LANE. Nothing changed."; exit 2 ;;
  esac
  type group_of kept_out >/dev/null 2>&1 || { echo "groups.sh was not pasted in. Nothing changed."; exit 2; }
  [ -r "$ALLOWED_FILE" ] || { echo "The approved list $ALLOWED_FILE is missing. Nothing changed."; exit 2; }
  [ -e "$POLICY" ] && { echo "$POLICY already exists; this script will not overwrite it. Nothing changed."; exit 2; }
  systemctl list-units --all --no-legend 'spark-update-*' 2>/dev/null | grep -q . \
    && { echo "Another spark-update run is going. Nothing changed."; exit 2; }

  # lane2 only: the start-up menu must show, so the spare kernel can be picked
  # at boot. Making it show (menu-visible.sh) is the owner's hand step, before this.
  if [ "$LANE" = lane2 ]; then
    ( . /etc/default/grub 2>/dev/null; for f in /etc/default/grub.d/*.cfg; do . "$f" 2>/dev/null; done
      [ "${GRUB_TIMEOUT_STYLE:-menu}" != hidden ] && [ "${GRUB_TIMEOUT:-0}" -gt 0 ] && [ "${GRUB_RECORDFAIL_TIMEOUT:-1}" -gt 0 ] ) \
      || { echo "The start-up menu is hidden. Run menu-visible.sh first. Nothing changed."; exit 2; }
    for f in /etc/default/grub /etc/default/grub.d/*.cfg; do
      [ /boot/grub/grub.cfg -nt "$f" ] || { echo "$f is newer than /boot/grub/grub.cfg: update-grub has not run since. Nothing changed."; exit 2; }
    done
  fi

  STAMP=$(date +%Y%m%d-%H%M%S)
  LOG=/var/log/spark-update-$STAMP-$LANE.log
  UNIT=spark-update-$STAMP
  install -m 644 /dev/null "$LOG"
  systemd-run --quiet --unit="$UNIT" --description="spark-update $LANE on $SPARK" --collect \
    /bin/bash "$(readlink -f "$0")" --run "$LOG" \
    || { echo "FAILED: could not start the job. Nothing changed."; exit 1; }
  echo "Started as the systemd job $UNIT. It carries on by itself if this window"
  echo "or the Wi-Fi drops. Log on the Spark: $LOG"
  echo

  # Follow the log until its last line says DONE or FAILED.
  n=0
  while :; do
    total=$(wc -l < "$LOG")
    if [ "$total" -gt "$n" ]; then sed -n "$((n+1)),${total}p" "$LOG"; n=$total; fi
    case $(tail -n 1 "$LOG") in
      DONE*)   exit 0 ;;
      FAILED*) exit 1 ;;
    esac
    if ! systemctl is-active --quiet "$UNIT"; then
      sleep 2
      case $(tail -n 1 "$LOG") in DONE*|FAILED*) continue ;; esac
      echo "FAILED: the job $UNIT stopped without a last line. Tell Claude; the log is $LOG."
      exit 1
    fi
    sleep 2
  done
fi

# ════════════════════════════════════════════════════════════════════════
# Part B: the run itself, as its own systemd job. Writes only to the log.
# ════════════════════════════════════════════════════════════════════════
LOG=$2
exec >>"$LOG" 2>&1
trap '' HUP

FINAL=""          # the last line: DONE... or FAILED...
POLICY_SET=""
on_exit() {
  local rc=$?
  if [ -n "$POLICY_SET" ]; then rm -f "$POLICY" && echo "removed the temporary no-restart rule $POLICY"; fi
  [ -n "$FINAL" ] || FINAL="FAILED: the script stopped unexpectedly (exit $rc). No restart. Tell Claude."
  echo "$FINAL"
}
trap on_exit EXIT

echo "spark-update $LANE on $SPARK, $(date), log $LOG"

# No questions, no service restarts, keep changed settings files.
export DEBIAN_FRONTEND=noninteractive APT_LISTCHANGES_FRONTEND=none
export NEEDRESTART_SUSPEND=1 NEEDRESTART_MODE=l UCF_FORCE_CONFFOLD=1
APT_OPTS=(-o DPkg::Lock::Timeout=600 -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)

is_kept()   { kept_out "$LANE" "$(group_of "$1")"; }
is_kernel() { [ "$(group_of "$1")" = kernel ]; }
# Within the kernel group, the driver's own packages (580 in the name, or
# the GPU firmware) are checked against the approved driver version.
is_driver() { is_kernel "$1" && [[ $1 =~ (580|^nvidia-firmware-) ]] && [[ ! $1 =~ ^linux-modules-nvidia ]]; }

# Every installed package in the groups this lane keeps still.
lane_holds() {
  dpkg-query -W -f='${Package}\n' | while read -r p; do is_kept "$p" && echo "$p"; done | sort -u
}
# Every installed package outside "other": the holds left in place after.
all_holds() {
  dpkg-query -W -f='${Package}\n' | while read -r p; do
    [ "$(group_of "$p")" != other ] && echo "$p"
  done | sort -u
}

ORIG_HOLDS=$(apt-mark showhold | sort -u)
put_holds_back() {
  # Return the holds to exactly what they were when this script started.
  apt-mark unhold $(apt-mark showhold) >/dev/null 2>&1
  [ -n "$ORIG_HOLDS" ] && apt-mark hold $ORIG_HOLDS >/dev/null
}
refuse() {
  echo; echo "=== REFUSED: $* ==="
  put_holds_back
  echo "Holds put back as they were. Nothing was installed or removed."
  FINAL="FAILED: refused ($*). Nothing changed."
  exit 1
}

# The Wi-Fi must come back by itself after the restart: write down what is set.
echo; echo "── Wi-Fi and network connections, as set before the run"
nmcli -t -f NAME,TYPE,AUTOCONNECT,AUTOCONNECT-PRIORITY,DEVICE connection show 2>&1 | sed 's/^/  /'

# lane2 installs the spare kernel in the same apt run as the upgrade.
EXTRA=()
[ "$LANE" = lane2 ] && EXTRA=("linux-image-$SPARE" "linux-modules-nvidia-580-open-$SPARE")

# ── 1. refresh the package lists ────────────────────────────────────────
echo; echo "── 1. refreshing the package lists"
apt-get -o DPkg::Lock::Timeout=600 update || refuse "apt-get update failed"

# ── 2. real holds for this lane ─────────────────────────────────────────
echo; echo "── 2. holds for $LANE"
apt-mark unhold $(apt-mark showhold) >/dev/null 2>&1
apt-mark hold $(lane_holds) >/dev/null || refuse "could not set the holds"
echo "$(apt-mark showhold | wc -l) packages held"

# ── 3. simulate and check against the go line ───────────────────────────
echo; echo "── 3. what apt offers"
SIM=$(apt-get -s "${APT_OPTS[@]}" dist-upgrade "${EXTRA[@]}" 2>&1) || { echo "$SIM"; refuse "apt could not plan the upgrade"; }
OFFER=$(echo "$SIM" | grep -E '^(Inst|Remv) ')
echo "$OFFER" | sed 's/^/  /'
echo "$SIM" | grep -E '^[0-9]+ upgraded'
[ -n "$OFFER" ] || refuse "apt offers nothing for $LANE"

echo "$OFFER" | grep -E -- '-590|590\.[0-9]' && refuse "a 590 driver is on offer"

while read -r act pkg rest; do
  ver=$(echo "$rest" | sed -n 's/.*(\([^ )]*\).*/\1/p')
  if [ "$act" = Remv ]; then
    # Only the removals the go line names. In lane2 these are the old
    # kernels' 580 modules, which cannot live beside the new driver.
    [[ " $REMOVE " == *" $pkg "* ]] || refuse "apt wants to remove $pkg, which the go line does not name"
    continue
  fi
  # A new package cannot be held, so anything kept out is checked here too.
  is_kept "$pkg" && refuse "$pkg is kept out of $LANE but apt would install or upgrade it"
  grep -qxF "$pkg" "$ALLOWED_FILE" || refuse "$pkg was not in the list the owner approved"
  if [ "$LANE" = lane2 ]; then
    if is_driver "$pkg"; then
      # Driver packages: the version must be the approved 580 one.
      [[ $ver == "$DRIVER"* ]] || refuse "$pkg $ver is not the approved driver $DRIVER"
    elif is_kernel "$pkg" && [[ $pkg == linux-* ]]; then   # not linux-libc-dev and the like
      # A kernel package must belong to the new or the spare build. Meta
      # packages (no build in the name) must carry the new build's number.
      kbase=${KERNEL%-nvidia}; knum=${kbase//-/.}      # 7.0.0-1025 and 7.0.0.1025
      sbase=${SPARE%-nvidia}
      if [[ $pkg =~ [0-9]+\.[0-9]+\.[0-9]+-[0-9]+ ]]; then
        [[ $pkg == *"$kbase"* || $pkg == *"$sbase"* ]] || refuse "$pkg is neither the new kernel $KERNEL nor the spare $SPARE"
      else
        [[ $ver == "$kbase"* || $ver == "$knum"* ]] || refuse "$pkg $ver does not match the new kernel $KERNEL"
      fi
    fi
  fi
done <<< "$OFFER"

if [ "$LANE" = lane2 ]; then
  echo "$OFFER" | grep -q "^Inst linux-image-$KERNEL " || refuse "the new kernel $KERNEL is not on offer"
  for k in "$KERNEL" "$SPARE"; do
    echo "$OFFER" | grep -q "^Inst linux-modules-nvidia-580-open-$k " \
      || refuse "no 580 driver modules on offer for $k: it would boot without the GPU"
  done
  echo "$OFFER" | grep -q "^Inst linux-image-$SPARE " || dpkg -l "linux-image-$SPARE" 2>/dev/null | grep -q '^ii' \
    || refuse "the spare kernel $SPARE is neither on offer nor installed"
fi
echo "Matches the go line."

# ── 4. NVIDIA's one-time full upgrade, switched off for good ────────────
echo; echo "── 4. switching off $ONCE"
systemctl disable "$ONCE" >/dev/null 2>&1
systemctl mask "$ONCE" 2>&1 | sed 's/^/  /'
echo "$ONCE is now: $(systemctl is-enabled "$ONCE" 2>&1). It can never run a full upgrade by itself."

# ── 5. upgrade, with no service restarts ────────────────────────────────
echo; echo "── 5. upgrading (no service restarts; the Spark restarts at the end)"
printf '#!/bin/sh\n# spark-update: no service restarts during the run. Removed at its end.\nexit 101\n' > "$POLICY"
chmod 755 "$POLICY"; POLICY_SET=1
apt-get -y "${APT_OPTS[@]}" dist-upgrade "${EXTRA[@]}"
UPGRADE_RC=$?
rm -f "$POLICY" && POLICY_SET="" && echo "removed the temporary no-restart rule $POLICY"

# ── 6. the holds again, left in place ───────────────────────────────────
echo; echo "── 6. holds on kernel, driver, firmware, Docker, container toolkit, network and boot"
apt-mark hold $(all_holds) >/dev/null
echo "$(apt-mark showhold | wc -l) packages held"
if [ $UPGRADE_RC -ne 0 ]; then
  FINAL="FAILED: the upgrade failed (apt exit $UPGRADE_RC). No restart. Tell Claude."
  exit 1
fi

echo; echo "Installed kernels now:"; ls /boot/vmlinuz-* | sed 's|/boot/vmlinuz-|  |'

# ── 7. done, and one restart ────────────────────────────────────────────
FINAL="DONE: $LANE finished on $SPARK at $(date '+%H:%M'). The Spark restarts now. Tell Claude: done"
trap - EXIT
echo; echo "$FINAL"
sleep 5
systemctl reboot
