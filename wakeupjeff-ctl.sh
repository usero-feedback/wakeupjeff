#!/bin/bash
# wakeupjeff-ctl <action> <log> <state> [args]: all logic lives here.
# Actions: arm SECS MINS | on | off | tick | revert [REASON] | state | owned | check-rule | rule-works | check-watcher
# Env: WAKEUPJEFF_PMSET WAKEUPJEFF_SUDOERS_FILE WAKEUPJEFF_NOW WAKEUPJEFF_BOOT WAKEUPJEFF_SUDO(prompt|admin)
#      WAKEUPJEFF_ADMIN_TEST WAKEUPJEFF_SOURCE WAKEUPJEFF_LOCK_WAIT WAKEUPJEFF_SUDO_BIN WAKEUPJEFF_LAUNCHCTL
LOW_BATTERY_PCT=10
CLOCK_SLACK_SECS=10
WATCHER_LABEL=io.usero.wakeupjeff-watcher
INDICATOR_LABEL=io.usero.wakeupjeff-indicator

set -u
export LC_ALL=C

PMSET="${WAKEUPJEFF_PMSET:-/usr/bin/pmset}"
SUDO="${WAKEUPJEFF_SUDO_BIN:-/usr/bin/sudo}"
LAUNCHCTL="${WAKEUPJEFF_LAUNCHCTL:-/bin/launchctl}"
SUDOERS_FILE="${WAKEUPJEFF_SUDOERS_FILE:-/etc/sudoers.d/wakeupjeff-$(/usr/bin/id -u)}"
SUDO_MODE="${WAKEUPJEFF_SUDO:-}"
SOURCE="${WAKEUPJEFF_SOURCE:-cli}"
LOCK_WAIT="${WAKEUPJEFF_LOCK_WAIT:-5}"

ACTION="${1:-}"
if [ "$#" -lt 3 ]; then
  echo "usage: wakeupjeff-ctl <action> <log> <state> [args]" >&2
  exit 2
fi
LOG="$2"
STATE="$3"
shift 3

now() { echo "${WAKEUPJEFF_NOW:-$(/bin/date +%s)}"; }

log() {
  mkdir -p "$(dirname "$LOG")"
  printf '%s %s\n' "$(/bin/date '+%F %T %Z')" "$*" >>"$LOG"
}

iso() { /bin/date -r "$1" '+%Y-%m-%dT%H:%M:%S'; }

# Runs pmset -a disablesleep 0|1 in the selected sudo mode.
run_pmset() {
  local val="$1"
  case "$val" in 0 | 1) ;; *) echo "wakeupjeff-ctl: bad disablesleep value" >&2; return 2 ;; esac
  case "$SUDO_MODE" in
    prompt)
      "$SUDO" "$PMSET" -a disablesleep "$val" >/dev/null 2>&1
      ;;
    admin)
      local priv='do shell script cmd with prompt "Wake Up Jeff wants to turn normal sleep back on." with administrator privileges'
      if [ -n "${WAKEUPJEFF_ADMIN_TEST:-}" ]; then priv='do shell script cmd'; fi
      /usr/bin/osascript \
        -e 'on run argv' \
        -e 'set cmd to (quoted form of (item 1 of argv)) & " -a disablesleep " & (quoted form of (item 2 of argv))' \
        -e "$priv" \
        -e 'end run' \
        "$PMSET" "$val" >/dev/null
      ;;
    *)
      "$SUDO" -n -k "$PMSET" -a disablesleep "$val" >/dev/null 2>&1
      ;;
  esac
}

read_sd() {
  local v
  v="$("$PMSET" -g 2>/dev/null | /usr/bin/awk '/SleepDisabled/ { print $NF; exit }')"
  echo "${v:-unknown}"
}

POWER=Battery
CHARGE=""
read_battery() {
  local out
  out="$("$PMSET" -g batt 2>/dev/null)"
  case "$out" in *"'AC Power'"*) POWER=AC ;; *) POWER=Battery ;; esac
  CHARGE="$(printf '%s\n' "$out" | /usr/bin/grep -Eo '[0-9]+%' | /usr/bin/head -1)"
  CHARGE="${CHARGE%\%}"
}

is_low() {
  [ "$POWER" = Battery ] && [ -n "$CHARGE" ] && [ "$CHARGE" -le "$LOW_BATTERY_PCT" ]
}

# Valid: one line, three fields, known mode, whole-number epochs, timed deadline non-zero.
STATE_MODE="" STATE_DEADLINE="" STATE_ARMED=""
read_state() {
  local line lines
  STATE_MODE="" STATE_DEADLINE="" STATE_ARMED=""
  [ -e "$STATE" ] || return 2
  [ -r "$STATE" ] || return 1
  lines="$(/usr/bin/wc -l <"$STATE" | /usr/bin/tr -d ' ')"
  IFS= read -r line <"$STATE" || true
  [ "$lines" -le 1 ] || return 1
  # shellcheck disable=SC2086
  set -- $line
  [ "$#" -eq 3 ] || return 1
  case "$1" in timed | indefinite) ;; *) return 1 ;; esac
  case "$2" in '' | *[!0-9]*) return 1 ;; esac
  case "$3" in '' | *[!0-9]*) return 1 ;; esac
  if [ "$1" = timed ] && [ "$((10#$2))" -eq 0 ]; then return 1; fi
  STATE_MODE="$1" STATE_DEADLINE="$((10#$2))" STATE_ARMED="$((10#$3))"
  return 0
}

