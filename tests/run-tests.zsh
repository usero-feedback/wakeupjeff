#!/usr/bin/env zsh
# usage: zsh -f tests/run-tests.zsh <path to wakeupjeff.zsh> <label>
# Everything runs in a throwaway HOME with shim pmset/sudo/launchctl first on PATH.
zmodload zsh/datetime
FUNC="${1:?path to wakeupjeff.zsh}"
LABEL="${2:?label}"
TESTS="${${(%):-%x}:A:h}"
ROOT="${TESTS:h}"
CTL="$ROOT/wakeupjeff-ctl.sh"
RUN="${WAKEUPJEFF_TEST_RUNS:-$HOME/scratch/wakeupjeff/runs}/$LABEL"
REAL_HOME="$HOME"
rm -rf "$RUN"; mkdir -p "$RUN/home"
export HOME="$RUN/home"
export SHIM_DIR="$RUN/shim"
export WAKEUPJEFF_PMSET="$TESTS/shims/pmset"
export WAKEUPJEFF_SUDOERS_FILE="$RUN/sudoers.d/wakeupjeff-$(id -u)"
export WAKEUPJEFF_SUDO_BIN="$TESTS/shims/sudo"
export WAKEUPJEFF_LAUNCHCTL="$TESTS/shims/launchctl"
export TMPDIR="$RUN/tmp"; mkdir -p "$TMPDIR"
export PATH="$TESTS/shims:$PATH"
unset WAKEUPJEFF_NOW WAKEUPJEFF_STATE WAKEUPJEFF_LOG WAKEUPJEFF_SUDO WAKEUPJEFF_CTL SUDO_USER
STATE="$HOME/Library/Application Support/wakeupjeff/state"
WATCHER_CTL="${STATE:h}/wakeupjeff-ctl.sh"
LOG="$HOME/Library/Logs/wakeupjeff.log"
source "$FUNC"
for t in sudo launchctl; do
  [[ $(command -v $t) == "$TESTS/shims/$t" ]] || { print -u2 "the $t shim isn't first on PATH, stopping"; exit 1; }
done

pass=0 fail=0
check() { # check "description" 'shell expression'
  if eval "$2" >/dev/null 2>&1; then pass=$((pass+1)); print "PASS  $1"; else fail=$((fail+1)); print "FAIL  $1   [$2]"; fi
}
reset() {
  rm -rf "$SHIM_DIR" "$HOME/Library" "$RUN/with space" "${WAKEUPJEFF_SUDOERS_FILE:h}"
  mkdir -p "$SHIM_DIR" "${WAKEUPJEFF_SUDOERS_FILE:h}" "${WATCHER_CTL:h}"
  cp "$CTL" "$WATCHER_CTL"
  : >"$WAKEUPJEFF_SUDOERS_FILE"
  unset WAKEUPJEFF_NOW WAKEUPJEFF_STATE WAKEUPJEFF_LOG WAKEUPJEFF_SUDO WAKEUPJEFF_ADMIN_TEST WAKEUPJEFF_LOCK_WAIT
  batt Battery 60
  echo 0 >"$SHIM_DIR/sleepdisabled"
}
batt() { # batt Battery|AC PCT
  local src="'Battery Power'" st=discharging
  [[ $1 == AC ]] && { src="'AC Power'"; st=charging; }
  printf "Now drawing from %s\n -InternalBattery-0 (id=1)\t%s%%; %s; 1:04 remaining present: true\n" "$src" "$2" "$st" >"$SHIM_DIR/batt"
}
sd() { cat "$SHIM_DIR/sleepdisabled"; }
nlines() { [[ -e $1 ]] && wc -l <"$1" | tr -d ' ' || echo 0; }
sudo_n() { nlines "$SHIM_DIR/sudo-n.calls"; }
sudo_pw() { nlines "$SHIM_DIR/sudo-pw.calls"; }
kicks() { local n; n=$(grep -c kickstart "$SHIM_DIR/launchctl.calls" 2>/dev/null); echo "${n:-0}"; }
logcount() { grep -c -- "$1" "$LOG" 2>/dev/null || true; }
tick() { /bin/bash "$CTL" tick "${WAKEUPJEFF_LOG:-$LOG}" "${WAKEUPJEFF_STATE:-$STATE}"; }
ctl() { local a=$1; shift; /bin/bash "$CTL" "$a" "${WAKEUPJEFF_LOG:-$LOG}" "${WAKEUPJEFF_STATE:-$STATE}" "$@"; }
BASE=1900000000

print "== 0 status before any arm"
reset
out=$(wakeupjeff status 2>&1)
check "status has no 'No such file'" '[[ $out != *"No such file"* ]]'
check "status says normal sleep, no timer" '[[ $out == "Normal sleep, so Jeff can nap."* ]]'
check "status asks for nothing when setup is in place" '[[ $out != *"Setup isn"* ]]'
touch "$SHIM_DIR/nowatcher"
check "status asks for setup without the watcher" '[[ $(wakeupjeff status 2>&1) == *"Setup isn"*"Run: wakeupjeff setup"* ]]'
rm "$SHIM_DIR/nowatcher" "$WAKEUPJEFF_SUDOERS_FILE"
check "status asks for setup without the rule" '[[ $(wakeupjeff status 2>&1) == *"Setup isn"*"Run: wakeupjeff setup"* ]]'

print "== 1 wakeupjeff 0.05"
reset
out=$(wakeupjeff 0.05 2>&1); rc=$?
read mode dl ar <"$STATE"
check "rc 0" '(( rc == 0 ))'
check "SleepDisabled 1" '[[ $(sd) == 1 ]]'
check "no password prompt" '(( $(sudo_pw) == 0 ))'
check "pmset 1 went through sudo -n" 'grep -q "disablesleep 1" "$SHIM_DIR/sudo-n.calls"'
check "state is timed with 3 s span" '[[ $mode == timed ]] && (( dl - ar == 3 ))'
check "log ARM line full format" 'grep -Eq "^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9:]{8} [A-Z0-9+-]+ ARM mins=0\.05 revert_at=[0-9T:-]+ power=Battery charge=60% source=cli$" "$LOG"'
check "message shows until HH:MM Day (0.05 min)" '[[ $out =~ "until [0-9][0-9]:[0-9][0-9] [A-Z][a-z][a-z] \(0\.05 min\)" ]]'
check "no leftover ctl process" '! pgrep -u "$(id -un)" -f wakeupjeff-ctl.sh'
check "state owned by user" '[[ $(stat -f %Su "$STATE") == $(id -un) ]]'
check "log owned by user" '[[ $(stat -f %Su "$LOG") == $(id -un) ]]'
check "indicator kickstarted once" '(( $(kicks) == 1 ))'

print "== 2 ticks around the deadline"
reset
export WAKEUPJEFF_NOW=$BASE
wakeupjeff 0.05 >/dev/null 2>&1
WAKEUPJEFF_NOW=$((BASE+1)) tick
check "before deadline still 1" '[[ $(sd) == 1 ]]'
check "before deadline no REVERT" '(( $(logcount REVERT) == 0 ))'
WAKEUPJEFF_NOW=$((BASE+4)) tick; WAKEUPJEFF_NOW=$((BASE+5)) tick
check "after deadline 0" '[[ $(sd) == 0 ]]'
check "exactly one REVERT timer" '(( $(logcount "REVERT reason=timer sleep_disabled=0") == 1 ))'
check "state gone" '[[ ! -e $STATE ]]'
check "revert via sudo -n, no prompt" 'grep -q "disablesleep 0" "$SHIM_DIR/sudo-n.calls" && (( $(sudo_pw) == 0 ))'

