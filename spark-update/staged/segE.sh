#!/usr/bin/env bash
# segE.sh: the netplan check after the restart (the files are readable only
# by root), step 5 left out, and the fences back as they were found.
. "$(dirname "$(readlink -f "$0")")/lib.sh"
HOSTWANT=$SPARK      # SPARK comes from run.env
[ "${1:-}" = --run ] || front E "$0" "$HOSTWANT"
exec >>"$2" 2>&1
say "segment E on $(hostname), running $(uname -r)"
if (cd /etc/netplan && sha256sum -c "$RUN/step4/netplan.sha256"); then
  say "netplan files byte-for-byte the same as before step 4"
  ls /etc/netplan | diff - <(sed 's/^[0-9a-f]* *//' "$RUN/step4/netplan.sha256") >/dev/null && say "no netplan file added or removed" || say "NOTE: the set of netplan files changed"
else
  say "FAILED: netplan files differ. Undoing step 4: saved packages and the saved files back."
  apt-mark unhold netplan.io libnetplan1 python3-netplan netplan-generator >/dev/null
  dpkg -i $(old_debs "$RUN/step4"); cp -a "$RUN/step4/netplan-etc/." /etc/netplan/
  apt-mark hold $(installed) >/dev/null
  say "FAILED: step 4 undone (no restart). Fences left on."; exit 1
fi
say "left out on purpose: any package that changes how the Spark starts (the record names them)"
fences_back || { say "FAILED: fences not back as found"; exit 1; }
A=$(dpkg --audit); [ -z "$A" ] && say "no half-installed packages" || { echo "$A"; say "NOTE: dpkg --audit reports the above"; }
[ -e /var/run/reboot-required ] && say "restart pending: $(cat /var/run/reboot-required.pkgs 2>/dev/null | tr '\n' ' ')" || say "no restart pending"
say "DONE: segment E."
