#!/usr/bin/env bash

set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
spec_file="$script_dir/../SPECS/MariaDB.spec"

usage() {
  cat >&2 <<'USAGE'
Usage: prep-mariadb.sh <branch|tag> <upstream-ref> <package-version>

Examples:
  prep-mariadb.sh branch 10.4.41 10.4.41
  prep-mariadb.sh tag mariadb-10.4.34 10.4.34
  prep-mariadb.sh branch 10.6.29 10.6.29
USAGE
}

fail() {
  echo "error: $*" >&2
  exit 1
}

read_spec_global() {
  local macro_name="$1"
  awk -v macro_name="$macro_name" '
    $1 == "%global" && $2 == macro_name { print $3; found=1; exit }
    END { if (!found) exit 1 }
  ' "$spec_file"
}

download() {
  local url="$1"
  local output="$2"

  echo "Downloading: $url"
  wget --tries=3 --timeout=30 --no-verbose -O "$output" "$url"
  test -s "$output" || fail "downloaded file is empty: $output"
}

source_kind="${1:-}"
source_ref="${2:-}"
package_version="${3:-}"

if [[ -z "$source_kind" || -z "$source_ref" || -z "$package_version" ]]; then
  usage
  exit 2
fi

[[ -f "$spec_file" ]] || fail "spec file not found: $spec_file"
[[ "$source_kind" == "branch" || "$source_kind" == "tag" ]] || \
  fail "source kind must be 'branch' or 'tag': $source_kind"
[[ "$source_ref" =~ ^[A-Za-z0-9._/-]+$ ]] || \
  fail "upstream ref contains unsupported characters: $source_ref"
[[ "$source_ref" != /* && "$source_ref" != */ && "$source_ref" != *//* && "$source_ref" != *..* ]] || \
  fail "upstream ref has an unsafe path form: $source_ref"
[[ "$package_version" =~ ^[0-9]+([.][0-9]+){2,3}$ ]] || \
  fail "package version must look like 10.4.34 or 10.4.34.1: $package_version"

case "$package_version" in
  10.4.*) source_series=10.4 ;;
  10.6.*) source_series=10.6 ;;
  *) fail "unsupported MariaDB package series: $package_version" ;;
esac

# Jenkins updates the working spec before source preparation. Refuse to
# generate an archive for a different version than the one the SRPM will use.
spec_version="$(read_spec_global mariadb_version)" || \
  fail "unable to read mariadb_version from $spec_file"
[[ "$spec_version" == "$package_version" ]] || \
  fail "spec version $spec_version differs from requested $package_version"

# The spec has exactly one active libmariadb_commit definition per series.
# Select it from the dedicated %if 0%{?mariadb_10_6} block, so the spec is
# the only source of truth for both Connector/C pins.
read_connector_pin() {
  awk -v series="$source_series" '
    $1 == "%if" && $2 == "0%{?mariadb_10_6}" && NF == 2 {
      in_pin_block=1; in_else=0; next
    }
    in_pin_block && $1 == "%else" { in_else=1; next }
    in_pin_block && $1 == "%endif" { in_pin_block=0; next }
    in_pin_block && $1 == "%global" && $2 == "libmariadb_commit" {
      if ((series == "10.6" && !in_else) ||
          (series == "10.4" && in_else)) {
        print $3
        count++
      }
    }
    END { if (count != 1) exit 1 }
  ' "$spec_file"
}

libmariadb_commit="$(read_connector_pin)" || \
  fail "unable to read the $source_series Connector/C pin from $spec_file"
[[ "$libmariadb_commit" =~ ^[0-9a-f]{8,40}$ ]] || \
  fail "invalid Connector/C commit pin: $libmariadb_commit"

case "$source_kind" in
  branch)
    ref_namespace="heads"
    ;;
  tag)
    ref_namespace="tags"
    ;;
esac

source_archive="mariadb-server-mariadb-${package_version}.tar.gz"
connector_archive="mariadb-connector-c-${libmariadb_commit}.tar.gz"

cd "$script_dir"
rm -f -- \
  mariadb-server-mariadb-*.tar.gz \
  mariadb-connector-c-*.tar.gz

tmp_dir="$(mktemp -d)"
trap 'rm -rf -- "$tmp_dir"' EXIT

extract_dir="$tmp_dir/extract"
normalized_root="mariadb-server-mariadb-${package_version}"
mkdir -p -- "$extract_dir"

