#!/usr/bin/env bash
#
# run-preflight.sh: run the read-only readings on one or both Sparks and save
# each record in update-records/ (or site.env's RECORDS_DIR).
#
# Run it on the operator machine (it needs an ssh key that Spark B accepts):
#     bash run-preflight.sh <lane> [<Spark A's name>|<Spark B's name>|both] [preflight|after|rehearsal]
#
# The third word picks what runs and names the record:
#   preflight  preflight.sh, saved as <date>-<spark>-preflight.md
#   after      preflight.sh again after an update, <date>-<spark>-after.md,
#              for the comparison
#   rehearsal  rehearse.sh: the lane played with its holds, no sudo, saved
#              as <date>-<spark>-<lane>-rehearsal.md (lane1 or lane2)
#
# groups.sh (the one list that sorts packages) is sent in front of each
# script. Read-only on the Sparks. The only files it writes are the records,
# on the machine it runs on.
#
# How each Spark is reached (the names and the address come from site.env):
#   Spark B: by name, from the operator machine.
#   Spark A: through Spark B, at the address B reaches A on (A_FROM_B, the
#            cable between the two). The Spark that is not being updated,
#            and the cable, are the back door to the one that is.

LANE=${1:-lane2}
WHICH=${2:-both}
KIND=${3:-preflight}
HERE=$(cd "$(dirname "$0")" && pwd)
[ -r "$HERE/site.env" ] || { echo "site.env is missing beside this script (copy site.env.example). Nothing ran."; exit 2; }
. "$HERE/site.env"
for v in SPARK_USER SPARK_A SPARK_B A_FROM_B; do
  [ -n "${!v:-}" ] || { echo "site.env does not set $v. Nothing ran."; exit 2; }
done
RECORDS=${RECORDS_DIR:-$HERE/update-records}
DAY=$(date +%F)
mkdir -p "$RECORDS"

case $KIND in
  preflight|after) SCRIPT=preflight.sh; NAME=$KIND ;;
  rehearsal)       SCRIPT=rehearse.sh;  NAME=$LANE-rehearsal ;;
  *) echo "third word: preflight, after or rehearsal"; exit 2 ;;
esac

SSH="ssh -o BatchMode=yes -o ConnectTimeout=10"

one() {
  local spark=$1 out="$RECORDS/$DAY-$1-$NAME.md"
  if [ "$spark" = "$SPARK_B" ]; then
    cat "$HERE/groups.sh" "$HERE/$SCRIPT" | $SSH "$SPARK_USER@$SPARK_B" "bash -s $LANE" > "$out"
  else
    cat "$HERE/groups.sh" "$HERE/$SCRIPT" | $SSH "$SPARK_USER@$SPARK_B" "ssh -o BatchMode=yes -o ConnectTimeout=10 $SPARK_USER@$A_FROM_B bash -s $LANE" > "$out"
  fi
  local rc=$?
  if [ $rc -ne 0 ] || [ ! -s "$out" ]; then
    echo "$spark: $KIND did not finish (ssh exit $rc). What came back is in $out."
    return 1
  fi
  echo "$spark: saved $out"
}

case $WHICH in
  both)    one "$SPARK_A"; one "$SPARK_B" ;;
  "$SPARK_A"|"$SPARK_B") one "$WHICH" ;;
  *) echo "which Spark? $SPARK_A, $SPARK_B or both"; exit 2 ;;
esac
