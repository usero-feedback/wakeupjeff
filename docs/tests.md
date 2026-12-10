# Tests

```
zsh -f tests/run-tests.zsh "$PWD/wakeupjeff.zsh" <label>
zsh -f tests/run-indicator-tests.zsh <label>
```

Nothing real changes. Stand-ins replace `sudo`, `pmset` and `launchctl`, and everything runs in a throwaway folder under `~/scratch/wakeupjeff/runs/`. The second suite needs a logged-in desktop and briefly shows a test menu-bar icon.

After a change, run one real `wakeupjeff 1`, then look for the `REVERT` line in the log about a minute later.

## Test by hand

The suites don't cover these:

- a closed lid on battery, including sleeping through a deadline
- logging out, shutting down or restarting while the Mac is being kept awake
- `wakeupjeff setup` adding the rule with the real `sudo`
- macOS restarting the menu-bar app after a crash
- the first notification, which appears under Script Editor
- installing with real Homebrew
