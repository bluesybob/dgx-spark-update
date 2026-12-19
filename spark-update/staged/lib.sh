#!/usr/bin/env bash
# lib.sh: shared pieces for a staged kernel-and-driver run on one Spark (lane2).
# Part of the spark-update skill since 2026-12-19. These are the scripts that
# updated two Sparks on 2026-12-18, with that day's versions, the login and
# the Wi-Fi interface moved out into run.env. Every segment runs as its own systemd job, so a dropped window or
# Wi-Fi cannot stop it halfway.
set -u
HERE=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")
# run.env holds this run's values (which Spark, the login, the versions the go line names).
# The skill fills it in; nothing in these scripts carries a version of its own.
[ -r "$HERE/run.env" ] || { echo "run.env is missing beside lib.sh. Nothing changed."; exit 2; }
. "$HERE/run.env"
for v in DAY SPARK SPARK_USER WIFI_IF K KB D CUR TEST OLDK; do
  [ -n "${!v:-}" ] || { echo "run.env does not set $v. Nothing changed."; exit 2; }
done
RUN=/var/backups/spark-run-$DAY
GATES=/home/$SPARK_USER/spark-run/gates
DV=${D%%-*}                 # the driver's plain version, e.g. 580.196.07
POLICY=/usr/sbin/policy-rc.d
TRIALCFG=/etc/default/grub.d/zz-spark-run-trial-default.cfg
export DEBIAN_FRONTEND=noninteractive APT_LISTCHANGES_FRONTEND=none
export NEEDRESTART_SUSPEND=1 NEEDRESTART_MODE=l UCF_FORCE_CONFFOLD=1
APT_OPTS=(-o DPkg::Lock::Timeout=600 -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)

say() { echo "[$(date '+%F %T %Z')] $*"; }

# Front part, run by sudo from the owner's window: start the job and return.
front() {   # front <segment-name> <script-path> <expected-host>
  [ "$(id -u)" -eq 0 ] || { echo "Run this with sudo. Nothing changed."; exit 2; }
  [ "$(hostname)" = "$3" ] || { echo "This is $(hostname), not $3. Nothing changed."; exit 2; }
  systemctl list-units --all --no-legend 'spark-run-*' 2>/dev/null | grep -v sudo-expire | grep -q . \
    && { echo "Another spark-run job is going. Nothing changed."; exit 2; }
  local stamp log; stamp=$(date +%Y%m%d-%H%M%S); log=/var/log/spark-run-$1-$stamp.log
  install -m 644 /dev/null "$log"
  systemd-run --quiet --unit="spark-run-$1-$stamp" --collect /bin/bash "$(readlink -f "$2")" --run "$log" \
    || { echo "FAILED: could not start the job. Nothing changed."; exit 1; }
  echo "Started on $(hostname) as its own job. Log: $log"
  echo "You can close this window. Tell Claude: started"
  exit 0
}

# ── fences (holds) ───────────────────────────────────────────────────────
installed() { dpkg-query -W -f='${db:Status-Abbrev} ${binary:Package}\n' | awk '$1 ~ /^.i/ {print $2}'; }
fence_all() {
  mkdir -p "$RUN"
  [ -f "$RUN/holds-before.txt" ] || apt-mark showhold | sort -u > "$RUN/holds-before.txt"
  apt-mark hold $(installed) >/dev/null || return 1
  say "fence: $(apt-mark showhold | wc -l) packages held (before the run: $(grep -c . "$RUN/holds-before.txt"))"
}
fences_back() {   # back to exactly the holds found before the run
  apt-mark unhold $(apt-mark showhold) >/dev/null 2>&1
  [ -s "$RUN/holds-before.txt" ] && apt-mark hold $(cat "$RUN/holds-before.txt") >/dev/null
  if diff -q <(apt-mark showhold | sort -u) "$RUN/holds-before.txt" >/dev/null; then
    say "fences back as found: $(apt-mark showhold | wc -l) holds"; else say "FENCES DIFFER from before"; return 1; fi
}

# ── no service restarts while apt runs ─────────────────────────────────
policy_on()  { [ -e "$POLICY" ] && { say "$POLICY already exists"; return 1; }
               printf '#!/bin/sh\nexit 101\n' > "$POLICY"; chmod 755 "$POLICY"; }
