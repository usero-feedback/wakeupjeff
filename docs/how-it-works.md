# How it works

`caffeinate` asks macOS not to sleep, but on battery macOS sleeps anyway when the lid closes. Wake Up Jeff sets the system-wide `SleepDisabled` flag with `pmset -a disablesleep 1`, and clears it with `pmset -a disablesleep 0` when the time is up.

Two background jobs run from your account:

- `io.usero.wakeupjeff-watcher` runs every 30 seconds, checks the timer and the battery, then exits.
- `io.usero.wakeupjeff-indicator` is the menu-bar icon. It's also the backup: it restores sleep 60 seconds after the deadline if the watcher hasn't.

Both run from copies in `~/Library/Application Support/wakeupjeff`, so they keep working if you delete the checkout or run `brew uninstall`. After an update, the next `wakeupjeff` command replaces them.

Changing the flag needs root. `wakeupjeff setup` adds `/etc/sudoers.d/wakeupjeff-501`, where 501 is your user number. It lets your account run those two `pmset` commands without a password. Nothing from this project runs as root to add it, only programs that come with macOS. Read the rule without installing it: `install-sudoers.sh --check`.

## When sleep comes back

- Up to 30 seconds after the printed time.
- On battery at 10% or below, whatever the timer says. A new start is refused at that level too. On power, charge is ignored.
- When you run `wakeupjeff off`, choose Stop, quit from the menu, log out, shut down or restart. If quitting can't restore sleep, the app stays open.
- A crash or a kill of the menu-bar app leaves the timer running.

There is one timer. Starting again replaces it. A start is refused unless the rule and the watcher are in place to end it.

## Other apps

Wake Up Jeff leaves the flag alone if something else set it. If you start a timer on top, it takes over and turns sleep back on when that timer ends. If something else turns sleep back on first, your timer is dropped.

## Restarts

The menu-bar icon restores sleep when you log out, shut down or restart from the Apple menu. Not yet tested with a real one.

A crash, a power cut or a restart from Terminal can skip that. `SleepDisabled` can survive, and nothing can clear it until you log in. The first check after login is meant to carry on a timed run until its deadline, and to end an indefinite one. Check with `pmset -g | grep SleepDisabled`.

## Damaged files

If the timer file is damaged or lost, the next check restores sleep.
