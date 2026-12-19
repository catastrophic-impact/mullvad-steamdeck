#!/usr/bin/env bash
# Remove Mullvad VPN (app, daemon, units, CLI links, menu + desktop shortcuts).
# Add --purge to also delete settings, logs and account login.
exec "$(dirname "$(readlink -f "$0")")/install-mullvad.sh" uninstall "$@"
