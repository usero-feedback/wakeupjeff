#!/bin/bash
# install-sudoers.sh [--check | --uninstall]: print, check, install or remove your account's no-password pmset rule.
# Run it as yourself. Each sudo line runs one program that comes with macOS.
set -euo pipefail
export LC_ALL=C

SUDO="${WAKEUPJEFF_SUDO_BIN:-/usr/bin/sudo}"
VISUDO=/usr/sbin/visudo
NAME="wakeupjeff-$(id -u)"
TARGET="/etc/sudoers.d/$NAME"
# sudo ignores file names with a dot in them.
STAGE="/etc/sudoers.d/.$NAME.new"

usage() { echo "usage: $0 [--check | --uninstall]" >&2; exit 2; }
[ "$#" -le 1 ] || usage
mode="${1:-}"
case "$mode" in '' | --check | --uninstall) ;; *) usage ;; esac

user="$(id -un)"
if ! [[ "$user" =~ ^[a-z_][a-z0-9_.-]*$ ]] || [ "$user" = root ]; then
  echo "Refusing: '$user' is not a plain, non-root user name. Run this from your own account, without sudo." >&2
  exit 1
fi

if [ "$mode" = --uninstall ]; then
  "$SUDO" /bin/rm -f "$TARGET"
  echo "Removed $TARGET."
  exit 0
fi

rule="$user ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1"
echo "This rule lets you turn sleep on and off without a password, and nothing else."
echo "It goes in $TARGET:"
echo
echo "  $rule"
echo

if [ "$mode" = --check ]; then
  tmp="$(mktemp "${TMPDIR:-/tmp}/wakeupjeff-sudoers.XXXXXX")"
  trap 'rm -f "$tmp"' EXIT
  echo "$rule" >"$tmp"
  if ! "$VISUDO" -cf "$tmp" >/dev/null 2>&1; then
    echo "macOS says the rule isn't valid." >&2
    exit 1
  fi
  echo "Checked: the rule is valid."
  exit 0
fi

# undo FILE MESSAGE
undo() {
  if "$SUDO" /bin/rm -f "$1"; then echo "$2" >&2; else echo "Couldn't remove $1. Remove it yourself: sudo rm $1" >&2; fi
  exit 1
}

echo "$rule" | "$SUDO" /usr/bin/tee "$STAGE" >/dev/null
"$SUDO" /bin/chmod 0440 "$STAGE"
"$SUDO" "$VISUDO" -cf "$STAGE" >/dev/null 2>&1 || undo "$STAGE" "macOS says the rule isn't valid, so nothing was installed."
"$SUDO" /usr/bin/grep -Eq '^[#@]includedir[[:space:]]+(/private)?/etc/sudoers\.d' /etc/sudoers ||
  undo "$STAGE" "Refusing: this Mac doesn't read rules from /etc/sudoers.d, so the rule would do nothing."
"$SUDO" /bin/mv -f "$STAGE" "$TARGET"
"$SUDO" "$VISUDO" -c >/dev/null 2>&1 || undo "$TARGET" "macOS didn't accept the rule, so it was removed again."
echo "Installed $TARGET."
