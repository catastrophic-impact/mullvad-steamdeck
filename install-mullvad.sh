#!/usr/bin/env bash
# Install / update / uninstall the official Mullvad VPN app on SteamOS
# WITHOUT touching the read-only root filesystem.
#
# Everything lives in paths that survive SteamOS updates:
#   /opt/Mullvad VPN             (app + daemon + cli binaries)
#   /etc/systemd/system          (service units)
#   /etc/profile.d/mullvad.sh    (puts the CLI on PATH)
#   ~/.local/share/applications  (launcher)
#
# Usage:  ./install-mullvad.sh   (no sudo needed; it asks when required)
#         ./install-mullvad.sh [install|uninstall [--purge]]
# Re-run "install" after a SteamOS update if anything went missing; it is idempotent.
set -euo pipefail

FPR="A1198702FC3E0A09A9AE5B75D5A1D4F266DE8DDF"   # Mullvad code-signing key
BASE="https://mullvad.net/download/app/deb/latest"
KEY_URL="https://mullvad.net/media/mullvad-code-signing.asc"
APP="/opt/Mullvad VPN"
BIN="$APP/bin"
UNITS=(mullvad-daemon.service mullvad-early-boot-blocking.service)

# --- Step 1 (as the normal user): make sure a sudo password exists -------------
ensure_sudo_password() {
  local me; me="$(id -un)"
  id -nG | tr ' ' '\n' | grep -qx wheel \
    || { echo "User '$me' is not in the 'wheel' group, so sudo is not allowed. Aborting." >&2; exit 1; }
  local st; st="$(passwd -S "$me" 2>/dev/null | awk '{print $2}')"
  if [[ "$st" == "P" ]]; then return 0; fi
  echo "User '$me' has no usable password (status: ${st:-unknown}); sudo needs one."
  read -r -p "Set a password for '$me' now? [y/N] " yn
  [[ "$yn" =~ ^[Yy]$ ]] || { echo "Cannot continue without a password." >&2; exit 1; }
  passwd   # interactive; the script never sees what you type
  [[ "$(passwd -S "$me" | awk '{print $2}')" == "P" ]] \
    || { echo "Password still not set. Aborting." >&2; exit 1; }
}

# --- Step 2: re-run as root (sudo will prompt for the password) -----------------
if [[ $EUID -ne 0 ]]; then
  ensure_sudo_password
  exec sudo -- "$0" "$@"
fi
USER_NAME="${SUDO_USER:-}"
[[ -n "$USER_NAME" ]] || { echo "Run as your normal user (not a root shell); the script uses sudo itself." >&2; exit 1; }
USER_HOME="$(getent passwd "$USER_NAME" | cut -d: -f6)"
DESKTOP="$USER_HOME/.local/share/applications/mullvad-vpn.desktop"

cleanup() {
  systemctl disable --now mullvad-daemon.service 2>/dev/null || true
  systemctl disable mullvad-early-boot-blocking.service 2>/dev/null || true
  for u in "${UNITS[@]}"; do rm -f "/etc/systemd/system/$u"; done
  systemctl daemon-reload
  rm -f /etc/profile.d/mullvad.sh \
        "$DESKTOP" "$USER_HOME/Desktop/mullvad-vpn.desktop" \
        "$USER_HOME/.local/share/icons/hicolor/256x256/apps/mullvad-vpn.png"
  rm -rf "$APP"
}

do_uninstall() {
  cleanup
  if [[ "${2:-}" == "--purge" ]]; then
    rm -rf /etc/mullvad-vpn /var/cache/mullvad-vpn /var/log/mullvad-vpn \
           "$USER_HOME/.config/Mullvad VPN"
    echo "Uninstalled and purged all settings/logs (you will need to log in again if you reinstall)."
  else
    echo "Uninstalled. Settings were kept; use '--purge' to remove them too."
  fi
}

