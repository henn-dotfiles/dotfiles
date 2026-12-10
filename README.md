# dotfiles

labwc and [DMS](https://github.com/duxlabs-dev/dux-shell) on Ubuntu 26.04,
with Windows-style snapping, display modes and shortcuts.

## Install

[henn-dotfiles/desktop](https://github.com/henn-dotfiles/desktop) builds the
desktop and installs these dotfiles:

```sh
git clone https://github.com/henn-dotfiles/desktop.git
cd desktop
./install.sh
```

Then log out and pick "labwc (henn)" on the login screen. If it doesn't start,
pick your old session there; it is not removed.

With the desktop already built, clone this repo to `~/dotfiles` and run
`./install.sh`. Running it again is safe.

## What goes where

| Directory | Installed |
|---|---|
| `home/` | Linked into `$HOME` with stow, so edits show up in git |
| `seed/` | Copied to `$HOME` if missing. DMS rewrites these settings itself |
| `system/` | Copied to `/` |
| `greeter/` | Copied to `/` if greetd and dms-greeter are set up |
| `hosts/<name>/` | Copied to `/` on that laptop model only |
| `src/` | A small helper for the screen sharing picker |

`install.sh` moves files it replaces to `~/.local/state/henn-dotfiles/backup`
(home) and `/var/backups/henn-dotfiles` (system).

`./install.sh collect` copies changed `seed/`, `system/`, `greeter/` and
`hosts/` files from the machine back into the repo, over any uncommitted edits
to them.

## Your own settings

These files are not in the repo:

- `~/.config/labwc/environment.d/*.env`: environment variables, for example
  `QT_FONT_DPI=120`.
- `~/.config/labwc/autostart.local`: shell commands run at login.

For another laptop model, add `hosts/<name>/` with a `product_version` file
that holds the output of `cat /sys/class/dmi/id/product_version`.

## Keys

Tap Super for the launcher. Super+T opens a terminal, Super+P the display
modes and Super+Shift+/ the list of shortcuts. Super+Shift+P needs the
separate `phone-display`, which is not published.