# The marker is written before pmset runs, so it outlives a lost state file or a kill part way through.
MARKER="$STATE.ours"
owned() { [ -e "$STATE" ] || [ -e "$MARKER" ]; }

forget() { rm -f "$STATE" "$STATE.failed" "$MARKER"; }

rebooted_since() {
  local boot="${WAKEUPJEFF_BOOT:-$(/usr/sbin/sysctl -n kern.boottime | /usr/bin/sed -E 's/^[{] sec = ([0-9]+),.*/\1/')}"
  case "$boot" in '' | *[!0-9]*) return 1 ;; esac
  [ "$boot" -gt $(($1 + CLOCK_SLACK_SECS)) ]
}

LOCK="$STATE.lock"
HAVE_LOCK=0
acquire_lock() {
  mkdir -p "$(dirname "$STATE")"
  local tries=0 max=$((LOCK_WAIT * 10)) mt age
  while ! mkdir "$LOCK" 2>/dev/null; do
    # A lock that has just gone counts as new, so a fresh one in its place is never broken.
    mt="$(/usr/bin/stat -f %m "$LOCK" 2>/dev/null || /bin/date +%s)"
    age=$(($(/bin/date +%s) - mt))
    if [ "$age" -gt 60 ]; then
      rmdir "$LOCK" 2>/dev/null
    fi
    tries=$((tries + 1))
    if [ "$tries" -ge "$max" ]; then
      # No lock folder means the disk is full or read-only. Go on without it, so sleep can still be restored.
      [ -d "$LOCK" ] && return 1
      return 0
    fi
    sleep 0.1
  done
  HAVE_LOCK=1
  return 0
}
release_lock() {
  if [ "$HAVE_LOCK" -eq 1 ]; then rmdir "$LOCK" 2>/dev/null; HAVE_LOCK=0; fi
}
trap release_lock EXIT

# Restore sleep. On success clear state and log REVERT; on failure log once per arm.
do_revert() {
  local reason="$1"
  if run_pmset 0; then
    forget
    log "REVERT reason=$reason sleep_disabled=$(read_sd)"
    return 0
  fi
  if [ ! -e "$STATE.failed" ]; then
    log "REVERT_FAILED reason=$reason error=sudo_denied sleep_disabled=$(read_sd)"
    mkdir -p "$(dirname "$STATE")"
    : >"$STATE.failed"
  fi
  return 1
}

# The watcher counts only if the script it runs is there too: lib.sh's WATCHER_CTL.
check_watcher() {
  [ -s "$HOME/Library/Application Support/wakeupjeff/wakeupjeff-ctl.sh" ] &&
    "$LAUNCHCTL" print "gui/$(/usr/bin/id -u)/$WATCHER_LABEL" >/dev/null 2>&1
}

rule_works() {
  "$SUDO" -n -k -l "$PMSET" -a disablesleep 0 >/dev/null 2>&1 &&
    "$SUDO" -n -k -l "$PMSET" -a disablesleep 1 >/dev/null 2>&1
}

