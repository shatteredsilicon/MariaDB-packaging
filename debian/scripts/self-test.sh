#!/usr/bin/env bash
#
# Exercise package metadata and checksum verification with synthetic DEBs.
#
# Usage: self-test.sh [EXPECTED_DEBIAN_VERSION]
# Requires dpkg-deb and GNU coreutils, but no Docker, network or MariaDB binaries.
# Creates temporary fixtures and checks rejection of invalid package sets.
#
# Example (from debian/):
#   bash scripts/self-test.sh '1:10.4.42+maria~deb11'

set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
version=${1:-1:10.6.29+maria~deb12}
series=${version#*:}
series=${series%%+*}
series=${series%.*}
names=(
    mariadb-server
    mariadb-server-$series
    mariadb-server-core-$series
    mariadb-client
    mariadb-client-$series
    mariadb-client-core-$series
    mariadb-common
    mysql-common
    libmariadb3
    mariadb-backup
)
create() {
    local name=$1 ver=$2 arch=$3
    mkdir -p "$tmp/pkg/DEBIAN"
    printf 'Package: %s\nVersion: %s\nArchitecture: %s\nMaintainer: Test <test@example.invalid>\nDescription: synthetic fixture only\n' "$name" "$ver" "$arch" > "$tmp/pkg/DEBIAN/control"
    dpkg-deb --build "$tmp/pkg" "$tmp/$name.deb" >/dev/null
}
for name in "${names[@]}"; do
    create "$name" "$version" amd64
done
create mariadb-common "$version" all
bash "$root/scripts/verify-packages.sh" "$tmp" "$version" >/dev/null
(cd "$tmp" && sha256sum -c SHA256SUMS >/dev/null)
create libmariadb3 '1:10.6.28+maria~deb12' amd64
if bash "$root/scripts/verify-packages.sh" "$tmp" "$version" >/dev/null 2>&1; then
    echo 'FAIL: accepted wrong version'
    exit 1
fi
create libmariadb3 "$version" arm64
if bash "$root/scripts/verify-packages.sh" "$tmp" "$version" >/dev/null 2>&1; then
    echo 'FAIL: accepted wrong architecture'
    exit 1
fi
create libmariadb3 "$version" amd64
rm "$tmp/mariadb-server.deb"
if bash "$root/scripts/verify-packages.sh" "$tmp" "$version" >/dev/null 2>&1; then
    echo 'FAIL: accepted missing core package'
    exit 1
fi
printf 'PASS: metadata validation, SHA256, wrong version, wrong arch, missing package\n'
