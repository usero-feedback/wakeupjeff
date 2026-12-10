# Install from a checkout

1. Run `xcode-select --install` if you don't have the command line tools. The menu-bar icon is built with `swiftc`.
2. Add this to `~/.zshrc`, with the folder's real path: `[[ -r <path>/wakeupjeff.zsh ]] && source <path>/wakeupjeff.zsh`
3. Open a new terminal and run `wakeupjeff setup`.

To do step 3 by hand:

```
<path>/install-sudoers.sh --check     # read the rule first
<path>/install-sudoers.sh             # asks for your password
<path>/indicator/install.sh
```

After an update, run `wakeupjeff setup` again to rebuild the menu-bar icon. If you move the folder, change its path in `~/.zshrc`.

## Uninstall

Run `wakeupjeff uninstall`, then remove the line from `~/.zshrc`.

By hand:

```
wakeupjeff off
<path>/indicator/install.sh --uninstall
<path>/install-sudoers.sh --uninstall
pmset -g | grep SleepDisabled         # should read 0
```