policy_off() { rm -f "$POLICY"; }

# ── a copy of an installed package, rebuilt from its installed files ───
# /bin, /sbin, /lib, /lib64 are links into /usr on these boxes; in the copy
# they are made real folders, as in the package itself. Any copy error fails
# the repack; the result is checked path by path against dpkg -L and its
# content against the package's own md5sums.
ALIASES=" /bin /sbin /lib /lib64 /lib32 /libx32 "
repack() {   # repack <pkg> <outdir>
  local p=$1 out=$2 v a R f s info deb err=0 X
  v=$(dpkg-query -W -f='${Version}' "$p") || return 1
  a=$(dpkg-query -W -f='${Architecture}' "$p")
  R=$(mktemp -d /var/tmp/repack.XXXXXX); chmod 755 "$R"; mkdir -p "$R/DEBIAN"
  dpkg-query -s "$p" | awk '/^(Status|Config-Version|Conffiles):/{skip=1;next} /^[^ ]/{skip=0} !skip' > "$R/DEBIAN/control"
  dpkg-query -W -f='${Conffiles}\n' "$p" | awk 'NF>=2 && $3!="obsolete" && $3!="remove-on-upgrade"{print $1}' \
    | while read -r f; do [ -e "$f" ] && echo "$f"; done > "$R/DEBIAN/conffiles"
  [ -s "$R/DEBIAN/conffiles" ] || rm -f "$R/DEBIAN/conffiles"
  for s in preinst postinst prerm postrm config templates triggers shlibs symbols md5sums; do
    for info in "/var/lib/dpkg/info/$p.$s" "/var/lib/dpkg/info/$p:$a.$s"; do [ -f "$info" ] && cp -a "$info" "$R/DEBIAN/$s"; done
  done
  while IFS= read -r f; do
    case $f in /*) ;; *) continue ;; esac
    [ "$f" = /. ] && continue
    if [[ $ALIASES == *" $f "* ]] || { [ -d "$f" ] && [ ! -L "$f" ]; }; then
      mkdir -p "$R$f" || err=1
      chmod --reference="$f" "$R$f" 2>/dev/null
      [ "$(id -u)" -eq 0 ] && chown --reference="$f" "$R$f"
    elif [ -e "$f" ] || [ -L "$f" ]; then
      mkdir -p "$R$(dirname "$f")" && cp -a "$f" "$R$f" || err=1
    else
      echo "  missing on disk: $f"; err=1
    fi
  done < <(dpkg -L "$p")
  deb="$out/${p%%:*}_${v//:/%3a}_$a.deb"
  local own=(); [ "$(id -u)" -eq 0 ] || own=(--root-owner-group)
  if [ $err -ne 0 ] || ! dpkg-deb "${own[@]}" -Zxz -b "$R" "$deb" >/dev/null 2>"$R.err"; then
    say "REPACK FAILED $p $(tail -2 "$R.err" 2>/dev/null)"; rm -rf "$R" "$R.err"; return 1; fi
  rm -rf "$R" "$R.err"
  # check 1: the same paths as dpkg -L
  if ! diff <(dpkg -L "$p" | grep '^/' | grep -vx '/\.' | sort -u) \
            <(dpkg-deb -c "$deb" | awk '{print $6}' | sed 's|^\./|/|; s|/$||' | grep -vx '' | sort -u) >/dev/null; then
    say "REPACK CHECK FAILED $p: paths differ from dpkg -L"; return 1; fi
  # check 2: the content matches the package's own md5sums
  X=$(mktemp -d /var/tmp/repackx.XXXXXX); dpkg-deb -R "$deb" "$X"
  if [ -f "$X/DEBIAN/md5sums" ] && ! (cd "$X" && md5sum -c --quiet DEBIAN/md5sums >/dev/null 2>&1); then
    say "  NOTE $p: some files differ from the package's md5sums (changed on disk): $(cd "$X" && md5sum -c --quiet DEBIAN/md5sums 2>/dev/null | head -3 | tr '\n' ' ')"
  fi
  rm -rf "$X"
  [ "$(dpkg-deb -f "$deb" Package)" = "${p%%:*}" ] && [ "$(dpkg-deb -f "$deb" Version)" = "$v" ] \
    || { say "REPACK CHECK FAILED $p: name or version"; return 1; }
  say "  saved $p $v ($(dpkg-deb -c "$deb" | grep -vc '^d') files, paths and md5sums checked)"
}
# old_debs <dir>: the copy to use for each saved package, the archive's own
# download where there is one, else the repack
old_debs() { local f p o; for f in "$1"/*.deb; do p=$(dpkg-deb -f "$f" Package)
  o=$(ls "$1"/downloaded/"${p}"_*.deb 2>/dev/null | head -1); echo "${o:-$f}"; done; }
save_old() {   # save_old <dir> <pkg>...: repack each; also download it if the archive still has it
  local dir=$1 p v; shift; mkdir -p "$dir"
  for p in "$@"; do
    repack "$p" "$dir" || return 1
    v=$(dpkg-query -W -f='${Version}' "$p")
    (cd "$dir" && mkdir -p downloaded && cd downloaded && apt-get download -q "${p%%:*}=$v" >/dev/null 2>&1 \
      && say "  also downloaded $p $v from the archive") || true
  done
}


# check_sim <allowed-file> <removal>...: the plan on stdin must hold only
# "package version" pairs from the allowed file (exact), no 590 or newer
# driver, no DKMS, and no removal other than the ones named.
check_sim() {
  local allow=$1 act pkg rest ver bad=0; shift
  while read -r act pkg rest; do
    case $act in Inst|Remv) ;; *) continue ;; esac
    if [ "$act" = Remv ]; then
      [[ " $* " == *" $pkg "* ]] || { say "REFUSE: apt would remove $pkg"; bad=1; }; continue; fi
    ver=$(sed -n 's/.*(\([^ )]*\).*/\1/p' <<< "$rest")
    grep -qxF "$pkg $ver" "$allow" || { say "REFUSE: not in the allowed list: $pkg $ver"; bad=1; }
    [[ $pkg =~ -(59[0-9]|6[0-9][0-9])(-|$) || ( $pkg == *nvidia* && $ver =~ ^(59[0-9]|6[0-9][0-9])\. ) ]] \
      && { say "REFUSE: 590 or newer driver: $pkg $ver"; bad=1; }
    [[ $pkg == *dkms* ]] && { say "REFUSE: DKMS package $pkg"; bad=1; }
  done
  return $bad
}

