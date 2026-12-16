#!/usr/bin/env bash
#
# Validate a complete MariaDB binary package set and write its manifests.
#
# Usage: verify-packages.sh OUTPUT_DIRECTORY EXPECTED_DEBIAN_VERSION
# Requires dpkg-deb and sha256sum. Accepts amd64/all, enforces exact versions and
# required core packages, then writes packages.tsv and SHA256SUMS in the output.
#
# Example (from debian/):
#   bash scripts/verify-packages.sh dist/debian-11-amd64/latest \
#       '1:10.6.29+maria~deb11'

set -euo pipefail

cd "${1:?output directory}"
version=${2:?expected Debian version}
[[ $version =~ ^1:(10\.(4|6))\.[0-9]+\+maria~deb(11|12)$ ]]
series=${BASH_REMATCH[1]}
shopt -s nullglob
packages=(*.deb *.ddeb *.udeb)
((${#packages[@]})) || {
    echo 'No binary packages' >&2
    exit 1
}
declare -A found
printf 'package\tversion\tarchitecture\tfilename\n' > packages.tsv
for f in "${packages[@]}"; do
    name=$(dpkg-deb -f "$f" Package)
    actual=$(dpkg-deb -f "$f" Version)
    arch=$(dpkg-deb -f "$f" Architecture)
    [[ $actual == "$version" && ( $arch == amd64 || $arch == all ) ]] || {
        echo "Unexpected metadata: $f ($actual $arch)" >&2
        exit 1
    }
    [[ ! -v found[$name] ]] || {
        echo "Duplicate package: $name" >&2
        exit 1
    }
    found[$name]=1
    printf '%s\t%s\t%s\t%s\n' "$name" "$actual" "$arch" "$f" >> packages.tsv
done
for name in \
    mariadb-server \
    mariadb-server-$series \
    mariadb-server-core-$series \
    mariadb-client \
    mariadb-client-$series \
    mariadb-client-core-$series \
    mariadb-common \
    mysql-common \
    libmariadb3 \
    mariadb-backup; do
    [[ -v found[$name] ]] || {
        echo "Missing expected package: $name" >&2
        exit 1
    }
done
files=("${packages[@]}" *.changes *.buildinfo)
sha256sum -- "${files[@]}" > SHA256SUMS
sha256sum --check SHA256SUMS