do_arm() {
  local mode="$1" secs="${2:-}" mins="${3:-}"
  if [ "$mode" = timed ]; then
    case "$secs" in '' | *[!0-9]*) echo "wakeupjeff-ctl: arm needs SECS as a positive whole number" >&2; exit 2 ;; esac
    if [ "$((10#$secs))" -le 0 ]; then echo "wakeupjeff-ctl: arm needs SECS as a positive whole number" >&2; exit 2; fi
    secs=$((10#$secs))
  fi
  read_battery
  if is_low; then
    log "REFUSED reason=low_battery charge=${CHARGE}%"
    echo "wakeupjeff: the battery is at ${CHARGE}%. Plug in first." >&2
    exit 3
  fi
  if ! rule_works; then
    echo "wakeupjeff: not set up yet, so nothing would turn sleep back on. Run: wakeupjeff setup" >&2
    exit 4
  fi
  if ! check_watcher; then
    echo "wakeupjeff: the timer that turns sleep back on isn't running. Run: wakeupjeff setup" >&2
    exit 6
  fi
  if ! acquire_lock; then
    echo "wakeupjeff: busy with another command. Try again." >&2
    exit 1
  fi
  local was_owned=0
  owned && was_owned=1
  if ! : 2>/dev/null >"$MARKER"; then
    echo "wakeupjeff: can't write to $(dirname "$STATE"), so it didn't start." >&2
    exit 1
  fi
  if ! run_pmset 1; then
    [ "$was_owned" -eq 0 ] && rm -f "$MARKER"
    echo "wakeupjeff: macOS wouldn't turn sleep off." >&2
    exit 4
  fi
  local prev_mode="" prev_deadline=""
  if [ -s "$STATE" ]; then
    read -r prev_mode prev_deadline _ <"$STATE" || true
    if [ -n "$prev_mode" ]; then
      case "$prev_mode:$prev_deadline" in
        timed:*[!0-9]* | timed:) log "REPLACED previous=timed" ;;
        timed:*) log "REPLACED previous=timed revert_at=$(iso "$prev_deadline")" ;;
        *) log "REPLACED previous=$prev_mode" ;;
      esac
    fi
  fi
  local armed deadline=0
  armed="$(now)"
  [ "$mode" = timed ] && deadline=$((armed + secs))
  if ! { printf '%s %s %s\n' "$mode" "$deadline" "$armed" >"$STATE.new" && mv -f "$STATE.new" "$STATE"; } 2>/dev/null; then
    do_revert state_write_failed
    echo "wakeupjeff: couldn't save the timer, so it didn't start." >&2
    exit 1
  fi
  # Again, in case a tick broke a stale lock and cleared it.
  : >"$MARKER"
  rm -f "$STATE.failed"
  local ch="unknown"
  [ -n "$CHARGE" ] && ch="${CHARGE}%"
  if [ "$mode" = timed ]; then
    log "ARM mins=$mins revert_at=$(iso "$deadline") power=$POWER charge=$ch source=$SOURCE"
    echo "$deadline"
  else
    log "ARM mode=indefinite power=$POWER charge=$ch source=$SOURCE"
    echo "$armed"
  fi
}

do_off() {
  if ! acquire_lock; then
    echo "wakeupjeff: busy with another command. Try again." >&2
    exit 1
  fi
  if run_pmset 0; then
    local sd
    sd="$(read_sd)"
    [ "$sd" = unknown ] || forget
    log "REVERT reason=off sleep_disabled=$sd"
    case "$sd" in
      0) return 0 ;;
      1) echo "wakeupjeff: something else is keeping Jeff awake. It turned sleep off again straight away." >&2 ;;
      *) echo "wakeupjeff: can't read this Mac's sleep setting, so normal sleep may not be back." >&2 ;;
    esac
    exit 5
  fi
  if [ -z "$SUDO_MODE" ]; then
    echo "wakeupjeff: this needs your Mac password." >&2
  else
    echo "wakeupjeff: macOS wouldn't turn sleep back on." >&2
  fi
  exit 4
}

do_tick() {
  owned || exit 0
  acquire_lock || exit 0
  # it may have ended while waiting for the lock
  owned || exit 0
  local rc=0 sd
  read_state || rc=$?
  sd="$(read_sd)"
  # Sleep is already back, so ours is over. A start seconds ago might not read back yet, so that waits a tick.
  if [ "$sd" = 0 ] && { [ "$rc" -ne 0 ] || [ "$(now)" -gt $((STATE_ARMED + CLOCK_SLACK_SECS)) ]; }; then
    forget
    log "ENDED sleep_disabled=0"
    exit 0
  fi
  if [ "$rc" -eq 2 ]; then
    # Marker but no timer: an arm was cut short, or its state file was lost.
    [ "$sd" != 1 ] || do_revert no_state || exit 1
    exit 0
  fi
  if [ "$rc" -ne 0 ]; then
    do_revert bad_state || exit 1
    exit 0
  fi
  if [ "$STATE_MODE" = indefinite ] && rebooted_since "$STATE_ARMED"; then
    do_revert reboot || exit 1
    exit 0
  fi
  read_battery
  if is_low; then
    do_revert "low_battery charge=${CHARGE}%" || exit 1
    exit 0
  fi
  if [ "$STATE_MODE" = timed ] && [ "$(now)" -ge "$STATE_DEADLINE" ]; then
    do_revert timer || exit 1
  fi
  exit 0
}

case "$ACTION" in
  arm) do_arm timed "${1:-}" "${2:-}" ;;
  on) do_arm indefinite ;;
  off) do_off ;;
  tick) do_tick ;;
  revert)
    acquire_lock || { echo "wakeupjeff: busy with another command. Try again." >&2; exit 1; }
    owned || exit 0
    do_revert "${1:-indicator}" || exit 1
    ;;
  owned) owned && exit 0; exit 1 ;;
  state)
    read_state || exit $?
    if [ "$STATE_MODE" = timed ]; then echo "timed $STATE_DEADLINE"; else echo "indefinite $STATE_ARMED"; fi
    ;;
  check-rule) [ -e "$SUDOERS_FILE" ] && exit 0; exit 4 ;;
  rule-works) rule_works && exit 0; exit 4 ;;
  check-watcher) check_watcher && exit 0; exit 6 ;;
  *)
    echo "wakeupjeff-ctl: unknown action: $ACTION" >&2
    exit 2
    ;;
esac
