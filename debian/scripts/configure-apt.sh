#!/usr/bin/env bash
#
# Configure APT for a supported Debian build or smoke-test container.
#
# Usage: configure-apt.sh bullseye|bookworm
# Bullseye uses the official archives; Bookworm retains the image's sources.
# This replaces Bullseye sources and clears cached APT lists. Run as root only
# inside a disposable container, before apt-get update.
#
# Example (inside a Debian 11 container):
#   bash /builder-scripts/configure-apt.sh bullseye

set -euo pipefail
case "${1:?suite}" in
    bullseye)
        # Disable expiry checks only for the frozen archive repositories.
        rm -f /etc/apt/sources.list.d/*.list /etc/apt/sources.list.d/*.sources
        printf '%s\n' \
            'deb [check-valid-until=no] http://archive.debian.org/debian bullseye main' \
            'deb [check-valid-until=no] http://archive.debian.org/debian bullseye-updates main' \
            'deb [check-valid-until=no] http://archive.debian.org/debian-security bullseye-security main' > /etc/apt/sources.list
        ;;
    bookworm)
        ;;
    *)
        exit 1
        ;;
esac
rm -rf /var/lib/apt/lists/*