print "== 3 re-arm replaces"
reset
export WAKEUPJEFF_NOW=$BASE
wakeupjeff 0.05 >/dev/null 2>&1
WAKEUPJEFF_NOW=$((BASE+1)) wakeupjeff 1 >/dev/null 2>&1
check "REPLACED logged once" '(( $(logcount "REPLACED previous=timed revert_at=") == 1 ))'
WAKEUPJEFF_NOW=$((BASE+4)) tick
check "tick past first deadline leaves it armed" '[[ $(sd) == 1 && -e $STATE ]]'
WAKEUPJEFF_NOW=$((BASE+70)) tick
check "tick past second deadline reverts" '[[ $(sd) == 0 ]]'
check "exactly one REVERT" '(( $(logcount "REVERT reason=timer") == 1 ))'

print "== 4 off"
reset
wakeupjeff 5 >/dev/null 2>&1
out=$(wakeupjeff off 2>&1)
check "off restores 0" '[[ $(sd) == 0 ]]'
check "off no prompt" '(( $(sudo_pw) == 0 ))'
check "state gone" '[[ ! -e $STATE ]]'
check "REVERT reason=off logged" '(( $(logcount "REVERT reason=off sleep_disabled=0") == 1 ))'
check "off message" '[[ $out == *"Normal sleep is back"* ]]'
n=$(nlines "$LOG"); tick
check "later tick logs nothing" '(( $(nlines "$LOG") == n ))'

print "== 5 status while armed"
reset
wakeupjeff 5 >/dev/null 2>&1
for i in 1 2 3 4 5 6 7; do echo "2026-01-01 00:00:0$i UTC filler $i" >>"$LOG"; done
a=$(sudo_n); b=$(sudo_pw)
out=$(wakeupjeff status 2>&1)
check "status made no sudo calls" '(( $(sudo_n) == a && $(sudo_pw) == b ))'
check "status says awake with the lid closed" '[[ $out == "Jeff is awake"*"even with the lid closed"* ]]'
read mode dl ar <"$STATE"
check "status says until when" '[[ $out == *"awake until $(LC_ALL=C /bin/date -r $dl "+%H:%M %a %d %b")"* ]]'
check "status asks for nothing when setup is in place" '[[ $out != *"Setup isn"* ]]'
check "status shows 10% floor" '[[ $out == *"On battery he can sleep again at 10%"* ]]'
check "status last 5 log lines match tail" '[[ $(print -r -- "$out" | tail -n 5) == $(tail -n 5 "$LOG") ]]'

print "== 6 bad input"
reset
a=$(sudo_n)
wakeupjeff abc >/dev/null 2>&1; rc=$?
check "abc non-zero" '(( rc != 0 ))'
check "abc no sudo" '(( $(sudo_n) == a && $(sudo_pw) == 0 ))'

print "== 7 2000 without a terminal"
reset
out=$(wakeupjeff 2000 </dev/null 2>&1); rc=$?
want=$(LC_ALL=C /bin/date -r $(( EPOCHSECONDS + 120000 )) '+%a %H:%M')
want2=$(LC_ALL=C /bin/date -r $(( EPOCHSECONDS + 120060 )) '+%a %H:%M')
check "refused rc 2" '(( rc == 2 ))'
check "still 0, no sudo" '[[ $(sd) == 0 ]] && (( $(sudo_n) == 0 ))'
check "message has 2000 min = 33h20m, until" '[[ $out == *"2000 min = 33h20m, until"* ]]'
check "message has right day and time" '[[ $out == *"$want"* || $out == *"$want2"* ]]'
check "message ends with the exact retry command" '[[ $out == *" wakeupjeff -y 2000" ]]'

print "== 8 2000 on a pseudo-terminal"
for ans in "" n y; do
  reset
  out=$( { sleep 1; print -- "$ans"; sleep 1; } | script -q /dev/null zsh -f -c "source '$FUNC'; wakeupjeff 2000" 2>&1 | tr -d '\r')
  if [[ $ans == y ]]; then
    check "pty prompt text" '[[ $out =~ "Really\? \[y/N\]" && $out =~ "2000 min = 33h20m, until [A-Z][a-z][a-z] [0-9][0-9]:[0-9][0-9]" ]]'
    check "pty y arms" '[[ $(sd) == 1 ]] && (( $(logcount "ARM mins=2000") == 1 ))'
  else
    check "pty answer '$ans' not armed" '[[ $(sd) == 0 ]] && (( $(logcount "ARM ") == 0 )) && [[ $out == *"not started."* ]]'
  fi
done

print "== 9 -y and 240"
reset; wakeupjeff -y 2000 >/dev/null 2>&1 </dev/null
check "-y 2000 arms" '[[ $(sd) == 1 ]]'
reset; wakeupjeff 240 >/dev/null 2>&1 </dev/null
check "240 arms with no question" '[[ $(sd) == 1 ]]'
reset; wakeupjeff 240.5 >/dev/null 2>&1 </dev/null
check "240.5 asks (refuses without tty)" '[[ $(sd) == 0 ]]'

print "== 10 indicator start only on a successful arm"
reset
wakeupjeff off >/dev/null 2>&1; wakeupjeff status >/dev/null 2>&1; wakeupjeff abc >/dev/null 2>&1
batt Battery 8; wakeupjeff 5 >/dev/null 2>&1
check "no kickstart for off/status/bad/refused" '(( $(kicks) == 0 ))'

print "== 11 wakeupjeff on"
reset
export WAKEUPJEFF_NOW=$BASE
out=$(wakeupjeff on 2>&1)
check "on arms" '[[ $(sd) == 1 ]]'
check "ARM indefinite line" 'grep -Eq "ARM mode=indefinite power=Battery charge=60% source=cli$" "$LOG"'
check "state indefinite 0 now" '[[ $(<"$STATE") == "indefinite 0 $BASE" ]]'
check "message mentions indefinitely and off" '[[ $out == *"indefinitely"* && $out == *"wakeupjeff off"* && $out == *"10%"* ]]'
check "kickstart called" '(( $(kicks) == 1 ))'
WAKEUPJEFF_NOW=$((BASE+100000)) tick
check "tick leaves indefinite armed" '[[ $(sd) == 1 && -e $STATE ]]'
check "status shows indefinitely since" '[[ $(wakeupjeff status 2>&1) == *"awake indefinitely (since $(LC_ALL=C /bin/date -r $BASE "+%H:%M %a %d %b"))"* ]]'

print "== 12 low battery ticks"
reset; wakeupjeff on >/dev/null 2>&1; batt AC 5; tick
check "AC at 5% no revert" '[[ $(sd) == 1 ]]'
batt Battery 11; tick
check "11% battery no revert" '[[ $(sd) == 1 ]]'
batt Battery 10; tick
check "10% indefinite reverts" '[[ $(sd) == 0 && ! -e $STATE ]] && (( $(logcount "REVERT reason=low_battery charge=10% sleep_disabled=0") == 1 ))'
reset; wakeupjeff 30 >/dev/null 2>&1; batt Battery 9; tick
check "timed at 9% reverts with 9%" '(( $(logcount "REVERT reason=low_battery charge=9% sleep_disabled=0") == 1 ))'
reset; wakeupjeff on >/dev/null 2>&1; printf "Now drawing from '%s'\n -InternalBattery-0 (id=1)\tfinishing; discharging\n" "Battery Power" >"$SHIM_DIR/batt"; tick
check "unknown charge never low" '[[ $(sd) == 1 ]]'