# ── Claude's go between steps ───────────────────────────────────────────
gate() {   # gate <name>: wait for Claude's go-<name> or undo-<name>, 90 minutes at most
  local n=$1 t=0
  install -d -o "$SPARK_USER" -g "$SPARK_USER" "$GATES"
  say "WAITING for Claude's check of $n (go or undo)"
  while [ $t -lt 5400 ]; do
    [ -e "$GATES/go-$n" ]   && { say "go for $n"; return 0; }
    [ -e "$GATES/undo-$n" ] && { say "undo asked for $n"; return 1; }
    sleep 5; t=$((t+5))
  done
  say "no answer for $n in 90 minutes"; return 2
}

# ── GRUB ────────────────────────────────────────────────────────────────
uuid_adv() { grep -oE "gnulinux-advanced-[0-9a-f-]+" /boot/grub/grub.cfg | head -1; }
entry_id() {   # entry_id <kernel>: the submenu>entry id of that kernel's normal entry
  local sub; sub=$(uuid_adv)
  local e; e=$(grep -oE "gnulinux-$1-advanced-[0-9a-f-]+" /boot/grub/grub.cfg | head -1)
  [ -n "$sub" ] && [ -n "$e" ] && echo "$sub>$e"
}
grub_honours_once() {   # the generated menu reads next_entry, clears it and saves that
  awk '/if \[ "\$\{next_entry\}" \] ; then/{a=1} a&&/set default="\$\{next_entry\}"/{b=1} b&&/set next_entry=/{c=1} c&&/save_env next_entry/{d=1} END{exit !(a&&b&&c&&d)}' /boot/grub/grub.cfg
}
grub_env() { grub-editenv /boot/grub/grubenv list; }
