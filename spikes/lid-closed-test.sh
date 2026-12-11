#!/bin/bash
# Spike: does `pmset disablesleep 1` keep this Mac running with the lid closed?
#
# Two phases, each logging a tick every 5 s (time, lid state, network):
#   A. CONTROL     – normal settings. Close the lid ~60 s → expect a gap (Mac slept).
#   B. EXPERIMENT  – sleep disabled. Close the lid ~90 s → expect NO gap.
# Sleep is ALWAYS re-enabled at the end, on Ctrl+C, or on any error.
#
# Usage:   ./lid-closed-test.sh            real test (needs charger + your password)
#          ./lid-closed-test.sh --dry-run  10 s check, no sudo, no settings changed

set -u
DRY_RUN=0; [[ "${1:-}" == "--dry-run" ]] && DRY_RUN=1

OUT_DIR="$HOME/overnight-spike-results"
mkdir -p "$OUT_DIR"
STAMP=$(date +%Y%m%d-%H%M%S)
LOG="$OUT_DIR/lid-test-$STAMP.log"
TICK=5

say_both() { echo "$*"; say "$*" 2>/dev/null & }
lid_state() { ioreg -r -k AppleClamshellState -d 1 | awk -F'= ' '/"AppleClamshellState"/{print ($2=="Yes")?"CLOSED":"open"; exit}'; }
power_source() { pmset -g batt | head -1 | grep -q "AC Power" && echo AC || echo BATTERY; }
battery_pct() { pmset -g batt | grep -o '[0-9]*%' | head -1; }
sleep_disabled() { pmset -g | awk '/SleepDisabled/{print $2}'; }
online() { curl -s -o /dev/null --max-time 3 -w '%{http_code}' https://api.telegram.org >/dev/null 2>&1 && echo online || echo OFFLINE; }

# ---------- safety: always restore normal sleep ----------
restore() {
    if [[ $DRY_RUN -eq 0 && "$(sleep_disabled)" != "0" ]]; then
        sudo pmset -a disablesleep 0 && echo "✅ Normal sleep restored (SleepDisabled = $(sleep_disabled))"
    fi
    [[ -n "${KEEPALIVE_PID:-}" ]] && kill "$KEEPALIVE_PID" 2>/dev/null
}
trap 'restore; exit 130' INT TERM
trap 'restore' EXIT

# Logs one line every TICK seconds for $1 seconds, tagged with phase $2.
run_phase() {
    local duration=$1 phase=$2 end=$(( $(date +%s) + $1 ))
    while (( $(date +%s) < end )); do
        printf '%s %s phase=%s lid=%s power=%s batt=%s net=%s sleepDisabled=%s\n' \
            "$(date +%s)" "$(date +%H:%M:%S)" "$phase" "$(lid_state)" "$(power_source)" \
            "$(battery_pct)" "$(online)" "$(sleep_disabled)" | tee -a "$LOG"
        sleep $TICK
    done
}

# Largest gap between consecutive ticks in a phase. ~5 s = stayed awake; much bigger = slept.
max_gap() {
    awk -v p="phase=$1" '$3==p { if (prev) { g=$1-prev; if (g>m) m=g } prev=$1 } END { print m+0 }' "$LOG"
}
closed_ticks() { grep -c "phase=$1 lid=CLOSED" "$LOG"; }

# ---------- pre-flight ----------
echo "Overnight lid-closed spike — $(sysctl -n hw.model), macOS $(sw_vers -productVersion)"
echo "Log: $LOG"
echo "Now: lid=$(lid_state) power=$(power_source) batt=$(battery_pct) SleepDisabled=$(sleep_disabled)"

if [[ $DRY_RUN -eq 1 ]]; then
    echo; echo "DRY RUN: logging for 10 s, changing nothing."
    run_phase 10 dry
    echo "Max gap: $(max_gap dry)s (expect ~$TICK s). Dry run OK."
    exit 0
fi

if [[ "$(power_source)" != "AC" ]]; then
    echo "❌ Plug in the charger first. This test only runs on AC power."; exit 1
fi
if [[ "$(sleep_disabled)" != "0" ]]; then
    echo "⚠️  SleepDisabled is already 1. It will be set back to 0 when this script ends."
fi

echo
echo "This needs your password once (for pmset). Nothing else is changed."
sudo -v || { echo "❌ sudo failed"; exit 1; }
( while true; do sudo -n true; sleep 30; done ) 2>/dev/null &   # keep sudo alive during the test
KEEPALIVE_PID=$!

# ---------- phase A: control ----------
echo
echo "=== PHASE A (control): normal sleep. ==="
echo "When you hear 'close the lid', close it. Open it again after about 60 seconds."
sleep 3; say_both "Phase A. Close the lid now."
run_phase 75 A
say_both "Phase A done. Keep the lid open."
sleep 5

# ---------- phase B: experiment ----------
echo
echo "=== PHASE B (experiment): sleep disabled. ==="
sudo pmset -a disablesleep 1
echo "SleepDisabled = $(sleep_disabled)"
echo "When you hear 'close the lid', close it. If it works, you'll HEAR 'open the lid' with the lid closed."
sleep 3; say_both "Phase B. Close the lid now."
run_phase 90 B
say_both "Phase B finished. Open the lid."
sleep 15   # give time to open the lid

restore
trap - EXIT

# ---------- verdict ----------
GAP_A=$(max_gap A); GAP_B=$(max_gap B)
CLOSED_A=$(closed_ticks A); CLOSED_B=$(closed_ticks B)
{
echo
echo "================ RESULTS ================"
echo "Phase A (normal):         max gap ${GAP_A}s, ticks with lid closed: ${CLOSED_A}"
echo "Phase B (sleep disabled): max gap ${GAP_B}s, ticks with lid closed: ${CLOSED_B}"
if (( GAP_A > 20 )); then echo "✔ Control: the Mac slept with the lid closed (as expected)."
else echo "? Control: no sleep detected in phase A (lid closed long enough?)."; fi
if (( CLOSED_B >= 6 && GAP_B <= 15 )); then echo "✅ PASS: the Mac stayed awake with the lid closed."
elif (( CLOSED_B < 6 )); then echo "? INCONCLUSIVE: lid was closed for too few ticks in phase B."
else echo "❌ FAIL: the Mac slept in phase B despite SleepDisabled=1."; fi
echo "Final SleepDisabled = $(sleep_disabled) (must be 0)"
echo "Full log: $LOG"
} | tee -a "$LOG"
