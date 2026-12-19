#!/usr/bin/env bash
# segD.sh: step 2 (Tailscale), step 3 (the network manager), step 4 (netplan),
# each with copies saved first, and Claude's check between them. Ends with
# a restart for the netplan check.
. "$(dirname "$(readlink -f "$0")")/lib.sh"
HOSTWANT=$SPARK      # SPARK comes from run.env
[ "${1:-}" = --run ] || front D "$0" "$HOSTWANT"
exec >>"$2" 2>&1
fail() { say "FAILED: $*"; exit 1; }
wifi_up() { nmcli -t -f DEVICE,STATE device | grep -qx "$WIFI_IF:connected"; }
wait_wifi() { local t=0; while [ $t -lt "$1" ]; do wifi_up && { echo $t; return 0; }; sleep 2; t=$((t+2)); done; echo $t; return 1; }
step() {   # step <n> <allowed-file> <pkg=ver>...: save, unhold, check plan, install, fence
  local n=$1 allow=$2 pkgs; shift 2
  pkgs=$(for a in "$@"; do echo "${a%%=*}"; done)
  say "step $n: saving copies (way back) to $RUN/step$n"
  save_old "$RUN/step$n" $pkgs || fail "step $n: could not save a copy. Nothing installed in this step."
  apt-mark unhold $pkgs >/dev/null
  local sim; sim=$(LC_ALL=C apt-get -s "${APT_OPTS[@]}" install "$@" 2>&1)
  echo "$sim" | grep -E '^(Inst|Remv) |upgraded|^E:' | sed 's/^/  /'
  if ! echo "$sim" | check_sim "$allow" || echo "$sim" | grep -q '^E:'; then
    apt-mark hold $pkgs >/dev/null; fail "step $n: the plan is not the approved one. Fences back. Nothing installed in this step."; fi
  local rc
  if [ "$n" = 2 ]; then apt-get -y "${APT_OPTS[@]}" install "$@"; rc=$?     # tailscaled restarts onto the new version
  else policy_on || fail "step $n: no-restart rule"; apt-get -y "${APT_OPTS[@]}" install "$@"; rc=$?; policy_off; fi
  apt-mark hold $pkgs >/dev/null
  [ $rc -eq 0 ] || fail "step $n: apt exit $rc"
  [ -z "$(dpkg --audit)" ] || fail "step $n: half-installed packages"
  say "step $n installed: $(dpkg-query -W -f='${Package} ${Version}, ' $pkgs)"
}
undo_step() {   # undo_step <n>: put the saved copies back
  say "undo step $1: installing the saved copies"
  apt-mark unhold $(for f in "$RUN/step$1"/*.deb; do dpkg-deb -f "$f" Package; done) >/dev/null
  dpkg -i $(old_debs "$RUN/step$1"); local rc=$?
  apt-mark hold $(installed) >/dev/null
  say "undo step $1: dpkg exit $rc; now $(for f in "$RUN/step$1"/*.deb; do dpkg-query -W -f='${Package} ${Version}, ' "$(dpkg-deb -f "$f" Package)"; done)"
}
say "segment D on $(hostname), running $(uname -r)"
[ "$(uname -r)" = "$KB" ] || fail "running $(uname -r), expected $KB. Nothing changed."
rm -f "$GATES"/go-* "$GATES"/undo-* 2>/dev/null

# ── step 2: Tailscale ───────────────────────────────────────────────────
# TSV, NMV and NPV come from run.env: the versions the go line names. A step
# whose version is empty there is skipped (nothing approved for it this time).
if [ -n "${TSV:-}" ]; then
echo "tailscale $TSV" > "$RUN/allowed-step2.txt"
tailscale status --json > "$RUN/tailscale-before.json" 2>&1
tailscale debug prefs > "$RUN/tailscale-prefs-before.json" 2>&1
step 2 "$RUN/allowed-step2.txt" tailscale=$TSV
for i in $(seq 1 60); do tailscale status --json 2>/dev/null | grep -q '"BackendState": "Running"' && break; sleep 2; done
say "tailscale $(tailscale version | head -1), backend $(tailscale status --json 2>/dev/null | grep -o '"BackendState": "[A-Za-z]*"')"
gate step2; g=$?
if [ $g -ne 0 ]; then [ $g -eq 1 ] && undo_step 2; fail "step 2 did not pass Claude's check. Stopped here."; fi
else say "step 2 (Tailscale): no version approved for this run, skipped"; fi

# ── step 3: the network manager ─────────────────────────────────────────
if [ -n "${NMV:-}" ]; then
printf '%s\n' "network-manager $NMV" "network-manager-config-connectivity-ubuntu $NMV" "libnm0 $NMV" "gir1.2-nm-1.0 $NMV" > "$RUN/allowed-step3.txt"
step 3 "$RUN/allowed-step3.txt" network-manager=$NMV network-manager-config-connectivity-ubuntu=$NMV libnm0=$NMV gir1.2-nm-1.0=$NMV
say "restarting NetworkManager onto the new version"
systemctl restart NetworkManager
s=$(wait_wifi 300) && say "Wi-Fi back on ${WIFI_NAME:-its network} by itself after ${s}s" || say "Wi-Fi NOT back after ${s}s"
say "wifi-rejoin.timer: $(systemctl is-active wifi-rejoin.timer)"
# The proof disconnects Wi-Fi by hand. Without the watchdog nothing would
# bring it back, so it runs only where wifi-rejoin.timer is active.
if wifi_up && ! systemctl is-active --quiet wifi-rejoin.timer; then
  say "watchdog proof skipped: wifi-rejoin.timer is not active on this Spark"
elif wifi_up; then
  say "watchdog proof: disconnecting $WIFI_IF by hand"
  T0=$(date '+%F %T'); nmcli device disconnect "$WIFI_IF"
  s=$(wait_wifi 240) && say "watchdog brought Wi-Fi back after ${s}s" || say "Wi-Fi NOT back ${s}s after the disconnect"
  journalctl -t wifi-rejoin --since "$T0" --no-pager | sed 's/^/  /'
fi
say "Wi-Fi now: $(nmcli -t -f DEVICE,STATE,CONNECTION device | grep "^$WIFI_IF")"
gate step3; g=$?
if [ $g -ne 0 ]; then
  if [ $g -eq 1 ]; then undo_step 3; systemctl restart NetworkManager; s=$(wait_wifi 300); say "after undo, Wi-Fi: $(wifi_up && echo connected || echo NOT connected) (${s}s)"; fi
  fail "step 3 did not pass Claude's check. Stopped here."; fi
else say "step 3 (the network manager): no version approved for this run, skipped"; fi

# ── step 4: netplan ─────────────────────────────────────────────────────
mkdir -p "$RUN/step4/netplan-etc"; cp -a /etc/netplan/. "$RUN/step4/netplan-etc/"
(cd /etc/netplan && sha256sum *) > "$RUN/step4/netplan.sha256"; chmod 644 "$RUN/step4/netplan.sha256"
ip -br addr > "$RUN/step4/addr-before.txt"; chmod 644 "$RUN/step4/addr-before.txt"
say "netplan files copied aside; hashes:"; sed 's/^/  /' "$RUN/step4/netplan.sha256"
if [ -n "${NPV:-}" ]; then
printf '%s\n' "netplan.io $NPV" "libnetplan1 $NPV" "python3-netplan $NPV" "netplan-generator $NPV" > "$RUN/allowed-step4.txt"
step 4 "$RUN/allowed-step4.txt" netplan.io=$NPV libnetplan1=$NPV python3-netplan=$NPV netplan-generator=$NPV
(cd /etc/netplan && sha256sum -c "$RUN/step4/netplan.sha256") | sed 's/^/  /'
else say "step 4 (netplan): no version approved for this run, skipped (the files are still hashed, for segment E's check)"; fi
say "DONE: steps 2 to 4 finished. Restarting now for the netplan check."
sleep 5; systemctl reboot
