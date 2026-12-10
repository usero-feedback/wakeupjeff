#!/usr/bin/env zsh
# usage: zsh -f tests/run-indicator-tests.zsh <label>
# Builds the indicator, runs test instances against the shims and reads the hook files.
# Needs a logged-in GUI session (the instance puts a status item in the menu bar for a few seconds each).
LABEL="${1:?label}"
TESTS="${${(%):-%x}:A:h}"
ROOT="${TESTS:h}"
RUN="${WAKEUPJEFF_TEST_RUNS:-$HOME/scratch/wakeupjeff/runs}/ind-$LABEL"
rm -rf "$RUN"; mkdir -p "$RUN/tmp"
export HOME="$RUN/home"
CTL="$HOME/Library/Application Support/wakeupjeff/wakeupjeff-ctl.sh"
mkdir -p "${CTL:h}"; cp "$ROOT/wakeupjeff-ctl.sh" "$CTL"
export SHIM_DIR="$RUN/shim"
export WAKEUPJEFF_PMSET="$TESTS/shims/pmset"
export WAKEUPJEFF_SUDOERS_FILE="$RUN/sudoers-rule"
export WAKEUPJEFF_SUDO_BIN="$TESTS/shims/sudo"
export WAKEUPJEFF_LAUNCHCTL="$TESTS/shims/launchctl"
export WAKEUPJEFF_CTL="$CTL"
export WAKEUPJEFF_STATE="$RUN/state dir/state"
export WAKEUPJEFF_LOG="$RUN/log"
export WAKEUPJEFF_TEST_DIR="$RUN/hooks"
export WAKEUPJEFF_NO_TIMER_GRACE=3
export WAKEUPJEFF_DEADLINE_GRACE=2
export WAKEUPJEFF_ADMIN_TEST=1
export TMPDIR="$RUN/tmp"
export PATH="$TESTS/shims:$PATH"
BIN="$RUN/wakeupjeff-indicator"
HOOK="$WAKEUPJEFF_TEST_DIR"

pass=0 fail=0
check() { if eval "$2" >/dev/null 2>&1; then pass=$((pass+1)); print "PASS  $1"; else fail=$((fail+1)); print "FAIL  $1   [$2]"; fi }
waitfor() { # waitfor 'expr' [seconds]
  local end=$(( SECONDS + ${2:-12} ))
  while (( SECONDS < end )); do eval "$1" >/dev/null 2>&1 && return 0; sleep 0.2; done
  return 1
}
batt() {
  local src="'Battery Power'"; [[ $1 == AC ]] && src="'AC Power'"
  printf "Now drawing from %s\n -InternalBattery-0 (id=1)\t%s%%; discharging; 1:04 remaining present: true\n" "$src" "$2" >"$SHIM_DIR/batt"
}
sd() { cat "$SHIM_DIR/sleepdisabled"; }
title() { cat "$HOOK/title" 2>/dev/null; }
menu() { cat "$HOOK/menu" 2>/dev/null; }
logs() { cat "$WAKEUPJEFF_LOG" 2>/dev/null; }
ready() { menu | grep -q "^\[on\]    30 minutes"; }
cmd() { print -- "$1" >"$HOOK/cmd"; kill -USR1 $PID; }
PID=""
begin() {
  stop_instance
  rm -rf "$SHIM_DIR" "$HOOK" "${WAKEUPJEFF_STATE:h}" "$WAKEUPJEFF_LOG"
  mkdir -p "$SHIM_DIR" "$HOOK" "${WAKEUPJEFF_STATE:h}"
  : >"$WAKEUPJEFF_SUDOERS_FILE"
  echo 0 >"$SHIM_DIR/sleepdisabled"; batt Battery 60
}
launch() {
  "$BIN" 2>"$RUN/indicator.err" &
  PID=$!
  waitfor '[[ -s $HOOK/title && -s $HOOK/menu ]]' 15
}
stop_instance() { [[ -n $PID ]] && kill $PID 2>/dev/null; wait $PID 2>/dev/null; PID=""; }
trap stop_instance EXIT

print "== build"
swiftc -O -swift-version 5 "$ROOT/indicator/WakeUpJeffIndicator.swift" -o "$BIN" 2>&1 | head -20
check "indicator builds" '[[ -x $BIN ]]'

