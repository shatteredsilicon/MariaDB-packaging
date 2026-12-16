#!/usr/bin/env bash
#
# Orchestrate Docker image creation, binary builds and runtime smoke tests.
#
# Usage: run.sh image|build|test bullseye|bookworm
# Requires a prepared source.lock, Docker and a native x86_64 host. JOBS controls
# compilation parallelism; BASE_BULLSEYE and BASE_BOOKWORM override base images.
# Builds retain logs and artifacts under dist/; latest points to a verified build.
#
# Example (from debian/; Make handles the required stage ordering):
#   make build-debian12 REF=refs/tags/mariadb-10.6.29 JOBS=4
#   make test-debian12

set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
mode=${1:?mode required}
suite=${2:?suite required}
case "$suite" in
    bullseye)
        base=${BASE_BULLSEYE:-debian:bullseye}
        release=11
        ;;
    bookworm)
        base=${BASE_BOOKWORM:-debian:bookworm}
        release=12
        ;;
    *)
        echo 'Unsupported suite' >&2
        exit 1
        ;;
esac
version=$(sed -n 's/^version=//p' source/source.lock)
[[ $version =~ ^10\.(4|6)\.[0-9]+$ ]]
series=${version%.*}
image="local/mariadb-deb-builder:${series}-${suite}-amd64"
[[ $(uname -m) == x86_64 ]] || {
    echo 'Native x86_64 host required' >&2
    exit 1
}
docker info >/dev/null

case "$mode" in
    image)
        mkdir -p .cache
        rm -f ".cache/image-${series}-${suite}.id"
        # Retain the exact image ID so a mutable tag cannot change the build image.
        docker build --iidfile ".cache/image-${series}-${suite}.id" \
            --pull --platform linux/amd64 \
            --build-arg "BASE_IMAGE=$base" --build-arg "SUITE=$suite" \
            -t "$image" .
        ;;
    build)
        jobs=${JOBS:-4}
        [[ $jobs =~ ^[1-9][0-9]*$ ]] || {
            echo 'JOBS must be a positive integer' >&2
            exit 1
        }
        target="$root/dist/debian-${release}-amd64"
        cache="$root/.cache/$series/$suite"
        image=$(cat ".cache/image-${series}-${suite}.id")
        mkdir -p "$target" "$cache"
        run=$(mktemp -d "$target/run-$(date -u +%Y%m%dT%H%M%SZ)-XXXXXX")
        echo "Build output: $run"
        docker image inspect "$image" > "$run/builder-image.json"
        cp source/source.lock "$run/source.lock"
        # pipefail ensures a container failure cannot be masked by tee.
        if docker run --rm --init --platform linux/amd64 --shm-size=1g \
            -e "SUITE=$suite" -e "JOBS=$jobs" -e "HOST_UID=$(id -u)" -e "HOST_GID=$(id -g)" \
            -v "$root/source/mariadb-server:/input:ro,z" \
            -v "$cache:/ccache:z" \
            -v "$run:/out:z" \
            "$image" 2>&1 | tee "$run/build.log"; then
            [[ -f $run/BUILD_OK ]] || {
                echo 'Missing BUILD_OK marker' >&2
                exit 1
            }
            ln -sfn "$(basename "$run")" "$target/latest"
            echo "Build complete: $target/latest"
        else
            echo "Build failed; see $run/build.log (not published as latest)" >&2
            exit 1
        fi
        ;;
    test)
        target="$root/dist/debian-${release}-amd64"
        run=$(realpath -e "$target/latest")
        [[ -f $run/BUILD_OK ]] && cmp -s source/source.lock "$run/source.lock" || {
            echo 'No successful build for current source' >&2
            exit 1
        }
        rm -f "$run/SMOKE_OK"
        # Fresh runtime image, not the compiler image. No published ports or host data.
        docker run --rm --init --platform linux/amd64 --shm-size=1g \
            -e "SUITE=$suite" \
            -v "$run:/packages:ro,z" \
            -v "$root/scripts:/builder-scripts:ro,z" \
            "$base" bash /builder-scripts/smoke-test.sh 2>&1 | tee "$run/smoke-test.log"
        touch "$run/SMOKE_OK"
        ;;
    *)
        echo 'Unsupported operation' >&2
        exit 1
        ;;
esac
