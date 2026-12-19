#!/usr/bin/env bash
# undo1.sh: step 1's way back. The saved old driver, old 6.17 GPU modules and
# old kernel meta packages go back; the 7.0 GPU modules come out; the current
# kernel is the standing start-up choice; one restart onto it.
. "$(dirname "$(readlink -f "$0")")/lib.sh"
HOSTWANT=$SPARK      # SPARK comes from run.env
[ "${1:-}" = --run ] || front U1 "$0" "$HOSTWANT"
exec >>"$2" 2>&1
fail() { say "FAILED: $*"; exit 1; }
say "undo of step 1 on $(hostname), running $(uname -r)"
apt-mark unhold $(apt-mark showhold) >/dev/null
policy_on
apt-get -y --allow-downgrades "${APT_OPTS[@]}" install $(old_debs "$RUN/step1") linux-modules-nvidia-580-open-$KB-; RC=$?
policy_off
apt-mark hold $(installed) >/dev/null
[ $RC -eq 0 ] || fail "apt exit $RC"
[ -z "$(dpkg --audit)" ] || fail "half-installed packages"
say "driver now $(dpkg-query -W -f='${Version}' nvidia-driver-580-open); $CUR module $(modinfo -k $CUR -F version nvidia 2>&1)"
[ -e "$TRIALCFG" ] || { printf 'GRUB_DEFAULT=saved\n' > "$TRIALCFG"; }
update-grub 2>&1 | tail -2
grub-set-default "$(entry_id "$CUR")"; grub-editenv /boot/grub/grubenv unset next_entry
grub_env | sed 's/^/  grubenv: /'
say "DONE: step 1 undone. Restarting onto $CUR."
sleep 5; systemctl reboot