print "== normal"
begin; launch
check "hook files appear (needs a GUI session)" '[[ -s $HOOK/title ]]'
check "title is image []" 'waitfor "[[ \$(title) == \"image []\" ]]"'
check "presets enabled once rule and watcher known" 'waitfor "ready"'
check "one status line, then the choices" '[[ $(menu | head -3 | tr "\n" "|") == "[off] Normal sleep, so Jeff can nap|-----|[off] Keep awake with the lid closed|" ]]'
check "no Stop item" '! menu | grep -q "Stop"'
check "menu_open=false last line" '[[ $(menu | tail -1) == "menu_open=false" ]]'
check "rect file has four numbers" '[[ $(cat $HOOK/rect) =~ "^-?[0-9]+,-?[0-9]+,[0-9]+,[0-9]+$" ]]'
check "button.png written" '[[ -s $HOOK/button.png ]]'

print "== start 1"
cmd "start 1"
check "title becomes a countdown" 'waitfor "title | grep -Eq \"^image \[[0-9]+:[0-9]{2}:[0-9]{2}\]$\""'
check "SleepDisabled 1 via ctl, source=menu logged" '[[ $(sd) == 1 ]] && logs | grep -q "source=menu"'
check "Stop visible, header says change" 'waitfor "menu | grep -q \"^\[on\]  Stop$\" && menu | grep -q \"Change to\""'
read mode dl ar <"$WAKEUPJEFF_STATE"
check "status line says until when" 'menu | grep -Eq "^\[off\] Jeff is awake until $(date -r $dl +%H:%M)( [A-Z][a-z]{2})?, even with the lid closed$"'

print "== the icon follows the command straight away"
begin; launch
waitfor ready
late=0
for i in 1 2 3; do
  /bin/bash "$CTL" arm "$WAKEUPJEFF_LOG" "$WAKEUPJEFF_STATE" 600 10 >/dev/null 2>&1
  waitfor 'title | grep -q "\[0:"' 2 || late=$((late+1))
  /bin/bash "$CTL" off "$WAKEUPJEFF_LOG" "$WAKEUPJEFF_STATE" >/dev/null 2>&1
  waitfor '[[ $(title) == "image []" ]]' 2 || late=$((late+1))
done
check "shows every start and stop within 2 s ($late late)" '(( late == 0 ))'
check "no false warning on the way" '[[ ! -e $HOOK/notify ]]'

print "== deadline passes with no tick"
begin; launch
waitfor ready
/bin/bash "$CTL" arm "$WAKEUPJEFF_LOG" "$WAKEUPJEFF_STATE" 1 0.02 >/dev/null 2>&1
check "indicator reverts after the grace" 'waitfor "logs | grep -q \"REVERT reason=indicator_deadline\"" 20'
check "title back to normal" 'waitfor "[[ \$(title) == \"image []\" ]]" 10'

print "== SleepDisabled 1 that isn't ours"
begin; launch
waitfor ready
echo 1 >"$SHIM_DIR/sleepdisabled"; batt Battery 8
check "title AWAKE, no timer" 'waitfor "[[ \$(title) == \"image [AWAKE, no timer]\" ]]"'
check "menu says it isn't ours, offers Stop" 'menu | grep -q "Something else is keeping Jeff awake" && menu | grep -q "^\[on\]  Stop$"'
check "no claim that sleep comes back" '! menu | grep -Eq "Jeff is awake|returns|until"'
sleep 12
check "no revert and no notification, even on low battery" '[[ $(sd) == 1 && ! -e $HOOK/notify ]] && ! logs | grep -q REVERT'
cmd stop
check "Stop ends it" 'waitfor "[[ \$(sd) == 0 ]]"'
check "back to normal sleep" 'waitfor "menu | grep -q \"Normal sleep, so Jeff can nap\""'

