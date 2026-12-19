#!/usr/bin/env bash
# segB.sh: step 1, kernel and driver only. Saves copies of every package it
# replaces or removes, installs the exact approved versions, then sets a
# one-time start into the new kernel with the old one still the standing choice.
. "$(dirname "$(readlink -f "$0")")/lib.sh"
HOSTWANT=$SPARK      # SPARK and TEST come from run.env
[ "${1:-}" = --run ] || front B "$0" "$HOSTWANT"
exec >>"$2" 2>&1
fail() { say "FAILED: $*"; exit 1; }
say "segment B (step 1) on $(hostname), running $(uname -r)"
[ "$(uname -r)" = "$TEST" ] || fail "running $(uname -r), expected $TEST. Nothing changed."
[ -e "$TRIALCFG" ] || fail "the trial start-up setting is missing. Nothing changed."
dpkg -l dkms 2>/dev/null | grep -qE '^[hi]i' && fail "dkms is installed. Nothing changed."
TARGETS="linux-image-$KB=$K linux-modules-nvidia-580-open-$KB=$K linux-nvidia-hwe-24.04=$K linux-image-nvidia-hwe-24.04=$K linux-headers-nvidia-hwe-24.04=$K linux-tools-nvidia-hwe-24.04=$K linux-modules-nvidia-580-open-nvidia-hwe-24.04=$K nvidia-driver-580-open=$D"
STEPRE='^(linux-(image-|headers-|tools-|modules-nvidia-580-open-)?nvidia-hwe-24\.04|linux-modules-nvidia-580-open-('"$OLDK"')|nvidia-driver-580-open|nvidia-kernel-(common|source)-580(-open)?|nvidia-(compute-)?utils-580|libnvidia-[a-z0-9]+-580|xserver-xorg-video-nvidia-580)(:arm64)?$'
STEPPKGS=$(installed | grep -E "$STEPRE")
REMOVALS=$(installed | grep -E "^linux-modules-nvidia-580-open-($OLDK)" | sed 's/:arm64$//')
say "packages this step replaces or removes: $(echo $STEPPKGS)"
say "saving copies (way back) to $RUN/step1"
save_old "$RUN/step1" $STEPPKGS || fail "could not save a copy. Nothing installed."
apt-mark unhold $STEPPKGS >/dev/null
SIM=$(LC_ALL=C apt-get -s "${APT_OPTS[@]}" install $TARGETS 2>&1)
echo "$SIM" | grep -E '^(Inst|Remv) |upgraded|^E:' | sed 's/^/  /'
# The approved list for step 1: allowed-step1.txt beside this script, one
# "package version" per line, written by the skill from the read-only plan.
# Every version in it must be the go line's kernel or driver version.
ALLOW=$RUN/step1/allowed.txt
[ -s "$HERE/allowed-step1.txt" ] || { apt-mark hold $STEPPKGS >/dev/null; fail "allowed-step1.txt is missing beside the script. Fences back. Nothing installed."; }
grep -v '^[[:space:]]*$' "$HERE/allowed-step1.txt" > "$ALLOW"
if ! awk -v k="$K" -v d="$D" '$2!=k && $2!=d {print "  not the approved kernel or driver version: " $0; bad=1} END{exit bad}' "$ALLOW"; then
  apt-mark hold $STEPPKGS >/dev/null; fail "allowed-step1.txt holds a version the go line does not name. Fences back. Nothing installed."; fi
if ! echo "$SIM" | check_sim "$ALLOW" $REMOVALS || echo "$SIM" | grep -q '^E:' || ! echo "$SIM" | grep -q "^Inst linux-image-$KB "; then
  apt-mark hold $STEPPKGS >/dev/null; fail "the plan is not the approved one (above). Fences back. Nothing installed."
fi
say "the plan matches: kernel $K, driver $D, removals: $(echo $REMOVALS)"
policy_on || { apt-mark hold $STEPPKGS >/dev/null; fail "could not set the no-restart rule. Nothing installed."; }
apt-get -y "${APT_OPTS[@]}" install $TARGETS; RC=$?
policy_off
if [ $RC -eq 0 ]; then
  USIM=$(LC_ALL=C apt-get -s --allow-downgrades "${APT_OPTS[@]}" install $(old_debs "$RUN/step1") linux-modules-nvidia-580-open-$KB- 2>&1)
  echo "$USIM" | grep -E "^(Inst|Remv) |upgraded|^E:" | sed "s/^/  way back (simulated): /"
  echo "$USIM" | grep -q "^E:" && say "WAY BACK NOT PROVEN: apt could not plan it" || say "way back simulated: apt can put the old driver and modules back"
fi
apt-mark hold $(installed) >/dev/null
say "fences: $(apt-mark showhold | wc -l) held"
[ $RC -eq 0 ] || fail "apt exit $RC. No restart. The standing choice is still $CUR."
AUD=$(dpkg --audit); [ -z "$AUD" ] || { echo "$AUD"; fail "half-installed packages. No restart."; }
for f in vmlinuz-$KB initrd.img-$KB vmlinuz-$CUR initrd.img-$CUR; do [ -s /boot/$f ] || fail "/boot/$f missing. No restart."; done
dpkg -l "linux-image-$CUR" | grep -qE '^[hi]i' || fail "the current kernel is no longer installed. No restart."
MI=$(modinfo -k "$KB" nvidia 2>&1); echo "$MI" | grep -E '^(filename|version|signer|sig_key)' | sed 's/^/  /'
echo "$MI" | grep -qE "^version: +${DV//./\\.}" || fail "the new kernel's nvidia module is not $DV. No restart."
echo "$MI" | grep -q '/updates/dkms/' && fail "the nvidia module was built by DKMS. No restart."
echo "$MI" | grep -qE '^signer:' || fail "the nvidia module is not signed. No restart."
ls /var/lib/dkms 2>/dev/null | grep -qi nvidia && fail "DKMS holds an nvidia module. No restart."
[ -e "$TRIALCFG" ] || fail "the trial start-up setting went missing. No restart."
CURID=$(entry_id "$CUR"); NEWID=$(entry_id "$KB")
[ -n "$CURID" ] && [ -n "$NEWID" ] || fail "menu entries not found ('$CURID' / '$NEWID'). No restart."
grub_honours_once && grep -qF 'set default="${saved_entry}"' /boot/grub/grub.cfg || fail "the one-time logic is missing. No restart."
grub-set-default "$CURID" && grub-reboot "$NEWID" || fail "grub-set-default / grub-reboot failed. No restart."
grub_env | sed 's/^/  grubenv: /'
grub_env | grep -qxF "saved_entry=$CURID" && grub_env | grep -qxF "next_entry=$NEWID" || fail "grubenv does not hold both choices. No restart."
say "PROOF: standing choice $CURID; one-time choice $NEWID"
say "DONE: step 1 installed. Restarting now for the one-time trial start on $KB."
sleep 5; systemctl reboot