print "== 13 low battery arm"
reset; batt Battery 8
wakeupjeff 5 >/dev/null 2>&1; wakeupjeff on >/dev/null 2>&1
check "refused: still 0, no state, no ARM" '[[ $(sd) == 0 && ! -e $STATE ]] && (( $(logcount "ARM ") == 0 ))'
check "REFUSED logged" '(( $(logcount "REFUSED reason=low_battery charge=8%") == 2 ))'

print "== 14 caller killed"
reset; export WAKEUPJEFF_NOW=$BASE
perl -MPOSIX -e 'POSIX::setsid(); exec @ARGV' zsh -f -c "source '$FUNC'; wakeupjeff 0.05" >/dev/null 2>&1 &
kp=$!; wait $kp; kill -KILL -- -$kp 2>/dev/null
check "still armed with state file" '[[ $(sd) == 1 && -e $STATE ]]'
WAKEUPJEFF_NOW=$((BASE+10)) tick
check "tick past deadline reverts" '[[ $(sd) == 0 ]]'

print "== 15 no sudoers rule"
reset; rm -f "$WAKEUPJEFF_SUDOERS_FILE"; touch "$SHIM_DIR/norule"; export WAKEUPJEFF_NOW=$BASE
out=$(wakeupjeff 5 2>&1); out2=$(wakeupjeff on 2>&1)
check "normal arms refused" '[[ $(sd) == 0 && ! -e $STATE ]] && (( $(logcount "ARM ") == 0 ))'
check "message says why and how to fix it" '[[ $out == *"not set up yet"*"wakeupjeff setup"* ]]'
check "refusing asks for no password" '(( $(sudo_pw) == 0 ))'
rm "$SHIM_DIR/norule"; wakeupjeff 0.05 >/dev/null 2>&1; touch "$SHIM_DIR/norule"
WAKEUPJEFF_NOW=$((BASE+10)) tick; WAKEUPJEFF_NOW=$((BASE+40)) tick
check "two ticks: still 1, one REVERT_FAILED, no REVERT" '[[ $(sd) == 1 ]] && (( $(logcount "REVERT_FAILED reason=timer") == 1 )) && (( $(logcount "] REVERT ") == 0 )) && (( $(grep -c " REVERT reason" "$LOG") == 0 ))'
p=$(sudo_pw)
wakeupjeff off >/dev/null 2>&1
check "off asks once, restores 0" '(( $(sudo_pw) == p + 1 )) && [[ $(sd) == 0 ]]'
check "REVERT reason=off logged" '(( $(logcount "REVERT reason=off") == 1 ))'

print "== 16 watcher not loaded"
reset; touch "$SHIM_DIR/nowatcher"
out=$(wakeupjeff 5 2>&1)
check "refused, names the fix" '[[ $(sd) == 0 && ! -e $STATE && $out == *"running. Run: wakeupjeff setup"* ]]'

print "== 17 revert entry point"
reset; wakeupjeff 5 >/dev/null 2>&1
ctl revert indicator_deadline
check "revert gives 0, state gone, logged" '[[ $(sd) == 0 && ! -e $STATE ]] && (( $(logcount "REVERT reason=indicator_deadline sleep_disabled=0") == 1 ))'

print "== 18 check-rule"
reset; sn=$(sudo_n)
ctl check-rule; rc1=$?
rm -f "$WAKEUPJEFF_SUDOERS_FILE"; ctl check-rule; rc2=$?
check "check-rule 0 present, 4 absent" '(( rc1 == 0 && rc2 == 4 ))'
check "check-rule makes no sudo call" '(( $(sudo_n) == sn && $(sudo_pw) == 0 ))'

print "== 19 install-sudoers --check"
out=$(/bin/bash "$ROOT/install-sudoers.sh" --check 2>&1); rc=$?
me=$(id -un)
check "exit 0" '(( rc == 0 ))'
check "prints exact rule" '[[ $out == *"  $me ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1"* ]]'
check "says the rule is valid" '[[ $out == *"Checked: the rule is valid."* ]]'
check "rule file is this account's, and the one the control script looks for" '[[ $out == *"It goes in /etc/sudoers.d/wakeupjeff-$(id -u):"* ]] && grep -q ":-/etc/sudoers.d/wakeupjeff-\$(/usr/bin/id -u)}" "$CTL"'

print "== 20 hostile user name"
mkdir -p "$RUN/hostile"; print -l '#!/bin/bash' '[ "$1" = -un ] && { echo "$FAKE_USER"; exit; }' 'exec /usr/bin/id "$@"' >"$RUN/hostile/id"; chmod +x "$RUN/hostile/id"
out=$(FAKE_USER='x ALL=(ALL) NOPASSWD: ALL #' PATH="$RUN/hostile:$PATH" /bin/bash "$ROOT/install-sudoers.sh" --check 2>&1); rc=$?
check "refused" '(( rc != 0 )) && [[ $out == *"Refusing"* && $out != *"It goes in"* && $out != *"is valid"* ]]'
out=$(FAKE_USER=root PATH="$RUN/hostile:$PATH" /bin/bash "$ROOT/install-sudoers.sh" --check 2>&1); rc=$?
check "root refused" '(( rc != 0 )) && [[ $out == *"Refusing"* ]]'