print "== SleepDisabled 1, ours, with no state file"
begin; launch
: >"$WAKEUPJEFF_STATE.ours"; echo 1 >"$SHIM_DIR/sleepdisabled"
check "title AWAKE, no timer" 'waitfor "[[ \$(title) == \"image [AWAKE, no timer]\" ]]"'
check "menu says sleep comes back" 'waitfor "menu | grep -q \"no timer. Normal sleep returns within 3 s\""'
check "one notification" 'waitfor "[[ -s \$HOOK/notify ]]" && [[ $(wc -l <$HOOK/notify | tr -d " ") == 1 ]]'
check "reverts after the no-timer grace" 'waitfor "logs | grep -q \"REVERT reason=indicator_no_timer\"" 20'
check "sleep restored" '[[ $(sd) == 0 ]]'

print "== watcher not loaded"
begin; touch "$SHIM_DIR/nowatcher"; launch
check "setup line shown" 'waitfor "menu | grep -q \"run: wakeupjeff setup\""'
check "presets disabled" 'menu | grep -q "^\[off\]   30 minutes"'
now=$(date +%s); mkdir -p "${WAKEUPJEFF_STATE:h}"; echo "timed $((now+3600)) $now" >"$WAKEUPJEFF_STATE"; echo 1 >"$SHIM_DIR/sleepdisabled"
check "armed state treated as unserved" 'waitfor "[[ \$(title) == \"image [AWAKE, no timer]\" ]]"'

print "== rule missing"
begin; rm -f "$WAKEUPJEFF_SUDOERS_FILE"; touch "$SHIM_DIR/norule"; launch
check "setup line shown" 'waitfor "menu | grep -q \"run: wakeupjeff setup\""'
check "presets disabled" 'menu | grep -q "^\[off\]   30 minutes"'
now=$(date +%s); echo "timed $((now+3600)) $now" >"$WAKEUPJEFF_STATE"; echo 1 >"$SHIM_DIR/sleepdisabled"
check "no end time promised without the rule" 'waitfor "menu | grep -q \"Jeff is awake until you choose Stop\""'
cmd stop
check "stop goes through the admin path and restores 0" 'waitfor "logs | grep -q \"REVERT reason=off\"" 15 && [[ $(sd) == 0 ]]'
: >"$WAKEUPJEFF_STATE.ours"; echo 1 >"$SHIM_DIR/sleepdisabled"; rm -f "$HOOK/notify"
check "no claim that sleep comes back" 'waitfor "menu | grep -q \"no timer. Choose Stop to end it\""'
check "forced auto-revert fails once and shows the problem line" 'waitfor "menu | grep -q \"didn.t come back by itself. Choose Stop\"" 20'
sleep 6
check "failure notified once, sleep still 1" '[[ $(grep -c "didn.t come back by itself" $HOOK/notify) == 1 ]] && [[ $(sd) == 1 ]]'

print "== low battery while armed"
begin; launch
waitfor ready
/bin/bash "$CTL" arm "$WAKEUPJEFF_LOG" "$WAKEUPJEFF_STATE" 3600 60 >/dev/null 2>&1
batt Battery 8
check "reverts with low_battery" 'waitfor "logs | grep -q \"REVERT reason=low_battery charge=8%\"" 15'

print "== start on"
begin; launch
waitfor ready
cmd "start on"
check "title is infinity alone" 'waitfor "[[ \$(title) == \"image [∞]\" ]]"'

print "== state present, SleepDisabled 0"
begin; launch
now=$(date +%s); echo "timed $((now+600)) $now" >"$WAKEUPJEFF_STATE"
sleep 6
check "reads as normal sleep, nothing to stop" '[[ $(title) == "image []" ]] && menu | grep -q "Normal sleep, so Jeff can nap" && ! menu | grep -q Stop'

print "== pmset gives no SleepDisabled line"
begin; touch "$SHIM_DIR/nosd"; launch
check "title ? and menu says it can't read it" 'waitfor "[[ \$(title) == \"image [?]\" ]]" && waitfor "menu | grep -q \"read this Mac.s sleep setting\""'
sleep 1
check "no revert" '! logs | grep -q REVERT'

print "== second instance, quit"
begin; launch
"$BIN" 2>/dev/null; rc2=$?
check "second instance on the same state path exits 0 at once" '(( rc2 == 0 ))'
cmd quit
wait $PID; rcq=$?; PID=""
check "quit exits 0" '(( rcq == 0 ))'

