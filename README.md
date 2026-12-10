# Wake Up Jeff

Your Mac is Jeff. Shut the lid and he nods off, even with an AI agent halfway through a job.

Wake Up Jeff keeps a MacBook awake with the lid closed, on battery, for as long as you say. Then it puts normal sleep back. No App Store, no Apple login.

`caffeinate` can't do that. On battery, macOS still sleeps when the lid shuts.

```
brew install usero-feedback/tap/wakeupjeff
wakeupjeff setup
```

Setup asks for your Mac password once and adds a menu-bar icon.

**Heat:** a closed Mac can't cool itself well. Never use this in a closed bag. Leave it out in the open.

## Use

```
wakeupjeff              # 30 minutes
wakeupjeff 45           # 45 minutes
wakeupjeff on           # until you stop it
wakeupjeff off          # back to normal sleep
wakeupjeff status       # what's going on
```

Anything over 240 minutes asks you first. An AI agent can't answer that question, so it gets a refusal and the exact command to run once you say yes. [SKILL.md](SKILL.md) tells agents the rest.

## Menu bar

<img src="docs/images/menu.png" width="477" alt="The menu while a timer runs: Jeff is awake until 20:50, even with the lid closed. Stop. Change to 30 minutes, 1 hour, 2 hours, 4 hours or Indefinitely. Stop and quit Wake Up Jeff.">

| Icon | Meaning |
| --- | --- |
| Moon | Normal sleep |
| Cup and `1:23:45` | Awake until the countdown ends |
| Cup and `∞` | Awake until you stop it |
| Warning and `AWAKE, no timer` | Awake with no timer running. The menu says why |
| `?` | It can't read your Mac's sleep setting |

## Safety

- On battery at 10% or below, sleep comes back by itself.
- It only undoes what it set. If another app is keeping your Mac awake, that carries on until you choose Stop or start a timer of your own.
- Quitting from the menu, logging out, shutting down or restarting puts normal sleep back first.
- The password adds a rule for two commands, sleep off and sleep on. Nothing is left running as root.
- A crash can leave sleep turned off until you log in again. Run `wakeupjeff status` after one.
- Not yet tested on this version: a restart, and the timer ending with the lid shut.

## Uninstall

```
wakeupjeff uninstall
brew uninstall wakeupjeff
```

Run them in that order. The first one puts normal sleep back and removes the menu-bar icon, which `brew uninstall` leaves behind.

## More

- [How it works](docs/how-it-works.md)
- [Install from a checkout](docs/install-from-checkout.md)
- [Troubleshooting](docs/troubleshooting.md): the log, finding another app that blocks sleep, doing it by hand
- [Tests](docs/tests.md)

Free under the [MIT license](LICENSE).

Made by Will, who builds [Usero](https://usero.io).
