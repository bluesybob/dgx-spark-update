#!/usr/bin/env bash
# segA.sh: fence every package, keep the running kernel as the standing
# start-up choice, and prove the start-up menu honours a one-time choice
# by restarting once into TEST.
. "$(dirname "$(readlink -f "$0")")/lib.sh"
HOSTWANT=$SPARK      # SPARK and TEST come from run.env
[ "${1:-}" = --run ] || front A "$0" "$HOSTWANT"
exec >>"$2" 2>&1
undo_a() {
  [ -e "$TRIALCFG" ] && { rm -f "$TRIALCFG"; update-grub >/dev/null 2>&1; }
  [ -f "$RUN/grubenv-before" ] && cp -a "$RUN/grubenv-before" /boot/grub/grubenv
  fences_back
}
fail() { say "FAILED: $*"; undo_a; say "FAILED: segment A undone, nothing changed, no restart."; exit 1; }
say "segment A on $(hostname): fences, standing choice $CUR, one-time test start into $TEST"
[ "$(uname -r)" = "$CUR" ] || { say "FAILED: running $(uname -r), expected $CUR. Nothing changed."; exit 1; }
grub_honours_once || { say "FAILED: the start-up menu has no one-time choice logic. Nothing changed."; exit 1; }
mkdir -p "$RUN"; chmod 755 "$RUN"
cp -a /boot/grub/grubenv "$RUN/grubenv-before"; cp -a /boot/grub/grub.cfg "$RUN/grub.cfg-before"
fence_all || fail "could not set the fences"
(cd /etc/netplan && sha256sum *) > "$RUN/netplan-start.sha256"; chmod 644 "$RUN/netplan-start.sha256"
say "netplan files hashed at the start of the run"
[ -e /var/lib/nvidia-spark-run-apt-upgrade-once/done ] && say "NVIDIA one-time full upgrade: already spent (flag present)" || say "NOTE: NVIDIA one-time full upgrade flag is MISSING"
printf '%s\n' "# spark-run $DAY: the standing start-up choice lives in grubenv (saved_entry)" \
  "# while the new kernel is on trial. Removed when the new kernel becomes the standing choice." \
  "GRUB_DEFAULT=saved" > "$TRIALCFG"
update-grub 2>&1 | tail -4
grub_honours_once || fail "after update-grub the one-time logic is missing"
grep -qF 'set default="${saved_entry}"' /boot/grub/grub.cfg || fail "the menu does not fall back to saved_entry"
CURID=$(entry_id "$CUR"); TESTID=$(entry_id "$TEST")
[ -n "$CURID" ] && [ -n "$TESTID" ] || fail "menu entries not found ('$CURID' / '$TESTID')"
grub-set-default "$CURID" && grub-reboot "$TESTID" || fail "grub-set-default / grub-reboot failed"
grub_env | sed 's/^/  grubenv: /'
grub_env | grep -qxF "saved_entry=$CURID" && grub_env | grep -qxF "next_entry=$TESTID" || fail "grubenv does not hold both choices"
findmnt -no FSTYPE,SOURCE --target /boot/grub | sed 's/^/  grubenv sits on: /'
say "PROOF: standing choice $CURID; one-time choice $TESTID"
say "DONE: segment A. Restarting now for the one-time test start."
sleep 5; systemctl reboot
