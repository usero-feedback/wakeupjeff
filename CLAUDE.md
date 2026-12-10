# Wake Up Jeff

## Release

1. Run both test suites (`docs/tests.md`).
2. Change the version in `url` and `root_url` in `packaging/homebrew/wakeupjeff.rb`. Commit and push `main`.
3. `git tag vX.Y.Z && git push origin vX.Y.Z`. CI tests it, builds the bottle and publishes the release.
4. Homebrew picks it up within the hour. To do it now: `gh workflow run update.yml -R usero-feedback/homebrew-tap`.

If CI fails there's no release yet. Fix it, push `main` and move the tag.

## Safety

- The real tool changes a system-wide sleep setting. Test with the stand-ins in `tests/shims`, never real `sudo`, `pmset` or `launchctl`.
- Don't run `wakeupjeff setup` or `wakeupjeff uninstall` unless the user asks.
