#!/usr/bin/env bash
#
# Build MariaDB binary DEBs inside the selected Debian builder image.
#
# Run as root in the disposable container; compilation runs as the builder user.
# Required environment: SUITE, JOBS, HOST_UID, HOST_GID.
# Mounts: /input (locked source, read-only), /out (artifacts and source.lock),
# and /ccache (persistent compiler cache). BUILD_OK is written after validation.
#
# Example (from debian/ on the host):
#   make build-debian11 REF=refs/tags/mariadb-10.6.29 JOBS=4

set -euo pipefail

umask 022
: "${SUITE:?}" "${JOBS:?}" "${HOST_UID:?}" "${HOST_GID:?}"
case "$SUITE" in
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
[[ $(dpkg --print-architecture) == amd64 && $(lsb_release -sc) == "$SUITE" ]]
[[ $JOBS =~ ^[1-9][0-9]*$ && $HOST_UID =~ ^[0-9]+$ && $HOST_GID =~ ^[0-9]+$ ]]
# Restore host ownership even when compilation fails.
trap 'chown -R "$HOST_UID:$HOST_GID" /out /ccache' EXIT
mkdir -p /work/src /work/deps /ccache
cp -a /input/. /work/src/
chown -R builder:builder /work /ccache

# Run upstream preparation on the disposable copy; never modify the host checkout.
cd /work/src
actual=$(runuser -u builder -- git rev-parse HEAD)
[[ $actual == "$(sed -n 's/^commit=//p' /out/source.lock)" ]]
[[ ! -d storage/columnstore/columnstore/debian ]]
version=$(sed -n 's/^version=//p' /out/source.lock)
[[ $version =~ ^10\.(4|6)\.[0-9]+$ ]]
export DEBIAN_FRONTEND=noninteractive
apt-get -o Acquire::Retries=3 -o APT::Update::Error-Mode=any update

# Older 10.4 autobake does not implement the preparation-only switch.
# Extract its existing preparation phase, failing closed if the known boundary changes.
if grep -q AUTOBAKE_PREP_CONTROL_RULES_ONLY debian/autobake-deb.sh; then
    runuser -u builder -- env AUTOBAKE_PREP_CONTROL_RULES_ONLY=1 bash debian/autobake-deb.sh
else
    [[ ${version%.*} == 10.4 ]]
    awk '
        /^# Adjust changelog, add new version$/ { n++; exit }
        { print }
        END { if (n != 1) exit 1 }
    ' debian/autobake-deb.sh > /work/prepare-legacy.sh
    runuser -u builder -- bash /work/prepare-legacy.sh
    # Legacy autobake overwrites DEB_BUILD_OPTIONS and hardcodes nproc.
    python3 /usr/local/bin/adapt-legacy.py debian/autobake-deb.sh
fi

# 10.4 legacy control references GPLv2 readline, absent in Bullseye/Bookworm.
# Its CMake explicitly supports system libedit or the bundled GPLv2 readline.
# Do not substitute modern GPLv3 GNU readline or pull old distro binaries.
if [[ ${version%.*} == 10.4 ]] && grep -qw libreadline-gplv2-dev debian/control; then
    sed -i 's/\blibreadline-gplv2-dev\b/libedit-dev/g' debian/control
fi
cp debian/control /out/build-control

# Use the fork's actual control file, not apt build-dep mariadb (wrong release on Bookworm).
# A separate directory keeps the synthetic dependency DEB out of the output set.
cd /work/deps
mk-build-deps --install --remove \
    --tool 'apt-get -y --no-install-recommends -o Debug::pkgProblemResolver=yes' \
    /work/src/debian/control
cd /work/src
dpkg-checkbuilddeps

# Record the toolchain and dependency versions for release traceability.
{
    cat /etc/os-release
    dpkg-architecture
    gcc --version
    cmake --version
    printf 'jobs=%s\n' "$JOBS"
} > /out/build-environment.txt
dpkg-query -W -f='${binary:Package}\t${Version}\n' | LC_ALL=C sort > /out/build-dependencies.tsv
mkdir -p /out/apt-config
if [[ -f /etc/apt/sources.list ]]; then
    cp /etc/apt/sources.list /out/apt-config/
fi
cp -a /etc/apt/sources.list.d /out/apt-config/

# Binary packages only (-b), including Architecture: all and debug packages if generated.
# The upstream script adds nocheck and runs dpkg-buildpackage itself.
runuser -u builder -- env HOME=/home/builder CCACHE_DIR=/ccache CCACHE_MAXSIZE=10G \
    DEB_BUILD_OPTIONS="parallel=$JOBS" JOBS="$JOBS" BUILDPACKAGE_FLAGS=-b \
    DEBFULLNAME='Local MariaDB Builder' DEBEMAIL=builder@localhost \
    bash debian/autobake-deb.sh

# Collect only artifacts generated in the disposable build tree.
shopt -s nullglob
artifacts=(
    /work/*.deb
    /work/*.udeb
    /work/*.ddeb
    /work/*.changes
    /work/*.buildinfo
)
((${#artifacts[@]}))
cp -- "${artifacts[@]}" /out/
cp debian/changelog /out/built-changelog
if [[ -f builddir/CMakeCache.txt ]]; then
    cp builddir/CMakeCache.txt /out/
fi
runuser -u builder -- env CCACHE_DIR=/ccache ccache --show-stats || true
verify-packages.sh /out "1:${version}+maria~deb${release}"
touch /out/BUILD_OK
