# Paths and readings shared by bin/wakeupjeff and indicator/install.sh. Sourced, never run.
export LC_ALL=C

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
SUPPORT="$HOME/Library/Application Support/wakeupjeff"
STATE="${WAKEUPJEFF_STATE:-$SUPPORT/state}"
LOG="${WAKEUPJEFF_LOG:-$HOME/Library/Logs/wakeupjeff.log}"
PMSET="${WAKEUPJEFF_PMSET:-/usr/bin/pmset}"
LAUNCHCTL="${WAKEUPJEFF_LAUNCHCTL:-/bin/launchctl}"

# launchd runs these copies, so sleep still comes back if the checkout or Homebrew's folder is deleted.
WATCHER_CTL="$SUPPORT/wakeupjeff-ctl.sh"
BIN="$SUPPORT/wakeupjeff-indicator"
# The Homebrew formula ships the indicator already built, beside install.sh.
PREBUILT="$ROOT/indicator/wakeupjeff-indicator"

# put FROM TO: replaces TO in one step.
put() { { /bin/cp "$1" "$2.$$" && /bin/mv -f "$2.$$" "$2"; } || { rm -f "$2.$$"; return 1; }; }

# Reads KEY=value from the top of the control script.
ctl_value() { /usr/bin/sed -nE "s/^$1=([^ #]+).*/\1/p" "$CTL"; }

read_sd() { "$PMSET" -g 2>/dev/null | /usr/bin/awk '/SleepDisabled/ { print $NF; exit }'; }
