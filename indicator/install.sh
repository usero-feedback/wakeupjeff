#!/bin/bash
# indicator/install.sh [--build-only | --uninstall]: build the indicator, copy it and the control script, load both LaunchAgents.
# Test env: HOME (all paths hang off it), WAKEUPJEFF_SKIP_BUILD=1, WAKEUPJEFF_STATE, WAKEUPJEFF_LOG, WAKEUPJEFF_PMSET.
set -euo pipefail

# shellcheck source=../lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/../lib.sh"
CTL="$ROOT/wakeupjeff-ctl.sh"
SRC="$ROOT/indicator/WakeUpJeffIndicator.swift"
AGENTS="$HOME/Library/LaunchAgents"
UID_N="$(id -u)"

WATCHER="$(ctl_value WATCHER_LABEL)"
INDICATOR="$(ctl_value INDICATOR_LABEL)"
[ -n "$WATCHER" ] && [ -n "$INDICATOR" ] || { echo "wakeupjeff: $CTL is missing or damaged. Install Wake Up Jeff again." >&2; exit 1; }

build() {
  mkdir -p "$SUPPORT"
  if [ -x "$PREBUILT" ]; then put "$PREBUILT" "$BIN"; return; fi
  if [ "${WAKEUPJEFF_SKIP_BUILD:-}" = 1 ]; then echo "Skipping build (WAKEUPJEFF_SKIP_BUILD=1)."; return 0; fi
  [ -f "$SRC" ] || { echo "wakeupjeff: $SRC is missing. Install Wake Up Jeff again." >&2; exit 1; }
  echo "Building the menu-bar icon: $BIN"
  /usr/bin/swiftc -O -swift-version 5 "$SRC" -o "$BIN.new"
  mv -f "$BIN.new" "$BIN"
}

write_plist() {
  local file="$1" lbl="$2"
  shift 2
  /usr/bin/plutil -create xml1 "$file"
  /usr/bin/plutil -insert Label -string "$lbl" "$file"
  /usr/bin/plutil -insert ProgramArguments -array "$file"
  local i=0 a
  for a in "$@"; do
    /usr/bin/plutil -insert "ProgramArguments.$i" -string "$a" "$file"
    i=$((i + 1))
  done
}

load() {
  local lbl="$1" plist="$2" n=0
  "$LAUNCHCTL" bootout "gui/$UID_N/$lbl" >/dev/null 2>&1 || true
  until "$LAUNCHCTL" bootstrap "gui/$UID_N" "$plist" 2>/dev/null; do
    n=$((n + 1))
    [ "$n" -ge 5 ] && { echo "wakeupjeff: macOS wouldn't start $lbl. Try again." >&2; exit 1; }
    sleep 1
  done
  "$LAUNCHCTL" print "gui/$UID_N/$lbl" >/dev/null 2>&1 || { echo "wakeupjeff: $lbl didn't start. Try again." >&2; exit 1; }
}

uninstall() {
  if /bin/bash "$CTL" owned "$LOG" "$STATE"; then
    echo "Turning normal sleep back on first."
    local rc=0
    WAKEUPJEFF_PMSET="$PMSET" /bin/bash "$CTL" off "$LOG" "$STATE" || rc=$?
    if [ "$rc" -eq 4 ]; then
      WAKEUPJEFF_PMSET="$PMSET" WAKEUPJEFF_SUDO=prompt /bin/bash "$CTL" off "$LOG" "$STATE" || true
    fi
    if [ "$(read_sd)" != 0 ]; then
      echo "wakeupjeff: normal sleep didn't come back, so nothing was removed. Run this, then uninstall again: sudo pmset -a disablesleep 0" >&2
      exit 1
    fi
  elif [ "$(read_sd)" = 1 ]; then
    echo "Something else is keeping Jeff awake, and that won't change. To end it: sudo pmset -a disablesleep 0"
  fi
  local lbl
  for lbl in "$INDICATOR" "$WATCHER"; do
    "$LAUNCHCTL" bootout "gui/$UID_N/$lbl" >/dev/null 2>&1 || true
    rm -f "$AGENTS/$lbl.plist"
  done
  rm -f "$BIN" "$WATCHER_CTL"
  echo "Removed the menu-bar icon."
}

case "${1:-}" in
  --build-only) build; exit 0 ;;
  --uninstall) uninstall; exit 0 ;;
  '') ;;
  *) echo "usage: $0 [--build-only | --uninstall]" >&2; exit 2 ;;
esac

build
mkdir -p "$AGENTS" "$(dirname "$STATE")" "$(dirname "$LOG")"
put "$CTL" "$WATCHER_CTL"

W="$AGENTS/$WATCHER.plist"
write_plist "$W" "$WATCHER" /bin/bash "$WATCHER_CTL" tick "$LOG" "$STATE"
/usr/bin/plutil -insert StartInterval -integer 30 "$W"
/usr/bin/plutil -insert RunAtLoad -bool true "$W"
/usr/bin/plutil -insert StandardErrorPath -string "$HOME/Library/Logs/wakeupjeff-watcher.log" "$W"
/usr/bin/plutil -lint "$W" >/dev/null

I="$AGENTS/$INDICATOR.plist"
write_plist "$I" "$INDICATOR" "$BIN"
/usr/bin/plutil -insert EnvironmentVariables -dictionary "$I"
/usr/bin/plutil -insert EnvironmentVariables.WAKEUPJEFF_CTL -string "$WATCHER_CTL" "$I"
/usr/bin/plutil -insert RunAtLoad -bool true "$I"
/usr/bin/plutil -insert KeepAlive -dictionary "$I"
/usr/bin/plutil -insert KeepAlive.SuccessfulExit -bool false "$I"
/usr/bin/plutil -insert ProcessType -string Interactive "$I"
/usr/bin/plutil -insert LimitLoadToSessionType -string Aqua "$I"
/usr/bin/plutil -insert StandardErrorPath -string "$HOME/Library/Logs/wakeupjeff-indicator.log" "$I"
/usr/bin/plutil -lint "$I" >/dev/null

load "$WATCHER" "$W"
load "$INDICATOR" "$I"
echo "The menu-bar icon is running."
