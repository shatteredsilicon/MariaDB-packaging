#!/usr/bin/env bash
#
# Install and exercise freshly built MariaDB DEBs in a clean Debian container.
#
# Required environment: SUITE (bullseye or bookworm).
# Mount /packages and /builder-scripts read-only. Installs local core packages,
# checks exact versions, starts a private server, runs SQL and cleans up.
# Run as root in a disposable runtime container, never on the host.
#
# Example (from debian/ after a successful build):
#   make test-debian11

set -euo pipefail

export DEBIAN_FRONTEND=noninteractive
case "${SUITE:?}" in
    bullseye)
        release=11
        ;;
    bookworm)
        release=12
        ;;
    *)
        exit 1
        ;;
esac
. /etc/os-release
[[ $VERSION_CODENAME == "$SUITE" && $(dpkg --print-architecture) == amd64 ]]
cd /packages
upstream=$(sed -n 's/^version=//p' source.lock)
[[ $upstream =~ ^10\.(4|6)\.[0-9]+$ ]]
series=${upstream%.*}
version="1:${upstream}+maria~deb${release}"
sha256sum --check SHA256SUMS

# Keep maintainer scripts from trying to launch a daemon under non-systemd Docker.
printf '#!/bin/sh\nexit 101\n' > /usr/sbin/policy-rc.d
chmod 0755 /usr/sbin/policy-rc.d
bash /builder-scripts/configure-apt.sh "$SUITE"
apt-get -o Acquire::Retries=3 -o APT::Update::Error-Mode=any update
names=(
    mysql-common
    mariadb-common
    libmariadb3
    mariadb-client-core-$series
    mariadb-client-$series
    mariadb-server-core-$series
    mariadb-server-$series
    mariadb-client
    mariadb-server
    mariadb-backup
)
args=()
for name in "${names[@]}"; do
    file=$(awk -F '\t' -v p="$name" '$1==p {print $4}' packages.tsv)
    [[ -n $file && -f $file && $(dpkg-deb -f "$file" Version) == "$version" ]]
    args+=("/packages/$file")
done

# Explicit local paths prevent silent selection of Debian 12's MariaDB 10.11.
apt-get install -y --no-install-recommends "${args[@]}"
for name in "${names[@]}"; do
    [[ $(dpkg-query -W -f='${Version}' "$name") == "$version" ]]
done

# Start a fresh private data directory, independent of package-created /var/lib/mysql.
work=$(mktemp -d /tmp/mariadb-smoke.XXXXXX)
chown mysql:mysql "$work"
chmod 0700 "$work"
socket="$work/mysql.sock"
pid=''
cleanup() {
    rc=$?
    if [[ -n $pid ]]; then
        kill "$pid" 2>/dev/null || true
        wait "$pid" 2>/dev/null || true
    fi
    if ((rc != 0)) && [[ -f $work/error.log ]]; then
        cat "$work/error.log" >&2
    fi
    rm -rf -- "$work"
    exit "$rc"
}
trap cleanup EXIT

# MariaDB 10.4 packages may still use the historical mysql* command names.
choose() {
    command -v "$1" || command -v "$2"
}
install_db=$(choose mariadb-install-db mysql_install_db)
server=$(choose mariadbd mysqld)
admin=$(choose mariadb-admin mysqladmin)
client_bin=$(choose mariadb mysql)
"$install_db" --no-defaults --user=mysql --datadir="$work/data" --skip-test-db
"$server" --no-defaults --user=mysql --datadir="$work/data" --socket="$socket" \
    --pid-file="$work/mariadb.pid" --skip-networking --log-error="$work/error.log" &
pid=$!
ready=0
for ((i = 0; i < 60; i++)); do
    if "$admin" --no-defaults --socket="$socket" -uroot ping >/dev/null 2>&1; then
        ready=1
        break
    fi
    kill -0 "$pid" 2>/dev/null || break
    sleep 1
done
[[ $ready == 1 ]]
client=("$client_bin" --no-defaults --socket="$socket" -uroot --batch --skip-column-names)
server_version=$("${client[@]}" -e 'SELECT VERSION()')
[[ $server_version == "$upstream"-MariaDB* ]]
"${client[@]}" -e 'CREATE DATABASE smoke; CREATE TABLE smoke.t (id INT PRIMARY KEY) ENGINE=InnoDB; INSERT INTO smoke.t VALUES (42);'
[[ $("${client[@]}" -e 'SELECT id FROM smoke.t') == 42 ]]
"${client[@]}" -e 'DROP DATABASE smoke;'
"$admin" --no-defaults --socket="$socket" -uroot shutdown
wait "$pid"
pid=''
printf 'SMOKE PASS: %s on %s amd64\n' "$server_version" "$SUITE"
