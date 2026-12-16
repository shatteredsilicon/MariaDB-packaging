#!/usr/bin/env bash
#
# Fetch or validate an immutable MariaDB source checkout for DEB builds.
#
# REF selects a fully qualified tag or branch. EXPECTED_VERSION and
# EXPECTED_COMMIT optionally constrain the checkout. The source.lock records
# version, commit and submodule revisions; ColumnStore is intentionally excluded.
# An existing checkout is reused only when it matches the lock and is clean.
#
# Example (from debian/):
#   REF=refs/tags/mariadb-10.6.29 bash scripts/prepare-source.sh

set -euo pipefail

cd "$(dirname "$0")/.."
repo=https://github.com/shatteredsilicon/mariadb-server.git
ref=${REF:?Set REF to refs/tags/mariadb-X.Y.Z or refs/heads/BRANCH}
case "$ref" in
    refs/tags/mariadb-*)
        tag_version=${ref#refs/tags/mariadb-}
        [[ $tag_version =~ ^10\.(4|6)\.[0-9]+$ ]] || exit 1
        ;;
    refs/heads/*)
        tag_version=
        ;;
    *)
        echo "Use a fully qualified tag or branch ref" >&2
        exit 1
        ;;
esac
git check-ref-format "$ref"
[[ -z ${EXPECTED_VERSION:-} || -z $tag_version || $EXPECTED_VERSION == "$tag_version" ]]
expected_version=${tag_version:-${EXPECTED_VERSION:-}}
expected=${EXPECTED_COMMIT:-}
source_dir=source/mariadb-server
# Serialize checkout creation and validation within this workspace.
mkdir -p source
exec 9>source/.lock
flock 9

# Read the numeric upstream version without evaluating the VERSION file as shell.
read_version() {
    awk -F= '
        /^MYSQL_VERSION_MAJOR=/ { a = $2 }
        /^MYSQL_VERSION_MINOR=/ { b = $2 }
        /^MYSQL_VERSION_PATCH=/ { c = $2 }
        END { print a "." b "." c }
    ' "$1"
}

# Check source identity and submodule integrity before reuse or promotion.
validate() {
    local dir=$1 actual
    actual=$(read_version "$dir/VERSION")
    [[ $actual =~ ^10\.(4|6)\.[0-9]+$ ]] || {
        echo "Unsupported source version: $actual" >&2
        return 1
    }
    [[ -z $expected_version || $actual == "$expected_version" ]] || {
        echo "Expected $expected_version; got $actual" >&2
        return 1
    }
    local extra
    extra=$(sed -n 's/^MYSQL_VERSION_EXTRA=//p' "$dir/VERSION")
    [[ -z $extra || $extra == '""' || $extra == "''" ]] || {
        echo "Non-numeric upstream version suffix unsupported: $extra" >&2
        return 1
    }
    [[ -f $dir/debian/autobake-deb.sh && -f $dir/debian/control ]] || return 1
    [[ -z $expected || $(git -C "$dir" rev-parse HEAD) == "$expected" ]] || {
        echo 'Commit mismatch' >&2
        return 1
    }
    [[ -z $(git -C "$dir" status --porcelain --untracked-files=all --ignore-submodules=none) ]] || {
        echo 'Source checkout is dirty' >&2
        return 1
    }
    # Require all declared submodules except the intentionally excluded ColumnStore.
    local status
    status=$(git -C "$dir" submodule status --recursive)
    if printf '%s\n' "$status" | grep -E '^[-+U]' | \
        grep -vE '^-[0-9a-f]+ storage/columnstore/columnstore( |$)'; then
        echo 'Missing or mismatched submodules' >&2
        return 1
    fi
    [[ ! -d "$dir/storage/columnstore/columnstore/debian" ]] || {
        echo 'Unexpected ColumnStore checkout' >&2
        return 1
    }
}

# Reuse the locked revision rather than silently fetching a newer branch tip.
if [[ -d $source_dir ]]; then
    [[ -f source/source.lock ]] || {
        echo 'Missing source.lock; move source/ aside and refetch' >&2
        exit 1
    }
    [[ $(sed -n 's/^ref=//p' source/source.lock) == "$ref" ]] || {
        echo 'REF changed; move source/ aside before fetching a new revision' >&2
        exit 1
    }
    [[ $(sed -n 's/^commit=//p' source/source.lock) == "$(git -C "$source_dir" rev-parse HEAD)" ]] || {
        echo 'Source lock mismatch' >&2
        exit 1
    }
    validate "$source_dir"
    [[ $(sed -n 's/^version=//p' source/source.lock) == "$(read_version "$source_dir/VERSION")" ]]
    echo "Using locked source: $(git -C "$source_dir" rev-parse HEAD)"
    exit 0
fi

[[ ! -e source/source.lock ]] || {
    echo 'Orphaned source.lock; move source/ aside' >&2
    exit 1
}
tmp=$(mktemp -d source/.fetch.XXXXXX)
trap 'rm -rf -- "$tmp"' EXIT
# Fetch only the requested ref and detach, so both builds share the same revision.
git -C "$tmp" init -q
git -C "$tmp" remote add origin "$repo"
git -C "$tmp" fetch --depth=1 origin "$ref"
git -C "$tmp" checkout --detach FETCH_HEAD
if [[ -f $tmp/.gitmodules ]]; then
    while read -r key path; do
        [[ $path == storage/columnstore/columnstore ]] && continue
        git -C "$tmp" submodule update --init --recursive -- "$path"
    done < <(git -C "$tmp" config --file .gitmodules --get-regexp '^submodule\..*\.path$')
fi
validate "$tmp"

# Write the lock only after the temporary checkout passes validation.
{
    printf 'repository=%s\nref=%s\ncommit=%s\n' "$repo" "$ref" "$(git -C "$tmp" rev-parse HEAD)"
    printf 'version=%s\ncolumnstore=excluded\n' "$(read_version "$tmp/VERSION")"
    git -C "$tmp" submodule status --recursive
} > source/source.lock.tmp
mv "$tmp" "$source_dir"
mv source/source.lock.tmp source/source.lock
cat source/source.lock
