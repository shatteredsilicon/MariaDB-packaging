#!/usr/bin/env bash
#
# Test source selection and locking against an isolated local Git repository.
#
# Requires Git and GNU coreutils. No network or Docker is used; the upstream
# URL is rewritten only in the temporary Git configuration. Tests tag/branch
# selection, checkout reuse and rejection of conflicting refs/versions.
#
# Example (from debian/):
#   bash scripts/test-source.sh

set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export GIT_CONFIG_GLOBAL="$tmp/gitconfig" GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=Fixture GIT_AUTHOR_EMAIL=fixture@example.invalid GIT_COMMITTER_NAME=Fixture GIT_COMMITTER_EMAIL=fixture@example.invalid
up="$tmp/upstream"
mkdir -p "$up/debian" "$tmp/builder/scripts"
git -C "$up" init -q
printf 'MYSQL_VERSION_MAJOR=10\nMYSQL_VERSION_MINOR=6\nMYSQL_VERSION_PATCH=29\nSERVER_MATURITY=stable\n' > "$up/VERSION"
touch "$up/debian/autobake-deb.sh" "$up/debian/control"
git -C "$up" add .
git -C "$up" commit -qm fixture
git -C "$up" tag mariadb-10.6.29
git -C "$up" tag mariadb-10.6.30
git -C "$up" branch 10.6
# The production URL is unchanged; Git rewrites it only inside this fixture.
git config --global "url.file://$up.insteadOf" https://github.com/shatteredsilicon/mariadb-server.git
cp "$root/scripts/prepare-source.sh" "$tmp/builder/scripts/"
cd "$tmp/builder"
REF=refs/tags/mariadb-10.6.29 bash scripts/prepare-source.sh >/dev/null
REF=refs/tags/mariadb-10.6.29 bash scripts/prepare-source.sh >/dev/null
grep -qx 'version=10.6.29' source/source.lock
if REF=refs/heads/10.6 bash scripts/prepare-source.sh >/dev/null 2>&1; then
    echo 'FAIL: accepted changed ref'
    exit 1
fi
rm -rf source
if REF=refs/tags/mariadb-10.6.30 bash scripts/prepare-source.sh >/dev/null 2>&1; then
    echo 'FAIL: accepted tag/version mismatch'
    exit 1
fi
REF=refs/heads/10.6 bash scripts/prepare-source.sh >/dev/null
grep -qx 'version=10.6.29' source/source.lock
grep -qx 'ref=refs/heads/10.6' source/source.lock
printf 'PASS: exact ref, locked reuse, branch version, tag/version mismatch rejection\n'