do_install() {
  local tmp; tmp="$(mktemp -d)"; trap "rm -rf '$tmp'" EXIT
  cd "$tmp"
  if [[ -d "$APP" || -e /etc/systemd/system/mullvad-daemon.service ]]; then
    echo "==> Existing install found (${APP}); it will be removed and replaced."
    [[ -x "$BIN/mullvad" ]] && "$BIN/mullvad" --version 2>/dev/null | sed 's/^/    current: /' || true
    cleanup   # account/settings are kept, so you stay logged in
  fi
  echo "==> Downloading latest .deb and signature"
  curl -fsSL -o m.deb "$BASE"
  curl -fsSL -o m.deb.asc "$BASE/signature"
  curl -fsSL -o key.asc "$KEY_URL"

  echo "==> Verifying signature"
  export GNUPGHOME="$tmp/gnupg"; mkdir -m700 "$GNUPGHOME"
  gpg --batch --quiet --import key.asc
  gpg --batch --with-colons --fingerprint | grep -q "^fpr:::::::::$FPR:" \
    || { echo "Signing key fingerprint mismatch, aborting." >&2; exit 1; }
  gpg --batch --status-fd 1 --verify m.deb.asc m.deb 2>/dev/null | awk -v f="$FPR" '/^\[GNUPG:\] VALIDSIG/ && $NF==f {ok=1} END{exit !ok}' \
    || { echo "Bad signature, aborting." >&2; exit 1; }

  echo "==> Extracting"
  mkdir x && ar x --output=x m.deb 2>/dev/null || (cd x && ar x ../m.deb)
  mkdir root && tar -xf x/data.tar.* -C root

  echo "==> Installing to $APP"
  cp -a "root/opt/Mullvad VPN" "$APP"
  mkdir -p "$BIN"
  cp -a root/usr/bin/mullvad root/usr/bin/mullvad-daemon root/usr/bin/mullvad-exclude "$BIN/"
  ln -sf "$APP/resources/mullvad-problem-report" "$BIN/mullvad-problem-report"
  chown -R root:root "$APP"
  chmod 4755 "$BIN/mullvad-exclude"
  # Electron sandbox helper must be setuid root. If /opt is mounted nosuid this is
  # ineffective and the launcher below falls back to --no-sandbox.
  chmod 4755 "$APP/chrome-sandbox"

  # /usr is read-only on SteamOS, so put the CLI on PATH via /etc/profile.d instead.
  cat > /etc/profile.d/mullvad.sh <<EOF2
case ":\$PATH:" in *":$BIN:"*) ;; *) export PATH="\$PATH:$BIN" ;; esac
EOF2

  echo "==> Installing systemd units"
  for u in "${UNITS[@]}"; do
    sed -e "s#/usr/bin/mullvad-daemon#\"$BIN/mullvad-daemon\"#" \
        -e "s#^RequiresMountsFor=.*#RequiresMountsFor=/opt#" \
        "root/usr/lib/systemd/system/$u" > "/etc/systemd/system/$u"
  done
  systemctl daemon-reload
  systemctl enable mullvad-early-boot-blocking.service mullvad-daemon.service
  systemctl restart mullvad-daemon.service

  echo "==> Installing launcher"
  local sandbox_flag=""
  if findmnt -T "$APP" -no OPTIONS | grep -qw nosuid; then sandbox_flag=" --no-sandbox"; fi
  install -d -o "$USER_NAME" "$(dirname "$DESKTOP")"
  sed -e "s#^Exec=.*#Exec=\"$APP/mullvad-vpn\"$sandbox_flag %U#" \
      root/usr/share/applications/mullvad-vpn.desktop > "$DESKTOP"
  mkdir -p "$USER_HOME/.local/share/icons/hicolor/256x256/apps"
  cp root/usr/share/icons/hicolor/256x256/apps/mullvad-vpn.png "$USER_HOME/.local/share/icons/hicolor/256x256/apps/"
  chown -R "$USER_NAME" "$USER_HOME/.local/share/icons" "$DESKTOP"
  chmod +x "$DESKTOP"
  if [[ -d "$USER_HOME/Desktop" ]]; then   # also put an icon on the desktop
    install -o "$USER_NAME" -m755 "$DESKTOP" "$USER_HOME/Desktop/mullvad-vpn.desktop"
  fi
  "$BIN/mullvad" --version 2>/dev/null | sed 's/^/    installed: /' || true

  echo "Done. Open a NEW terminal (or run: export PATH="$PATH:$BIN"), then: mullvad status
   Log in with: mullvad account login <number>"
}

case "${1:-install}" in
  install) do_install ;;
  uninstall) do_uninstall "$@" ;;
  *) echo "usage: $0 [install|uninstall]" >&2; exit 2 ;;
esac