print "== 21 install-sudoers as you"
reset; RULES="${WAKEUPJEFF_SUDOERS_FILE:h}"
echo theirs >"$RULES/wakeupjeff-999"
setup_rule() { rm -f "$SHIM_DIR"/*.calls(N) "$WAKEUPJEFF_SUDOERS_FILE"; touch "$SHIM_DIR/norule"; out=$(/bin/bash "$ROOT/install-sudoers.sh" 2>&1); rc=$?; }
setup_rule
check "installs the exact rule" '(( rc == 0 )) && [[ $(tail -1 "$WAKEUPJEFF_SUDOERS_FILE") == "$me ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1" ]]'
check "one password, and root only runs parts of macOS" '(( $(sudo_pw) == 1 && $(nlines "$SHIM_DIR/sudo.calls") >= 5 )) && ! grep -Evq "^/(usr/)?s?bin/" "$SHIM_DIR/sudo.calls" && ! grep -Eq "bash|$REAL_HOME" "$SHIM_DIR/sudo.calls"'
check "staged under a name sudo skips, checked, moved, then checked in full" '[[ $(tail -2 "$SHIM_DIR/sudo.calls" | tr "\n" "|") == "/bin/mv -f /etc/sudoers.d/.wakeupjeff-$UID.new /etc/sudoers.d/wakeupjeff-$UID|/usr/sbin/visudo -c|" ]] && grep -q "^/usr/sbin/visudo -cf /etc/sudoers.d/.wakeupjeff" "$SHIM_DIR/sudo.calls"'
touch "$SHIM_DIR/badstage"; setup_rule; rm "$SHIM_DIR/badstage"
check "staged rule fails: nothing installed or left behind" '(( rc != 0 )) && [[ $(ls -A "$RULES") == wakeupjeff-999 && $out == *"nothing was installed"* ]]'
touch "$SHIM_DIR/badrule"; setup_rule; rm "$SHIM_DIR/badrule"
check "full check fails: rolled back" '(( rc != 0 )) && [[ $(ls -A "$RULES") == wakeupjeff-999 && $out == *"removed again"* ]]'
setup_rule; /bin/bash "$ROOT/install-sudoers.sh" --uninstall >/dev/null 2>&1; rc=$?
check "uninstall removes this account's rule only" '(( rc == 0 )) && [[ $(ls -A "$RULES") == wakeupjeff-999 && $(<"$RULES/wakeupjeff-999") == theirs ]]'
out=$(/bin/bash "$ROOT/install-sudoers.sh" --bogus 2>&1); rc=$?
check "bad argument usage exit 2" '(( rc == 2 )) && [[ $out == *usage* ]]'

print "== 22 corrupt state"
reset
i=0
for content in 'garbage' 'timed abc 1' 'timed 0 1' 'timed 1 2 3' ''; do
  i=$((i+1)); mkdir -p "${LOG:h}"; : >"$LOG"; echo 1 >"$SHIM_DIR/sleepdisabled"
  mkdir -p "${STATE:h}"; print -rn -- "$content" >"$STATE"; [[ -n $content ]] && print >>"$STATE"
  st=$(wakeupjeff status 2>&1)
  tick
  check "corrupt #$i reverts with bad_state" '[[ $(sd) == 0 && ! -e $STATE ]] && (( $(logcount "REVERT reason=bad_state") == 1 ))'
  if (( i == 1 )); then check "status says the timer file is damaged" '[[ $st == *"timer file is damaged"* && $st != *"No such"* ]]'; fi
done

print "== 23 clock jumps"
reset; export WAKEUPJEFF_NOW=$BASE
wakeupjeff 10 >/dev/null 2>&1
WAKEUPJEFF_NOW=$((BASE+5000)) tick
check "forward jump reverts" '[[ $(sd) == 0 ]]'
reset; export WAKEUPJEFF_NOW=$BASE
wakeupjeff 10 >/dev/null 2>&1
WAKEUPJEFF_NOW=$((BASE-5000)) tick
check "backward jump does nothing" '[[ $(sd) == 1 ]]'
reset; export WAKEUPJEFF_NOW=$BASE
TZ=UTC wakeupjeff 10 >/dev/null 2>&1
TZ=Australia/Sydney WAKEUPJEFF_NOW=$((BASE+300)) tick
check "TZ change before deadline: no revert" '[[ $(sd) == 1 ]]'
TZ=America/Los_Angeles WAKEUPJEFF_NOW=$((BASE+601)) tick
check "TZ change after deadline: reverts" '[[ $(sd) == 0 ]]'

print "== 24 off never claims what it can't read back"
reset; wakeupjeff 5 >/dev/null 2>&1; mkdir -p "$RUN/gnu" "$STATE.lock"
print -l '#!/bin/bash' 'echo "  File: \"$3\""; echo "    ID: 100000f0000001a Namelen: ? Type: apfs"; exit 1' >"$RUN/gnu/stat"; chmod +x "$RUN/gnu/stat"
out=$(PATH="$RUN/gnu:$PATH" WAKEUPJEFF_LOCK_WAIT=1 wakeupjeff off 2>&1); rc=$?
check "GNU stat on PATH and the lock held: says it's busy" '(( rc != 0 )) && [[ $out == *busy* && $out != *"sleep is back"* && $(sd) == 1 && -e $STATE ]]'
reset; wakeupjeff 5 >/dev/null 2>&1; touch "$SHIM_DIR/fight"
out=$(wakeupjeff off 2>&1); rc=$?
check "another app turns it off again at once: says so" '(( rc != 0 )) && [[ $out == *"something else is keeping Jeff awake"* && $out != *"sleep is back"* ]]'
reset; wakeupjeff 5 >/dev/null 2>&1; touch "$SHIM_DIR/nosd"
out=$(wakeupjeff off 2>&1); rc=$?
check "unreadable afterwards: says so, keeps the timer" '(( rc != 0 )) && [[ $out == *"read this Mac"* && $out != *"sleep is back"* && -e $STATE ]]'
reset; wakeupjeff 5 >/dev/null 2>&1; print -l '#!/bin/bash' 'exit 0' >"$RUN/idle-ctl"
out=$(WAKEUPJEFF_CTL="$RUN/idle-ctl" wakeupjeff off 2>&1); rc=$?
check "control script dies quietly: no claim" '(( rc != 0 )) && [[ $(sd) == 1 && $out != *"sleep is back"* ]]'

print "== 25 under 1 second"
reset; a=$(sudo_n)
wakeupjeff 0.001 >/dev/null 2>&1; r1=$?; wakeupjeff 0 >/dev/null 2>&1; r2=$?
check "refused, no sudo" '(( r1 == 2 && r2 == 2 && $(sudo_n) == a && $(sudo_pw) == 0 )) && [[ $(sd) == 0 ]]'

print "== 26 GNU date on PATH"
reset; mkdir -p "$RUN/gnu"
cat >"$RUN/gnu/date" <<'EOF'
#!/bin/bash
case "$1" in -r) echo "date: $2: No such file or directory" >&2; exit 1 ;; esac
exec /bin/date "$@"
EOF
chmod +x "$RUN/gnu/date"
OLDPATH=$PATH; export PATH="$TESTS/shims:$RUN/gnu:$OLDPATH"
out=$(wakeupjeff 0.05 2>&1)
read mode dl ar <"$STATE"
export PATH=$OLDPATH
check "GNU-style date: arm still logs the right revert time" 'grep -q "revert_at=$(/bin/date -r $dl +%Y-%m-%dT%H:%M:%S)" "$LOG" && [[ $out == *"until $(LC_ALL=C /bin/date -r $dl "+%H:%M %a")"* ]]'

print "== 27 admin-prompt off"
reset; wakeupjeff 5 >/dev/null 2>&1
WAKEUPJEFF_SUDO=admin WAKEUPJEFF_ADMIN_TEST=1 ctl off 2>/dev/null
check "admin off restores 0 and logs" '[[ $(sd) == 0 ]] && (( $(logcount "REVERT reason=off") == 1 ))'

print "== 28 competing writer"
reset; export WAKEUPJEFF_NOW=$BASE
wakeupjeff 0.05 >/dev/null 2>&1; touch "$SHIM_DIR/fight"
WAKEUPJEFF_NOW=$((BASE+10)) tick
check "REVERT line reads back sleep_disabled=1" '(( $(logcount "REVERT reason=timer sleep_disabled=1") == 1 ))'

print "== 29 space in the state path"
reset; export WAKEUPJEFF_STATE="$RUN/with space/state"; export WAKEUPJEFF_LOG="$RUN/with space/log"; export WAKEUPJEFF_NOW=$BASE
wakeupjeff 0.05 >/dev/null 2>&1
check "arm works" '[[ $(sd) == 1 && -e $WAKEUPJEFF_STATE ]]'
check "status works" '[[ $(wakeupjeff status 2>&1) == *"awake until"* ]]'
WAKEUPJEFF_NOW=$((BASE+10)) /bin/bash "$CTL" tick "$WAKEUPJEFF_LOG" "$WAKEUPJEFF_STATE"
check "tick reverts" '[[ $(sd) == 0 ]]'
wakeupjeff 5 >/dev/null 2>&1; wakeupjeff off >/dev/null 2>&1
check "off works" '[[ $(sd) == 0 && ! -e $WAKEUPJEFF_STATE ]]'
unset WAKEUPJEFF_STATE WAKEUPJEFF_LOG

print "== 30 concurrent arm and tick"
reset; export WAKEUPJEFF_NOW=$BASE
wakeupjeff 0.05 >/dev/null 2>&1
mkdir "$STATE.lock"
WAKEUPJEFF_LOCK_WAIT=1 WAKEUPJEFF_NOW=$((BASE+10)) tick
check "tick with lock held leaves the state alone" '[[ -e $STATE && $(sd) == 1 ]] && (( $(logcount REVERT) == 0 ))'
rmdir "$STATE.lock"
WAKEUPJEFF_NOW=$((BASE+10)) tick
check "after release the tick reverts" '[[ $(sd) == 0 ]]'
mkdir "$STATE.lock"; touch -t 200001010000 "$STATE.lock"
wakeupjeff 5 >/dev/null 2>&1
check "stale lock (older than 60 s) is broken" '[[ $(sd) == 1 ]]'

print "== 31 installer and uninstall while armed"
reset; export WAKEUPJEFF_SKIP_BUILD=1
out=$(/bin/bash "$ROOT/indicator/install.sh" 2>&1); rc=$?
W="$HOME/Library/LaunchAgents/io.usero.wakeupjeff-watcher.plist"
I="$HOME/Library/LaunchAgents/io.usero.wakeupjeff-indicator.plist"
check "install ok, both plists lint" '(( rc == 0 )) && plutil -lint "$W" && plutil -lint "$I"'
check "watcher ProgramArguments: 5 elements, state path intact" '[[ $(plutil -extract ProgramArguments.4 raw "$W") == "$STATE" && $(plutil -extract ProgramArguments.2 raw "$W") == tick ]] && ! plutil -extract ProgramArguments.5 raw "$W"'
check "watcher interval 30, RunAtLoad" '[[ $(plutil -extract StartInterval raw "$W") == 30 && $(plutil -extract RunAtLoad raw "$W") == true ]]'
check "indicator KeepAlive SuccessfulExit false" '[[ $(plutil -extract KeepAlive.SuccessfulExit raw "$I") == false && $(plutil -extract LimitLoadToSessionType raw "$I") == Aqua ]]'
check "watcher loaded before indicator" '[[ $(grep bootstrap "$SHIM_DIR/launchctl.calls" | head -1) == *watcher* ]]'
wakeupjeff 30 >/dev/null 2>&1
out=$(/bin/bash "$ROOT/indicator/install.sh" --uninstall 2>&1)
check "uninstall while armed runs off first" '[[ $(sd) == 0 && ! -e $STATE ]] && (( $(logcount "REVERT reason=off") == 1 )) && [[ ! -e $W && ! -e $I ]]'
/bin/bash "$ROOT/indicator/install.sh" >/dev/null 2>&1
wakeupjeff 30 >/dev/null 2>&1; touch "$SHIM_DIR/fight"
out=$(/bin/bash "$ROOT/indicator/install.sh" --uninstall 2>&1); rc=$?
check "uninstall refuses while SleepDisabled still 1" '(( rc != 0 )) && [[ -e $W ]]'
unset WAKEUPJEFF_SKIP_BUILD

print "== 32 control script edge cases"
reset
ctl bogus 2>/dev/null; r1=$?
ctl arm abc 5 2>/dev/null; r2=$?
ctl arm 0 5 2>/dev/null; r3=$?
check "unknown action exits 2" '(( r1 == 2 ))'
check "arm rejects non-numeric and zero SECS with 2" '(( r2 == 2 && r3 == 2 )) && [[ $(sd) == 0 ]]'
out=$(ctl arm 60 1 2>/dev/null)
check "arm prints exactly the epoch on stdout" '[[ $out =~ "^[0-9]+$" ]]'
reset; touch "$SHIM_DIR/nowatcher"; ctl check-watcher; r=$?
check "check-watcher 6 when not loaded" '(( r == 6 ))'
rm "$SHIM_DIR/nowatcher"; ctl check-watcher; r=$?
check "check-watcher 0 when loaded" '(( r == 0 ))'
reset; wakeupjeff on >/dev/null 2>&1; touch "$SHIM_DIR/norule"; rm -f "$WAKEUPJEFF_SUDOERS_FILE"
: >"$LOG"; batt Battery 5; tick; tick
check "low battery without rule logs one REVERT_FAILED" '(( $(logcount REVERT_FAILED) == 1 )) && [[ $(sd) == 1 ]]'
reset; touch "$SHIM_DIR/nosd"
check "status with no SleepDisabled value says it can't read it" '[[ $(wakeupjeff status 2>&1) == *"read this Mac"*"sleep setting"* ]]'

CMD="$ROOT/bin/wakeupjeff"
DAYS='(Mon|Tue|Wed|Thu|Fri|Sat|Sun)'
MONTHS='(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)'

print "== 33 other languages"
for loc in de_DE.UTF-8 fr_FR.UTF-8 ja_JP.UTF-8; do
  reset
  out=$(LC_ALL=$loc wakeupjeff 5 2>&1); st=$(LC_ALL=$loc wakeupjeff status 2>&1)
  check "$loc arm message" '[[ $out =~ "until [0-9]{2}:[0-9]{2} $DAYS \(5 min\)" ]]'
  check "$loc status" '[[ $st =~ "until [0-9]{2}:[0-9]{2} $DAYS [0-9]{2} $MONTHS," ]]'
  check "$loc question, day and date" '[[ $(LC_ALL=$loc wakeupjeff 9000 </dev/null 2>&1) =~ "until $DAYS [0-9]{1,2} $MONTHS [0-9]{2}:[0-9]{2}\." ]]'
  check "$loc log is plain ASCII" '! LC_ALL=C grep -q "[^ -~]" "$LOG"'
done
reset; export WAKEUPJEFF_NOW=1901077200
check "far date drops the day's leading zero, not the hour's" '[[ $(TZ=UTC wakeupjeff 8640 </dev/null 2>&1) == *"until Fri 5 Apr 05:00."* ]]'

print "== 34 the command without the zsh function"
for sh in "/bin/bash -c" "/bin/sh -c" "/bin/zsh -fc"; do
  reset
  ${=sh} '"$0" 5 && "$0" status' "$CMD" >"$RUN/out" 2>&1 </dev/null; rc=$?
  check "$sh arms and reports" '(( rc == 0 )) && [[ $(sd) == 1 ]] && (( $(grep -c "awake until" "$RUN/out") == 2 ))'
  ${=sh} '"$0" off' "$CMD" >/dev/null 2>&1 </dev/null
  check "$sh off restores" '[[ $(sd) == 0 && ! -e $STATE ]]'
done
reset
SHIMS=(SHIM_DIR="$SHIM_DIR" WAKEUPJEFF_PMSET="$WAKEUPJEFF_PMSET" WAKEUPJEFF_SUDO_BIN="$WAKEUPJEFF_SUDO_BIN" WAKEUPJEFF_LAUNCHCTL="$WAKEUPJEFF_LAUNCHCTL")
env -i HOME="$HOME" PATH="$PATH" $SHIMS "$CMD" 5 >/dev/null 2>&1 </dev/null
check "bare environment arms" '[[ $(sd) == 1 ]]'
reset; mkdir -p "$RUN/links/bin"; ln -sf "$CMD" "$RUN/links/real"; ln -sf ../real "$RUN/links/bin/wakeupjeff"
(cd / && "$RUN/links/bin/wakeupjeff" 5) >/dev/null 2>&1
check "works through a chain of symlinks" '[[ $(sd) == 1 ]]'
check "function and command print the same status" '[[ $(wakeupjeff status 2>&1) == $("$CMD" status 2>&1) ]]'
reset; out=$("$CMD" --help 2>&1); rc=$?
check "--help lists setup and uninstall, exit 0" '(( rc == 0 )) && [[ $out == *"setup | uninstall"* ]]'
"$CMD" 2000 </dev/null >/dev/null 2>&1; rc=$?
check "2000 without a terminal refuses with 2" '(( rc == 2 )) && [[ $(sd) == 0 ]]'
reset; touch "$SHIM_DIR/nokick"
print -l '#!/bin/bash' "env >'$RUN/indicator.env'" >"$RUN/indicator"; chmod +x "$RUN/indicator"
WAKEUPJEFF_INDICATOR_BIN="$RUN/indicator" "$CMD" 5 >/dev/null 2>&1; sleep 1
check "starts the indicator when the job isn't loaded" 'grep -q "^WAKEUPJEFF_CTL=$WATCHER_CTL$" "$RUN/indicator.env"'

print "== 35 setup"
AGENTS="$HOME/Library/LaunchAgents"
fresh() { reset; rm -f "$WAKEUPJEFF_SUDOERS_FILE" "$WATCHER_CTL"; touch "$SHIM_DIR/norule"; }
export WAKEUPJEFF_SKIP_BUILD=1
fresh
out=$(SUDO_USER=someoneelse "$CMD" setup 2>&1); rc=$?
check "setup ok" '(( rc == 0 ))'
check "shows this user's rule before asking for the password" '[[ $out == *"$(id -un) ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1"*"password is needed once"* ]]'
check "one password, and root never runs our scripts" '(( $(sudo_pw) == 1 )) && ! grep -q "bash\|$ROOT" "$SHIM_DIR/sudo.calls"'
check "both LaunchAgents written and loaded" '[[ -e $AGENTS/io.usero.wakeupjeff-watcher.plist && -e $AGENTS/io.usero.wakeupjeff-indicator.plist ]] && (( $(grep -c "^bootstrap" "$SHIM_DIR/launchctl.calls") == 2 ))'
check "sleep untouched" '[[ $(sd) == 0 && ! -e $SHIM_DIR/pmset.calls ]]'
wakeupjeff 5 >/dev/null 2>&1
check "arming works after setup" '[[ $(sd) == 1 ]]'
"$CMD" setup >/dev/null 2>&1; rc=$?
check "second setup asks for no password and stays armed" '(( rc == 0 && $(sudo_pw) == 1 )) && [[ $(sd) == 1 && -e $STATE ]]'
fresh; touch "$SHIM_DIR/pw_fail"
out=$("$CMD" setup 2>&1); rc=$?
check "wrong password: nothing installed" '(( rc != 0 )) && [[ ! -e $AGENTS && ! -e $WAKEUPJEFF_SUDOERS_FILE && $out == *"nothing was set up"* ]]'
fresh; mkdir -p "$RUN/root"; print -l '#!/bin/bash' '[ "${1:-}" = -u ] && { echo 0; exit; }' 'exec /usr/bin/id "$@"' >"$RUN/root/id"; chmod +x "$RUN/root/id"
out=$(PATH="$RUN/root:$PATH" "$CMD" setup 2>&1); rc=$?
out2=$(PATH="$RUN/root:$PATH" "$CMD" uninstall 2>&1); rc2=$?
check "refuses to run as root" '(( rc != 0 && rc2 != 0 && $(sudo_pw) == 0 )) && [[ $out == *"without sudo"* && ! -e $AGENTS ]]'

print "== 36 uninstall"
fresh; "$CMD" setup >/dev/null 2>&1; wakeupjeff 30 >/dev/null 2>&1
out=$("$CMD" uninstall 2>&1); rc=$?
check "uninstall ok" '(( rc == 0 )) && [[ $out == *"brew uninstall wakeupjeff"* ]]'
check "sleep restored" '[[ $(sd) == 0 && ! -e $STATE ]] && (( $(logcount "REVERT reason=off sleep_disabled=0") == 1 ))'
check "jobs, rule and state folder gone, log kept" '[[ -z $(ls -A "$AGENTS") && ! -e $WAKEUPJEFF_SUDOERS_FILE && ! -e ${STATE:h} && -e $LOG ]]'
check "one password to set up, one to remove" '(( $(sudo_pw) == 2 ))'
"$CMD" uninstall >/dev/null 2>&1; rc=$?
check "second uninstall asks for no password" '(( rc == 0 && $(sudo_pw) == 2 ))'
fresh; "$CMD" setup >/dev/null 2>&1; wakeupjeff 30 >/dev/null 2>&1; touch "$SHIM_DIR/fight"
"$CMD" uninstall >/dev/null 2>&1; rc=$?
check "keeps everything while sleep won't come back" '(( rc != 0 )) && [[ -e $AGENTS/io.usero.wakeupjeff-watcher.plist && -e $WAKEUPJEFF_SUDOERS_FILE ]]'
fresh; "$CMD" setup >/dev/null 2>&1; touch "$SHIM_DIR/pw_fail"
out=$("$CMD" uninstall 2>&1); rc=$?
check "wrong password: says the rule is still there" '(( rc != 0 )) && [[ $out == *"still installed"* && -e $WAKEUPJEFF_SUDOERS_FILE ]]'
unset WAKEUPJEFF_SKIP_BUILD

print "== 37 Homebrew"
BREW="$RUN/brew"; KEG="$BREW/Cellar/wakeupjeff"; FORMULA="$ROOT/packaging/homebrew/wakeupjeff.rb"
rm -rf "$BREW"; mkdir -p "$BREW/opt" "$BREW/bin"; BREW="${BREW:A}"; KEG="${KEG:A}"
fresh
out=$(/usr/bin/ruby "$TESTS/formula-stub.rb" "$FORMULA" "$ROOT" "$BREW" 0.1.0 install 2>&1); rc=$?
check "formula installs into a scratch prefix" '(( rc == 0 )) && [[ -x $KEG/0.1.0/bin/wakeupjeff && -x $KEG/0.1.0/libexec/indicator/wakeupjeff-indicator ]]'
check "caveats name setup and uninstall" '[[ $out == *"wakeupjeff setup"*"wakeupjeff uninstall"* ]]'
mkdir -p "$RUN/formula-home"
out=$(env -i HOME="$RUN/formula-home" PATH="$TESTS/shims:/usr/bin:/bin" SHIM_DIR="$RUN/formula-shim" WAKEUPJEFF_SUDO_BIN="$WAKEUPJEFF_SUDO_BIN" WAKEUPJEFF_LAUNCHCTL="$WAKEUPJEFF_LAUNCHCTL" /usr/bin/ruby "$TESTS/formula-stub.rb" "$FORMULA" "$ROOT" "$BREW" 0.1.0 test 2>&1); rc=$?
check "formula test passes" '(( rc == 0 ))'
check "formula test reaches no sudo, pmset or launchctl but its own" '[[ ! -e $RUN/formula-shim ]]'
ln -s ../Cellar/wakeupjeff/0.1.0 "$BREW/opt/wakeupjeff"; ln -s ../Cellar/wakeupjeff/0.1.0/bin/wakeupjeff "$BREW/bin/wakeupjeff"
OPT="$BREW/opt/wakeupjeff/libexec"; W="$AGENTS/io.usero.wakeupjeff-watcher.plist"; I="$AGENTS/io.usero.wakeupjeff-indicator.plist"
JEFF="${WATCHER_CTL:h}/wakeupjeff-indicator"
"$BREW/bin/wakeupjeff" status >/dev/null 2>&1
check "no copies before setup" '[[ ! -e $WATCHER_CTL && ! -e $JEFF ]]'
out=$("$BREW/bin/wakeupjeff" setup 2>&1); rc=$?
check "setup ok, nothing built" '(( rc == 0 )) && [[ $out != *Building* && ! -e $HOME/.local/bin/wakeupjeff-indicator ]]'
check "LaunchAgents use the copies in Application Support" '[[ $(plutil -extract ProgramArguments.1 raw "$W") == "$WATCHER_CTL" && $(plutil -extract ProgramArguments.0 raw "$I") == "$JEFF" && $(plutil -extract EnvironmentVariables.WAKEUPJEFF_CTL raw "$I") == "$WATCHER_CTL" ]]'
check "no Homebrew path anywhere in them" '! grep -q "$BREW" "$W" "$I"'
check "the copies match" 'cmp "$OPT/wakeupjeff-ctl.sh" "$WATCHER_CTL" && cmp "$OPT/indicator/wakeupjeff-indicator" "$JEFF" && [[ -x $JEFF ]]'
check "root runs nothing of Homebrew's" '[[ -s $SHIM_DIR/sudo.calls ]] && ! grep -q "$BREW" "$SHIM_DIR/sudo.calls"'
export WAKEUPJEFF_NOW=$BASE
"$BREW/bin/wakeupjeff" 5 >/dev/null 2>&1
cp -R "$KEG/0.1.0" "$KEG/0.2.0"; rm "$BREW/opt/wakeupjeff" "$BREW/bin/wakeupjeff"; rm -rf "$KEG/0.1.0"
ln -s ../Cellar/wakeupjeff/0.2.0 "$BREW/opt/wakeupjeff"; ln -s ../Cellar/wakeupjeff/0.2.0/bin/wakeupjeff "$BREW/bin/wakeupjeff"
loaded() { local n args=(); for n in 0 1 2 3 4; do args+=("$(plutil -extract ProgramArguments.$n raw "$W")"); done; "${args[@]}"; }
check "armed before the upgrade" '[[ $(sd) == 1 ]]'
WAKEUPJEFF_NOW=$((BASE+400)) loaded
check "after an upgrade the loaded watcher still reverts" '[[ $(sd) == 0 && ! -e $STATE ]]'
check "after an upgrade the loaded indicator path still exists" '[[ -x $(plutil -extract ProgramArguments.0 raw "$I") ]]'
print "# new" >>"$OPT/wakeupjeff-ctl.sh"; print new >>"$OPT/indicator/wakeupjeff-indicator"
"$BREW/bin/wakeupjeff" status >/dev/null 2>&1
check "the next command after an upgrade refreshes both copies" 'cmp "$OPT/wakeupjeff-ctl.sh" "$WATCHER_CTL" && cmp "$OPT/indicator/wakeupjeff-indicator" "$JEFF" && [[ -x $JEFF ]]'
check "and restarts the icon, once" '"$BREW/bin/wakeupjeff" status; (( $(grep -c "^kickstart -k .*wakeupjeff-indicator$" "$SHIM_DIR/launchctl.calls") == 1 ))'
check "no half-made copies left" '[[ $(ls "${WATCHER_CTL:h}" | tr "\n" " ") == "wakeupjeff-ctl.sh wakeupjeff-indicator " ]]'
"$BREW/bin/wakeupjeff" uninstall >/dev/null 2>&1; rc=$?
check "uninstall leaves Homebrew's own files alone" '(( rc == 0 )) && [[ ! -e $W && ! -e $I && -x $OPT/indicator/wakeupjeff-indicator ]]'
check "uninstall removes the copies" '[[ ! -e ${WATCHER_CTL:h} ]]'
fresh; WAKEUPJEFF_SKIP_BUILD=1 "$CMD" setup >/dev/null 2>&1; WAKEUPJEFF_SKIP_BUILD=1 "$BREW/bin/wakeupjeff" setup >/dev/null 2>&1
export WAKEUPJEFF_NOW=$BASE
"$BREW/bin/wakeupjeff" 5 >/dev/null 2>&1; mv "$BREW" "$BREW.gone"
WAKEUPJEFF_NOW=$((BASE+400)) loaded
check "brew uninstall while awake: the deadline still ends it" '[[ $(sd) == 0 && ! -e $STATE ]]'
wakeupjeff on >/dev/null 2>&1; batt Battery 9; loaded
check "brew uninstall: so does a low battery, armed from another copy" '[[ $(sd) == 0 ]] && (( $(logcount "REVERT reason=low_battery charge=9%") == 1 ))'
batt Battery 60; wakeupjeff on >/dev/null 2>&1; /bin/bash "$(plutil -extract EnvironmentVariables.WAKEUPJEFF_CTL raw "$I")" off "$LOG" "$STATE"
check "brew uninstall: the menu still exists and its Stop works" '[[ -x $(plutil -extract ProgramArguments.0 raw "$I") && $(sd) == 0 ]]'
mv "$BREW.gone" "$BREW"; rm "$WATCHER_CTL"; out=$(wakeupjeff 5 2>&1); rc=$?
check "watcher's script gone: refuses to start, names the fix" '(( rc != 0 )) && [[ $(sd) == 0 && ! -e $STATE && $out == *"Run: wakeupjeff setup"* ]]'

print "== 38 only undo what we set"
MARKER="$STATE.ours"
reset; echo 1 >"$SHIM_DIR/sleepdisabled"; batt Battery 5
tick; ctl revert indicator_no_timer
check "not ours: no revert, even on low battery" '[[ $(sd) == 1 ]] && (( $(sudo_n) == 0 )) && ! grep -qs REVERT "$LOG"'
check "not ours: status says so, doesn't promise an end" '[[ $(wakeupjeff status 2>&1) == *"Something else is keeping Jeff awake"* && $(wakeupjeff status 2>&1) != *"can sleep again"* ]]'
wakeupjeff off >/dev/null 2>&1
check "not ours: off still ends it" '[[ $(sd) == 0 ]]'
reset; echo 1 >"$SHIM_DIR/sleepdisabled"
WAKEUPJEFF_NOW=$BASE wakeupjeff 5 >/dev/null 2>&1
check "ours: status doesn't blame anything else" '[[ $(wakeupjeff status 2>&1) != *"Something else"* ]]'
WAKEUPJEFF_NOW=$((BASE+400)) tick
check "arming over another app takes it over until the deadline" '[[ $(sd) == 0 ]]'
reset; wakeupjeff 30 >/dev/null 2>&1; rm "$STATE"; tick
check "state file lost: reverts" '[[ $(sd) == 0 && ! -e $MARKER ]] && (( $(logcount "REVERT reason=no_state sleep_disabled=0") == 1 ))'
reset; wakeupjeff on >/dev/null 2>&1; print garbage >"$STATE"; tick
check "state file corrupt: reverts" '[[ $(sd) == 0 && ! -e $STATE && ! -e $MARKER ]] && (( $(logcount "REVERT reason=bad_state") == 1 ))'
reset; wakeupjeff on >/dev/null 2>&1; chmod 000 "$STATE"; tick
check "state file unreadable: reverts" '[[ $(sd) == 0 && ! -e $STATE ]]'
reset; touch "$SHIM_DIR/killctl"; wakeupjeff 30 >/dev/null 2>&1
check "killed after pmset: flag on, no state file, marked ours" '[[ $(sd) == 1 && ! -e $STATE && -e $MARKER ]]'
touch -t 200001010000 "$STATE.lock"; tick
check "killed after pmset: the tick reverts" '[[ $(sd) == 0 && ! -e $MARKER ]]'
reset; mkdir -p "$STATE.new"
out=$(wakeupjeff 30 2>&1); rc=$?
check "state write fails: sleep restored, not armed" '(( rc != 0 )) && [[ $(sd) == 0 && ! -e $STATE && ! -e $MARKER && $out == *"it didn"*"start"* ]] && (( $(logcount "REVERT reason=state_write_failed") == 1 ))'
reset; mkdir -p "${STATE:h}"; chmod 555 "${STATE:h}"
WAKEUPJEFF_LOCK_WAIT=1 wakeupjeff 30 >/dev/null 2>&1; rc=$?; chmod 755 "${STATE:h}"
check "read-only state folder: refuses before pmset" '(( rc != 0 )) && [[ $(sd) == 0 && ! -e $SHIM_DIR/pmset.calls ]]'
reset; WAKEUPJEFF_NOW=$BASE wakeupjeff 5 >/dev/null 2>&1; chmod 555 "${STATE:h}"
WAKEUPJEFF_LOCK_WAIT=1 WAKEUPJEFF_NOW=$((BASE+400)) tick; chmod 755 "${STATE:h}"
check "read-only state folder: the tick still reverts" '[[ $(sd) == 0 ]]'
reset; wakeupjeff 5 >/dev/null 2>&1; wakeupjeff off >/dev/null 2>&1; echo 1 >"$SHIM_DIR/sleepdisabled"; batt Battery 5; tick
check "another app after our off is left alone" '[[ $(sd) == 1 && ! -e $MARKER ]]'
reset; WAKEUPJEFF_NOW=$BASE wakeupjeff 5 >/dev/null 2>&1; touch "$SHIM_DIR/fight"
for n in 400 430 460; do WAKEUPJEFF_NOW=$((BASE+n)) tick; done
check "another app re-arming at our deadline is reverted once, then left alone" '[[ $(sd) == 1 ]] && (( $(logcount REVERT) == 1 ))'
reset; WAKEUPJEFF_NOW=$BASE wakeupjeff 30 >/dev/null 2>&1; echo 0 >"$SHIM_DIR/sleepdisabled"
WAKEUPJEFF_NOW=$((BASE+2)) tick
check "flag reads 0 seconds after our start: kept" '[[ -e $STATE && -e $MARKER ]]'
check "status just says normal sleep" '[[ $(wakeupjeff status 2>&1) == "Normal sleep, so Jeff can nap."* ]]'
WAKEUPJEFF_NOW=$((BASE+30)) tick
check "something else restored sleep: the next tick ends ours" '[[ ! -e $STATE && ! -e $MARKER ]] && (( $(logcount "ENDED sleep_disabled=0") == 1 ))'
echo 1 >"$SHIM_DIR/sleepdisabled"; batt Battery 5; WAKEUPJEFF_NOW=$((BASE+60)) tick; WAKEUPJEFF_NOW=$((BASE+4000)) tick
check "another app turning it off after that is left alone" '[[ $(sd) == 1 ]] && (( $(logcount REVERT) == 0 ))'
reset; mkdir -p "${STATE:h}"; : >"$MARKER"; touch "$SHIM_DIR/nosd"; tick
check "unreadable flag keeps the marker" '[[ -e $MARKER ]]'
rm "$SHIM_DIR/nosd"; tick
check "flag already off clears a stale marker" '[[ ! -e $MARKER ]] && (( $(sudo_n) == 0 ))'
reset; touch "$SHIM_DIR/refuse"; wakeupjeff 5 >/dev/null 2>&1
check "a refused arm leaves no marker" '[[ ! -e $MARKER && ! -e $STATE ]]'
rm "$SHIM_DIR/refuse"; wakeupjeff 5 >/dev/null 2>&1; touch "$SHIM_DIR/refuse"; wakeupjeff 30 >/dev/null 2>&1
check "a refused re-arm keeps the old one" '[[ -e $MARKER && -e $STATE && $(sd) == 1 ]]'
export WAKEUPJEFF_SKIP_BUILD=1
fresh; "$CMD" setup >/dev/null 2>&1; echo 1 >"$SHIM_DIR/sleepdisabled"
out=$("$CMD" uninstall 2>&1); rc=$?
check "uninstall leaves another app's setting alone and says so" '(( rc == 0 )) && [[ $(sd) == 1 && ! -e $WAKEUPJEFF_SUDOERS_FILE && $out == *"Something else is keeping Jeff awake"* ]]'
unset WAKEUPJEFF_SKIP_BUILD

print "== 39 reboot"
reset; WAKEUPJEFF_NOW=$BASE wakeupjeff on >/dev/null 2>&1
WAKEUPJEFF_BOOT=$((BASE-100)) tick; WAKEUPJEFF_BOOT=nonsense tick
check "indefinite, same boot: stays" '[[ $(sd) == 1 && -e $STATE ]]'
WAKEUPJEFF_BOOT=$((BASE+8)) tick
check "indefinite, small clock change: stays" '[[ $(sd) == 1 && -e $STATE ]]'
WAKEUPJEFF_BOOT=$((BASE+30)) tick
check "indefinite, rebooted: reverts" '[[ $(sd) == 0 && ! -e $STATE ]] && (( $(logcount "REVERT reason=reboot sleep_disabled=0") == 1 ))'
reset; WAKEUPJEFF_NOW=$BASE wakeupjeff 30 >/dev/null 2>&1
WAKEUPJEFF_BOOT=$((BASE+60)) WAKEUPJEFF_NOW=$((BASE+120)) tick
check "timed, rebooted: keeps its deadline" '[[ $(sd) == 1 && -e $STATE ]]'
WAKEUPJEFF_BOOT=$((BASE+60)) WAKEUPJEFF_NOW=$((BASE+1801)) tick
check "timed, rebooted: reverts at the deadline" '[[ $(sd) == 0 ]] && (( $(logcount "REVERT reason=timer") == 1 ))'
reset; wakeupjeff on >/dev/null 2>&1; tick
check "real boot time, armed just now: stays" '[[ $(sd) == 1 ]]'
print "indefinite 0 1000000000" >"$STATE"; tick
check "real boot time, armed in 2001: reverts" '[[ $(sd) == 0 ]] && (( $(logcount "REVERT reason=reboot") == 1 ))'

print ""
print "$pass passed, $fail failed"
print -- "--- final log ($LOG)"
cat "$LOG" 2>/dev/null
(( fail == 0 ))
