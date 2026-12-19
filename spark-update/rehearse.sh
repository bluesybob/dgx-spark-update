#!/usr/bin/env bash
#
# rehearse.sh: play one lane on one Spark, without sudo, and print what it
# would do as a Markdown record.
#
# It runs ON the Spark (run-preflight.sh pipes groups.sh and this file there
# over ssh). One argument: lane1 or lane2.
#
# How it keeps packages still without setting a real hold: apt reads which
# packages are held from dpkg's status file. This script copies that file to
# a private temporary folder, marks the lane's kept-out packages "hold" in
# the copy only, and points a simulated apt (apt-get -s) at the copy. The
# real status file, the real holds and every package stay as they are. The
# temporary folder is deleted when the script ends.
#
# The package lists are the ones already on the Spark: refreshing them needs
# sudo. Their age is printed at the top.

LANE=${1:-lane1}
case $LANE in lane1|lane2) ;; *) echo "rehearse.sh: lane1 or lane2"; exit 2 ;; esac
type group_of >/dev/null 2>&1 || { echo "rehearse.sh: groups.sh was not put in front of it"; exit 2; }

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/updates"          # apt looks for dpkg's journal folder beside the status file

echo "# $(hostname) $LANE rehearsal, $(date '+%Y-%m-%d %H:%M %Z')"
echo
echo "Simulated with apt-get -s, no sudo. No hold was set and nothing was installed;"
echo "the holds were played on a private copy of dpkg's status file, deleted afterwards."
s=/var/lib/apt/periodic/update-success-stamp
[ -e $s ] && echo "Package lists last refreshed $(date -r $s '+%Y-%m-%d %H:%M') ($(( ($(date +%s) - $(date -r $s +%s)) / 3600 )) hours ago)."
echo "Real holds on the box today: $(apt-mark showhold | wc -l)."

# ── 1. Which installed packages this lane keeps still ───────────────────
KEPT=$(dpkg-query -W -f='${Package}\n' | while read -r p; do
         kept_out "$LANE" "$(group_of "$p")" && echo "$p"
       done | sort -u)
echo "Installed packages kept still for $LANE: $(echo "$KEPT" | grep -c .)."

# The private status copy, with those packages marked hold.
awk -v list="$(echo "$KEPT" | tr '\n' ' ')" '
  BEGIN { RS=""; ORS="\n\n"; n=split(list, a, " "); for (i=1; i<=n; i++) keep[a[i]]=1 }
  { if (match($0, /^Package: [^\n]+/)) { p=substr($0, 10, RLENGTH-9); if (p in keep) sub(/Status: install ok installed/, "Status: hold ok installed") } print }
' /var/lib/dpkg/status > "$TMP/status"

# ── 2. Two simulations ───────────────────────────────────────────────────
# Everything on offer (holds ignored), to list what is kept out and from where.
SIM_ALL=$(apt-get -s -o Debug::NoLocking=1 --ignore-hold dist-upgrade 2>&1)
# The lane, as the update script would run it, holds from the private copy.
SIM_LANE=$(LC_ALL=C apt-get -s -o Debug::NoLocking=1 -o Dir::State::status="$TMP/status" dist-upgrade 2>&1)

# One line per Inst/Remv: action, package, version now, version offered, security mark.
parse() {
  awk '/^(Inst|Remv) /{
      act=$1; pkg=$2; now=""; new=""; sec="";
      if (match($0, "^" act " [^ ]+ \\[[^]]*\\]")) { s=substr($0, RSTART, RLENGTH); sub(/.*\[/, "", s); sub(/\]$/, "", s); now=s }
      if (match($0, /\([^ )]+/)) new=substr($0, RSTART+1, RLENGTH-1);
      if ($0 ~ /-security/) sec="security";
      print act, pkg, (now==""?"(new)":now), (new==""?"-":new), (sec==""?"-":sec) }'
}
line() {   # line <act> <pkg> <now> <new> <sec>
  local mark=""; [ "$5" = security ] && mark="  [security pocket]"
  if [ "$1" = Remv ]; then echo "REMOVE $2 $3"
  elif [ "$3" = "(new)" ]; then echo "new    $2 $4$mark"
  else echo "up     $2 $3 -> $4$mark"; fi
}

# ── 3. The record ───────────────────────────────────────────────────────
echo; echo "## What would install or upgrade"; echo
echo "In apt's summary: $(echo "$SIM_LANE" | grep -E '^[0-9]+ upgraded')"
echo '```'
n=0; bad=""
while read -r act pkg now new sec; do
  [ "$act" = Inst ] || continue
  n=$((n+1)); line "$act" "$pkg" "$now" "$new" "$sec"
  kept_out "$LANE" "$(group_of "$pkg")" && bad="$bad $pkg"
done < <(echo "$SIM_LANE" | parse)
[ $n -eq 0 ] && echo "(nothing)"
echo '```'
echo "$n packages."

echo; echo "## Kept out, with what is on offer for each"; echo
echo "Marked [security pocket] where the offered version is in Ubuntu's noble-security."
for g in kernel firmware docker base; do
  kept_out "$LANE" "$g" || continue
  case $g in
    kernel)   echo; echo "### Kernel and driver" ;;
    firmware) echo; echo "### Firmware and firmware updaters" ;;
    docker)   echo; echo "### Docker and container toolkit" ;;
    base)     echo; echo "### Network, logins, boot and NCCL" ;;
  esac
  echo '```'
  n=0; ns=0
  while read -r act pkg now new sec; do
    [ "$(group_of "$pkg")" = "$g" ] || continue
    n=$((n+1)); [ "$sec" = security ] && ns=$((ns+1))
    line "$act" "$pkg" "$now" "$new" "$sec"
  done < <(echo "$SIM_ALL" | parse)
  [ $n -eq 0 ] && echo "(nothing on offer)"
  echo '```'
  echo "$n on offer, $ns of them from the security pocket."
done

echo; echo "## What apt would remove"; echo
echo '```'
echo "$SIM_LANE" | parse | while read -r act pkg now new sec; do [ "$act" = Remv ] && line "$act" "$pkg" "$now" "$new" "$sec"; done | grep . || echo "(nothing)"
echo '```'

echo; echo "## What apt could not do cleanly, in apt's own words"; echo
# The blocks apt prints about kept-back, held, broken or removed packages,
# plus every E: and W: line. The long "will be upgraded" and "NEW" lists are
# left out: they are the list above.
echo '```'
echo "$SIM_LANE" | awk '
  /^The following / { show = ($0 ~ /kept back|held|REMOVED|unmet|broken|not be installed|DOWNGRADED/) }
  /^[A-Za-z]/ && !/^The following / { show=0 }
  /^(E|W): / { print; next }
  /unmet dependencies|Depends:|but it is not going to be installed|^Unable to correct/ { print; next }
  show { print }
' | grep . || echo "(nothing: apt reports no kept-back, held-changed or broken packages)"
echo '```'

echo; echo "## What the update script would say"; echo
echo '```'
if [ -n "$bad" ]; then
  echo "REFUSE: apt would install or upgrade packages this lane keeps out:$bad"
  echo "(these are new packages, which a hold cannot stop, or held ones apt still moves)"
elif echo "$SIM_LANE" | grep -qE '^Remv '; then
  echo "REFUSE: apt wants to remove packages (listed above)"
elif echo "$SIM_LANE" | grep -E '^(Inst|Remv) ' | grep -qE -- '-590|590\.[0-9]'; then
  echo "REFUSE: a 590 driver is on offer"
else
  echo "no refusal from what the lane itself offers (the go line's allowed list is checked on the day)"
fi
echo '```'
