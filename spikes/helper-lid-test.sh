#!/bin/bash
# Lid-closed test driven by the installed Overnight root helper (no manual pmset, no sudo).
#
#   spikes/helper-lid-test.sh [path/to/Overnight.app]
#
# Needs: the charger plugged in, and the helper installed (Overnight helper install).
# Spoken cues tell you when to close and open the lid. Logs every 5 s to
# ~/overnight-spike-results/, then prints a verdict. Normal sleep is restored at the end,
# and by the helper's watchdog within ~90 s even if this script is killed.

set -uo pipefail

app="${1:-$(cd "$(dirname "$0")/.." && pwd)/build/Overnight.app}"
overnight="$app/Contents/MacOS/Overnight"
total=200          # seconds of keep-awake
close_at=15        # say "close the lid" at this second
open_at=135        # say "open the lid" at this second

pmset -g batt | grep -q "AC Power" || { echo "Plug in the charger first."; exit 1; }
"$overnight" helper status | grep -q "installed and enabled" || { echo "Helper not installed: $overnight helper install"; exit 1; }

mkdir -p ~/overnight-spike-results
log=~/overnight-spike-results/helper-lid-$(date +%Y%m%d-%H%M%S).log
echo "epoch time lid power sleepDisabled net" > "$log"

"$overnight" keep-awake "$total" > "$log.app" 2>&1 &
app_pid=$!
trap 'kill $app_pid 2>/dev/null' EXIT

start=$(date +%s)
said_close=0; said_open=0
while kill -0 $app_pid 2>/dev/null; do
    now=$(date +%s); t=$(( now - start ))
    if [ $said_close = 0 ] && [ $t -ge $close_at ]; then say "Close the lid now" & said_close=1; fi
    if [ $said_open = 0 ] && [ $t -ge $open_at ]; then say "Open the lid now" & said_open=1; fi
    lid=$(ioreg -r -k AppleClamshellState -d 1 | awk -F'= ' '/"AppleClamshellState"/{print ($2=="Yes")?"closed":"open"; exit}')
    power=$(pmset -g batt | grep -q "AC Power" && echo ac || echo battery)
    disabled=$(pmset -g | awk '/SleepDisabled/{print $2}')
    net=$(curl -s -m 3 -o /dev/null -w "%{http_code}" https://api.telegram.org >/dev/null 2>&1 && echo online || echo OFFLINE)
    echo "$now $(date +%H:%M:%S) $lid $power $disabled $net" >> "$log"
    sleep 5
done
wait $app_pid
sleep 6   # let the helper's tick settle
after=$(pmset -g | awk '/SleepDisabled/{print $2}')

closed=$(awk '$3=="closed"' "$log" | wc -l | tr -d ' ')
gap=$(awk 'NR>2{g=$1-p; if(g>m)m=g} NR>1{p=$1} END{print m+0}' "$log")
online_closed=$(awk '$3=="closed" && $6=="online"' "$log" | wc -l | tr -d ' ')
echo "Log: $log"
echo "Closed-lid ticks: $closed (online: $online_closed), longest gap: ${gap}s, SleepDisabled after: $after"
if [ "$closed" -ge 6 ] && [ "$gap" -le 15 ] && [ "$after" = "0" ]; then
    echo "VERDICT: PASS"
else
    echo "VERDICT: FAIL"
fi