print "== quit while armed"
arm30() {
  begin; launch
  waitfor 'menu | grep -q "^\[on\]    30 minutes"'
  cmd "start 30"
  waitfor 'menu | grep -q "Stop and quit"'
}
arm30
check "armed, and Quit says it stops first" '[[ $(sd) == 1 ]] && menu | grep -q "^\[on\]  Stop and quit Wake Up Jeff"'
cmd quit; wait $PID; rcq=$?; PID=""
check "quit restores sleep, then exits 0" '(( rcq == 0 )) && [[ $(sd) == 0 && ! -e $WAKEUPJEFF_STATE ]] && logs | grep -q "REVERT reason=off"'
arm30; touch "$SHIM_DIR/refuse"; cmd quit
check "restore fails: stays open and shows the problem" 'waitfor "menu | grep -q \"Couldn.t quit\"" 15 && kill -0 $PID && [[ $(sd) == 1 && -e $WAKEUPJEFF_STATE ]]'
check "restore fails: notifies" 'grep -q "Couldn.t quit" $HOOK/notify'
arm30; touch "$SHIM_DIR/fight"; cmd quit
check "sleep still off after the restore: stays open" 'waitfor "menu | grep -q \"Couldn.t quit: something else is keeping Jeff awake\"" 15 && kill -0 $PID'
cmd quit; wait $PID; rcq=$?; PID=""
check "now it isn't ours, so a second quit works" '(( rcq == 0 )) && [[ $(sd) == 1 ]]'
for sig in KILL TERM; do
  arm30; kill -$sig $PID; wait $PID; rcq=$?; PID=""
  check "$sig keeps the arm, exits non-zero" '(( rcq != 0 )) && [[ $(sd) == 1 && -e $WAKEUPJEFF_STATE ]] && ! logs | grep -q REVERT'
done

print "== logout, restart or shutdown"
arm30; cmd logout
check "ours: sleep comes back first" 'waitfor "logs | grep -q \"REVERT reason=logout sleep_disabled=0\"" 8 && [[ $(sd) == 0 && ! -e $WAKEUPJEFF_STATE ]]'
check "a cancelled logout leaves the icon running" 'waitfor "[[ \$(title) == \"image []\" ]]" && kill -0 $PID'
begin; launch; waitfor ready
echo 1 >"$SHIM_DIR/sleepdisabled"; cmd logout; sleep 2
check "not ours: left alone" '[[ $(sd) == 1 ]] && ! logs | grep -q REVERT'

print "== failed start"
begin; launch; waitfor ready
batt Battery 8; cmd "click 30 minutes"
check "says so without opening the menu" 'waitfor "grep -q \"Couldn.t start: the battery is at 8%\" \$HOOK/notify"'
check "and in the menu" 'waitfor "menu | grep -q \"Couldn.t start: the battery is at 8%\""'
cmd open; waitfor 'menu | grep -q menu_open=true'
check "still there while the menu is open" 'menu | grep -q "Couldn.t start"'
cmd close
check "gone once seen" 'waitfor "! menu | grep -q \"Couldn.t start\"" 5'
cmd "start 30"; waitfor 'menu | grep -q "Couldn.t start"'
batt Battery 60; /bin/bash "$CTL" on "$WAKEUPJEFF_LOG" "$WAKEUPJEFF_STATE" >/dev/null 2>&1
check "gone once a start works, even unseen" 'waitfor "menu | grep -q \"^\[on\]  Stop$\"" && ! menu | grep -q "Couldn.t start"'
cmd "click Stop"
check "Stop works in the row the error was in" 'waitfor "[[ \$(sd) == 0 ]]"'

print "== soon after starting"
arm30; cmd stop; waitfor '[[ $(sd) == 0 ]]'; sleep 5
check "stopping straight away isn't a failed start" '! menu | grep -q "Couldn.t start" && [[ ! -e $HOOK/notify ]]'
arm30; echo 0 >"$SHIM_DIR/sleepdisabled"
check "something else restoring sleep is, and says so" 'waitfor "grep -q \"Couldn.t start\" \$HOOK/notify" 8 && waitfor "menu | grep -q \"Couldn.t start\""'
sleep 6
check "and stays until seen" 'menu | grep -q "Couldn.t start"'

print ""
print "$pass passed, $fail failed"
(( fail == 0 ))
