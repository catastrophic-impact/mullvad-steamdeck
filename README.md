# mullvad-steamdeck

Installs the official [Mullvad VPN](https://mullvad.net/) app (GUI, CLI and daemon) on a Steam Deck / SteamOS **without disabling the read-only root filesystem**, and survives SteamOS updates.

Unofficial and not affiliated with Mullvad. Status: early; use at your own risk.

## Why not Flatpak or pacman?
The Mullvad daemon needs root, firewall (nftables) control and a systemd service, which a Flatpak sandbox can't provide. Mullvad only ships `.deb`/`.rpm`, so the installer uses the official `.deb` purely as an archive (no Debian tools needed).

## Usage
Run as your normal user, without `sudo` (the script asks for it when needed):

```
./install-mullvad.sh                 # install, or update an existing install
./uninstall-mullvad.sh               # remove app, services and shortcuts (keeps settings/login)
./uninstall-mullvad.sh --purge       # also remove settings, logs and login
```

Open a new terminal afterwards, then `mullvad account login <number>` and `mullvad connect`. The GUI is in the app menu (Desktop Mode) and on the desktop. Game Mode is not set up.

## What it does
1. Checks you can use `sudo`. If your account has no password (the Deck default), it offers to run `passwd` for you.
2. Downloads the latest official `.deb` and verifies its GPG signature against Mullvad's pinned signing-key fingerprint. It aborts on any mismatch.
3. If Mullvad is already installed, removes it first (settings are kept), so re-running is the update process.
4. Installs only to locations that persist across SteamOS updates:

| What | Where |
|---|---|
| App, daemon, CLI | `/opt/Mullvad VPN` |
| systemd services (incl. early-boot kill switch) | `/etc/systemd/system` |
| CLI on `PATH` | `/etc/profile.d/mullvad.sh` |
| Launcher and icon | `~/.local/share/` and `~/Desktop` |

## Files
- `install-mullvad.sh` installs, updates and (via `uninstall`) removes everything.
- `uninstall-mullvad.sh` thin wrapper for `install-mullvad.sh uninstall`.
- `changes.txt` short change log.
