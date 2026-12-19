#!/usr/bin/env bash
# segC.sh: the new kernel becomes the standing start-up choice: the trial
# setting is removed, so the box's own setting (GRUB_DEFAULT=0, the newest
# kernel) is back; then one normal restart.
. "$(dirname "$(readlink -f "$0")")/lib.sh"
HOSTWANT=$SPARK      # SPARK comes from run.env
[ "${1:-}" = --run ] || front C "$0" "$HOSTWANT"
exec >>"$2" 2>&1
fail() { say "FAILED: $*"; exit 1; }
say "segment C on $(hostname), running $(uname -r)"
[ "$(uname -r)" = "$KB" ] || fail "running $(uname -r), expected $KB. Nothing changed."
rm -f "$TRIALCFG"; update-grub 2>&1 | tail -4
grub-editenv /boot/grub/grubenv unset saved_entry next_entry
( . /etc/default/grub; for f in /etc/default/grub.d/*.cfg; do . "$f"; done; echo "  GRUB_DEFAULT now: $GRUB_DEFAULT" )
FIRST=$(awk '/^menuentry /{f=1} f && $1=="linux" {print $2; exit}' /boot/grub/grub.cfg)
say "the first menu entry starts $FIRST"
[ "$FIRST" = "/boot/vmlinuz-$KB" ] || fail "the first entry is not $KB. No restart."
grub_env | sed 's/^/  grubenv: /'
cmp -s /boot/grub/grubenv "$RUN/grubenv-before" && say "grubenv is byte-identical to before the run" || say "grubenv differs from before the run (shown above)"
diff <(grep -v '^#' "$RUN/grub.cfg-before" | grep -vE 'vmlinuz|initrd|menuentry|submenu|gnulinux|echo') <(grep -v '^#' /boot/grub/grub.cfg | grep -vE 'vmlinuz|initrd|menuentry|submenu|gnulinux|echo') >/dev/null \
  && say "grub.cfg differs from before only in its kernel entries" || say "NOTE: grub.cfg differs from before beyond the kernel entries"
say "DONE: $KB is the standing choice. Restarting once normally."
sleep 5; systemctl reboot