if [[ "$source_series" == '10.6' ]]; then
  # GitHub archive downloads omit git submodule contents. Use a checkout and
  # materialize each submodule at the SHA pinned by the server source commit.
  command -v git >/dev/null || fail 'git is required to package MariaDB 10.6'
  git clone --depth 1 --single-branch --branch "$source_ref" \
    https://github.com/shatteredsilicon/mariadb-server.git \
    "$extract_dir/$normalized_root"

  source_tree="$extract_dir/$normalized_root"
  # Prevent an old or unbumped source branch from producing a misleading RPM.
  actual_server_version="$(awk -F= '
    /^MYSQL_VERSION_MAJOR=/ { major=$2 }
    /^MYSQL_VERSION_MINOR=/ { minor=$2 }
    /^MYSQL_VERSION_PATCH=/ { patch=$2 }
    END { if (major != "" && minor != "" && patch != "")
            printf "%s.%s.%s", major, minor, patch }
  ' "$source_tree/VERSION")"
  [[ "$actual_server_version" == "$package_version" ]] || \
    fail "server VERSION $actual_server_version does not match RPM $package_version"

  # Populate all server submodules except unused wolfSSL. Keep the list
  # derived from .gitmodules so new storage-engine dependencies are included.
  mapfile -t submodule_paths < <(
    git -C "$source_tree" config -f .gitmodules --get-regexp '^submodule\..*\.path$' |
      awk '$2 != "extra/wolfssl/wolfssl" { print $2 }'
  )
  (( ${#submodule_paths[@]} > 0 )) || fail 'no required submodules found'

  # Fetch Connector/C from our fork without changing tracked .gitmodules.
  connector_fork_url='https://github.com/shatteredsilicon/mariadb-connector-c.git'
  connector_path="$(git -C "$source_tree" config -f .gitmodules \
    --get submodule.libmariadb.path)" || \
    fail 'libmariadb submodule is not declared in .gitmodules'
  [[ "$connector_path" == 'libmariadb' ]] || \
    fail "unexpected libmariadb submodule path: $connector_path"
  git -C "$source_tree" submodule init -- "${submodule_paths[@]}"
  git -C "$source_tree" config submodule.libmariadb.url "$connector_fork_url"
  git -C "$source_tree" submodule update --init --recursive --jobs 4 -- \
    "${submodule_paths[@]}"

  # Resolve the short pin to a full commit, then compare it with the exact
  # server gitlink. An unknown or ambiguous short SHA must fail the build.
  actual_connector="$(git -C "$source_tree/libmariadb" rev-parse HEAD)"
  pinned_connector="$(git -C "$source_tree/libmariadb" \
    rev-parse --verify "${libmariadb_commit}^{commit}")" || \
    fail "10.6 Connector/C pin $libmariadb_commit is missing or ambiguous"
  [[ "$actual_connector" == "$pinned_connector" ]] || \
    fail "10.6 libmariadb gitlink $actual_connector does not match pinned $libmariadb_commit"

  {
    printf '# server commit: %s\n' "$(git -C "$source_tree" rev-parse HEAD)"
    printf '# libmariadb source: %s\n' "$connector_fork_url"
    git -C "$source_tree" submodule status --recursive
  } > "$source_tree/PACKAGING-SUBMODULES.txt"
  # An uninitialized wolfSSL gitlink is intentional; all others must match.
  if ! awk '
    /^[+-U]/ && !(substr($0, 1, 1) == "-" &&
                  $2 == "extra/wolfssl/wolfssl") {
      print "Invalid submodule state: " $0 > "/dev/stderr"
      bad=1
    }
    END { exit bad ? 1 : 0 }
  ' "$source_tree/PACKAGING-SUBMODULES.txt"; then
    fail 'required 10.6 submodules are missing or not at their gitlinks'
  fi
  # Never include Git metadata (including nested submodule .git files).
  tar -C "$extract_dir" --exclude='.git' -czf \
    "$source_archive" "$normalized_root"
else
  upstream_download="$tmp_dir/mariadb-server.tar.gz"
  download \
    "https://github.com/shatteredsilicon/mariadb-server/archive/refs/${ref_namespace}/${source_ref}.tar.gz" \
    "$upstream_download"

  tar -tzf "$upstream_download" >/dev/null || fail 'invalid MariaDB source archive'
  tar -xzf "$upstream_download" -C "$extract_dir"

  mapfile -t source_roots < <(
    find "$extract_dir" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | sort
  )
  if [[ "${#source_roots[@]}" -ne 1 ]]; then
    fail "expected exactly one top-level source directory; found ${#source_roots[@]}"
  fi

  if [[ "${source_roots[0]}" != "$normalized_root" ]]; then
    mv -- "$extract_dir/${source_roots[0]}" "$extract_dir/$normalized_root"
  fi

  tar -C "$extract_dir" -czf "$source_archive" "$normalized_root"

  download \
    "https://github.com/shatteredsilicon/mariadb-connector-c/archive/${libmariadb_commit}/${connector_archive}" \
    "$connector_archive"
fi

printf 'Prepared MariaDB sources:\n'
printf '  source kind: %s\n' "$source_kind"
printf '  source ref:  %s\n' "$source_ref"
printf '  RPM version: %s\n' "$package_version"
printf '  Source0:     %s\n' "$source_archive"
if [[ "$source_series" == '10.4' ]]; then
  printf '  Source1:     %s\n' "$connector_archive"
else
  printf '  libmariadb:  %s (pin %s, from shatteredsilicon fork)\n' \
    "$actual_connector" "$libmariadb_commit"
  printf '  submodules:  required submodules included in Source0 (wolfSSL excluded)\n'
fi
