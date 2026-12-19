#!/usr/bin/env bash
# sudo-rule.sh install|remove: the temporary no-password sudo rule for
# the login in run.env (SPARK_USER) during one spark-update run, with a removal that survives
# restarts and fires 8 hours after install whatever state the run is in.
# Touches no other sudo setting.
set -u
RULE=/etc/sudoers.d/zz-spark-run-temp
UNIT=spark-run-sudo-expire
# DAY and SPARK_USER come from run.env beside this script: the run's records
# folder and the login the rule is for.
HERE=$(dirname "$(readlink -f "$0")")
[ -r "$HERE/run.env" ] || { echo "run.env is missing beside this script. Nothing changed."; exit 2; }
. "$HERE/run.env"
[ -n "${DAY:-}" ] || { echo "run.env does not set DAY. Nothing changed."; exit 2; }
[ -n "${SPARK_USER:-}" ] && id "$SPARK_USER" >/dev/null 2>&1 || { echo "run.env's SPARK_USER is not a login on this box. Nothing changed."; exit 2; }
REC=/var/backups/spark-run-$DAY
[ "$(id -u)" -eq 0 ] || { echo "Run this with sudo."; exit 2; }
mkdir -p "$REC"; chmod 755 "$REC"
case ${1:-} in
install)
  [ -e "$RULE" ] && { echo "The rule is already there. Nothing changed."; exit 2; }
  (cd /etc && sha256sum sudoers sudoers.d/*) > "$REC/sudoers-before.sha256"; chmod 644 "$REC/sudoers-before.sha256"
  T=$(mktemp)
  printf '%s\n' "# Temporary, spark-run $DAY: removed at the end of the run or by $UNIT.timer, 8 hours after install." \
                "$SPARK_USER ALL=(ALL:ALL) NOPASSWD: ALL" > "$T"
  visudo -cf "$T" >/dev/null || { rm -f "$T"; echo "FAILED: visudo rejects the rule. Nothing changed."; exit 1; }
  install -m 0440 -o root -g root "$T" "$RULE"; rm -f "$T"
  visudo -c >/dev/null || { rm -f "$RULE"; echo "FAILED: visudo rejects the whole set with the rule. Rule removed. Nothing changed."; exit 1; }
  WHEN=$(date -u -d '+8 hours' '+%Y-%m-%d %H:%M:%S UTC')
  cat > /etc/systemd/system/$UNIT.service <<EOT
[Unit]
Description=spark-run $DAY: remove the temporary no-password sudo rule
[Service]
Type=oneshot
ExecStart=/bin/rm -f $RULE
ExecStartPost=/bin/sh -c 'systemctl disable $UNIT.timer; rm -f /etc/systemd/system/$UNIT.timer /etc/systemd/system/$UNIT.service; systemctl daemon-reload'
EOT
  cat > /etc/systemd/system/$UNIT.timer <<EOT
[Unit]
Description=spark-run $DAY: remove the temporary sudo rule at $WHEN
[Timer]
OnCalendar=$WHEN
Persistent=true
[Install]
WantedBy=timers.target
EOT
  systemctl daemon-reload && systemctl enable --now $UNIT.timer >/dev/null 2>&1 \
    || { rm -f "$RULE"; echo "FAILED: the removal could not be scheduled. Rule removed. Nothing changed."; exit 1; }
  date '+%F %T %Z' > "$REC/sudo-rule-installed"; chmod 644 "$REC/sudo-rule-installed"
  echo "Rule installed at $(cat "$REC/sudo-rule-installed"); it removes itself at $WHEN (also after a restart)."
  echo "Done. Tell Claude: done" ;;
remove)
  rm -f "$RULE"
  systemctl disable --now $UNIT.timer >/dev/null 2>&1
  rm -f /etc/systemd/system/$UNIT.timer /etc/systemd/system/$UNIT.service; systemctl daemon-reload
  date '+%F %T %Z' > "$REC/sudo-rule-removed"; chmod 644 "$REC/sudo-rule-removed"
  (cd /etc && sha256sum sudoers sudoers.d/*) > "$REC/sudoers-after.sha256"; chmod 644 "$REC/sudoers-after.sha256"
  diff "$REC/sudoers-before.sha256" "$REC/sudoers-after.sha256" >/dev/null && echo "sudo files identical to before the rule" || echo "SUDO FILES DIFFER from before"
  echo "Rule and its timer removed at $(cat "$REC/sudo-rule-removed")" ;;
*) echo "install or remove"; exit 2 ;;
esac
