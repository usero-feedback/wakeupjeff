---
name: wakeupjeff
description: Keep the Mac awake with the lid closed on battery for a set time, then restore normal sleep. Use for /wakeupjeff, keeping the laptop from sleeping, not sleeping with the screen shut or lid closed, or letting a long-running job or AI agents finish, especially on battery. caffeinate cannot override lid-close sleep on battery; this uses pmset disablesleep.
---

# Wake Up Jeff

1. Use the duration the user gave, in minutes. If they gave none, ask, or use 30.
2. Run `wakeupjeff <N>`. After setup it needs no password.
   - If it says it isn't set up, or its timer isn't running, ask the user to run `wakeupjeff setup`.
   - Over 240 minutes it refuses and prints the command to retry, with `-y`. Run that only after the user confirms the long duration.
3. The user has to type anything that needs a password in their own terminal: `setup` and `uninstall`. In Claude Code they can prefix it with `!`.
4. Tell the user the end time it printed. Sleep comes back by itself up to 30 seconds later.
5. Always pass on both warnings: a closed lid gets hot, so no bags or lockers; and the Mac may still not sleep after a crash, so check `wakeupjeff status` after one.
6. A few seconds after starting or stopping, check the real value with `pmset -g | grep SleepDisabled`, never the exit status. 1 means it's being kept awake, 0 means normal sleep.
