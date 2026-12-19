# MariaDB DEB builder (amd64)

Builds the Shattered Silicon fork using its native `debian/autobake-deb.sh`, in
Debian 11 (bullseye) and Debian 12 (bookworm) Docker containers. Host: native
x86_64 Linux, Docker with local daemon, GNU make, Git, Bash, util-linux (flock),
coreutils. Ubuntu 22.04 and AlmaLinux 9 are intended hosts. Docker volumes are
relabeled `:z` for SELinux; use a dedicated workspace, not system directories.

## Local usage

```sh
cd debian
make help
make self-test                 # dpkg-deb and git required on test host
make source REF=refs/tags/mariadb-10.6.29
make build-debian11 REF=refs/tags/mariadb-10.6.29 JOBS=4
make test-debian11
make build-debian12 REF=refs/tags/mariadb-10.6.29 JOBS=4
make test-debian12
```

`make build REF=... JOBS=4` builds both sequentially. No local Make target
publishes packages. Set `REF=refs/heads/10.6` for a branch build. For a new ref
or a fresh branch revision, move `source/` aside or remove it; reuse of the same
locked ref is intentional. `EXPECTED_COMMIT` can pin a reviewed commit;
`EXPECTED_VERSION` can assert a numeric source version. The exact tag must
agree with `VERSION` (no source relabeling). Versions in 10.4.x and 10.6.x
are accepted; pre-release suffixes are rejected rather than mislabeled.

The same image tags are reused for patch versions: e.g.
`local/mariadb-deb-builder:10.6-bullseye-amd64` and
`local/mariadb-deb-builder:10.4-bookworm-amd64`. Each invocation runs a cached
`docker build --pull`, then runs the captured image ID, not a mutable tag.
Build dependencies are resolved from the prepared upstream control file
at build time. Compiler cache is partitioned by series and suite. Only
non-ColumnStore submodules are initialized; the source tree is read-only in
Docker. Build artifacts and logs are in `dist/debian-{11,12}-amd64/run-*/`;
`latest` updates only on successful metadata verification. `SMOKE_OK` is
created only after install/start/SQL/shutdown succeeds. Do not run two local
build commands simultaneously against the same workspace.

Bullseye uses the signed official Debian archive (including archived updates
and security), with expiration disabled only for those archive entries. No
signature checks are disabled. Bookworm keeps its normal sources. If using an
internal signed mirror, adapt `scripts/configure-apt.sh` in a reviewed change.
`BASE_BULLSEYE`/`BASE_BOOKWORM` accept reviewed image digests. For bit-for-bit
reproducibility additionally freeze APT snapshots, build time, sources and
submodules. Current implementation is traceable, not fully reproducible.

## Version-specific compatibility

10.6.29 packaging already supports the prepare-only switch. The legacy
10.4.42 autobake lacks that switch and hardcodes `nproc`; a narrowly scoped
adapter uses its preparation boundary, preserves build flags, and uses
`JOBS`. It modifies only the disposable copy. 10.4's obsolete GPLv2 readline
build dependency is replaced by `libedit-dev` (its CMake supports libedit and
bundled readline); modern GPLv3 GNU readline is not substituted. The 10.4
adapter and source selection are not a guarantee that every historical patch
version compiles on both modern Debian targets. Validate each new
series/OS combination; do not mix old distro packages to force dependencies.
10.4.42 actual compilation, including Bookworm/OpenSSL 3, remains unverified.

## Jenkins

Use `Jenkinsfile-deb.build` as Pipeline script path. Agent `rpm-x86_64` must
have Docker access, Git, GNU make, Bash, flock, nproc, sha256sum and SSH/SCP
for publishing. The job cleans source/output before each run, preserves
workspace compiler cache, and uses `nproc` for compilation. Provision memory
for the number of CPU cores; the local build supports a lower `JOBS` if needed.
Tags take precedence, and only tags with explicit `PUSH_TO_SS_MISC=true`
may publish. All runs build, smoke-test and archive packages/logs. Jenkins
uses the existing Slack helpers including `THREAD_TS`. Build-only runs never
bind publishing credentials. Artifacts are archived even for published builds;
retention is five builds. Ensure controller/artifact storage has capacity.

See repository README for signer credential setup. The signer publishes only
`.deb`, including `Architecture: all` and `-dbgsym` packages. `.changes` and
`.buildinfo` stay in Jenkins; `.udeb`/`.ddeb` are explicitly rejected for
publication. Galera provider remains a distro runtime dependency, not built
by this harness. Smoke tests cover core server/client only, not Galera,
plugins, systemd, upgrades or a full MTR run. Meet corresponding-source and
license obligations for distributed binaries (including submodules and changes).
