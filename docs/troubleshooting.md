# Troubleshooting

## The log

`~/Library/Logs/wakeupjeff.log` has one line per event and is never rotated.

```
2026-12-03 14:05:12 AEDT ARM mins=45 revert_at=2026-12-03T14:50:12 power=Battery charge=60% source=cli
2026-12-03 14:50:30 AEDT REVERT reason=timer sleep_disabled=0
```

`ARM` means it started keeping the Mac awake. `REVERT` means it restored sleep. `source=menu` marks a start from the menu bar.

| Line | Values |
| --- | --- |
| `REVERT reason=` | `timer`, `off`, `low_battery charge=N%`, `indicator_deadline`, `indicator_no_timer`, `bad_state`, `no_state`, `state_write_failed`, `logout`, `reboot` |
| `REVERT_FAILED reason=` | same, with `error=sudo_denied` |
| `ENDED` | something else turned sleep back on first |
| `REPLACED previous=` | the timer that a new start replaced |
| `REFUSED reason=` | `low_battery charge=N%` |

To answer "was it on at 3 pm?", find the last `ARM`, `REVERT` or `ENDED` before then. Check what the Mac did with `pmset -g log | grep -E 'Clamshell Sleep|DarkWake'`. The log only records what Wake Up Jeff did. Another app can still change the setting.

## Something keeps turning sleep off

Another app with root can turn sleep off again seconds after Wake Up Jeff restored it. A `REVERT` line ending in `sleep_disabled=1` means that happened.

Check by hand:

```
sudo pmset -a disablesleep 0; sleep 5; pmset -g | grep SleepDisabled
```

Use `;` and not `&&`, so a cancelled `sudo` can't skip the check.

To find out which app it was, open two Terminal windows. In the first, watch for anything changing a setting:

```
/usr/bin/log stream --level debug --predicate 'process == "cfprefsd" AND eventMessage CONTAINS "wrote the key"'
```

Use the full path, since `log` alone is a zsh builtin. In the second, turn normal sleep on and give it 15 seconds:

```
sudo pmset -a disablesleep 0; sleep 15; pmset -g | grep SleepDisabled
```

If that ends in 1, look in the first window for lines with `PowerManagement` in them, like `Process SomeApp[1234] wrote the key(s)`. The first should be your own `pmset`. The next is whatever undid it.

If that says `pmset` too, the app is using the same command. Check Login Items in System Settings, `/Library/LaunchDaemons` and `/Library/PrivilegedHelperTools`.

`pmset -g assertions` and the `sleep prevented by` line in `pmset -g` help too. Don't go by the plist's modification time, because macOS writes it late.

## Without the tool

```
sudo pmset -a disablesleep 1     # stay awake
sudo pmset -a disablesleep 0     # back to normal sleep
```

With a timer, where 1800 is the seconds:

```
sudo bash -c 'pmset -a disablesleep 1; nohup bash -c "sleep 1800; pmset -a disablesleep 0" >/dev/null 2>&1 &'
```

That one leaves a root process running with no log, and it can die before it restores sleep. Check afterwards.
