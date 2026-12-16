# MariaDB RPM packaging

This repository builds the Shattered Silicon MariaDB fork as RPMs with Jenkins,
`rpmbuild`, Mock, and the `shatteredsilicon` Jenkins shared library.

## Repository layout

```text
mariadb-packaging/
├── Jenkinsfile.build
├── README.md
├── mock
│   ├── mariadb-alma-8-x86_64.cfg
│   └── mariadb-oraclelinux-7-x86_64.cfg
└── rpmbuild
    ├── SOURCES
    │   ├── 0001-Allow-building-with-flto-flag.patch
    │   ├── 0002-CONNECT-support-libxml2-2.12-errors.patch
    │   └── prep-mariadb.sh
    └── SPECS
        └── MariaDB.spec
```

## Jenkins parameters

- `UPSTREAM_BRANCH`: branch in `shatteredsilicon/mariadb-server`. It is used only
  when `UPSTREAM_TAG` is empty. Branch-only builds are always build-only and are
  never published, even when `PUSH_TO_SS_MISC` is checked.
- `UPSTREAM_TAG`: tag in `shatteredsilicon/mariadb-server`, for example
  `mariadb-10.6.29`. When both branch and tag are supplied, the tag wins. The
  pipeline extracts the package version from the tag and updates both the
  `mariadb_version` macro and the `Version` field in the working spec.
- `PACKAGE_VERSION`: optional explicit RPM version for branch builds. Specify
  `10.6.29` when building a `10.6` source branch. For 10.4 branches, leaving it
  empty keeps the prior spec-default behavior. Tag builds infer the version from
  `UPSTREAM_TAG` and reject a conflicting explicit version.
- `EPEL`: target release `7`, `8`, `9`, or `10`. The pipeline builds x86_64 only.
- `BUILD_RELEASE`: positive numeric RPM release, default `4`. Applies to source
  and binary RPMs for both tag and branch builds.
- `PUSH_TO_SS_MISC`: disabled by default. When enabled for a tag build, both
  source and binary RPMs are sent through the shared-library package-signer
  workflow. When disabled, nothing is pushed.
- `THREAD_TS`: optional Slack parent thread timestamp, matching the other RPM
  packaging pipelines.

At least one of `UPSTREAM_BRANCH` and `UPSTREAM_TAG` must be supplied.

## Build targets

Each Jenkins invocation builds exactly one EL release in one Mock target:

| EPEL | Mock target | compiler ISA baseline |
| --- | --- | --- |
| 7 | `mariadb-oraclelinux-7-x86_64.cfg` (extends `oraclelinux-7-x86_64`) | x86-64-v1 (`-march=x86-64`) |
| 8 | `mariadb-alma-8-x86_64.cfg` (extends `alma+epel-8-x86_64`) | x86-64-v1 (`-march=x86-64`) |
| 9 | `alma+epel-9-x86_64` | x86-64-v2 |
| 10 | `alma+epel-10-x86_64` | x86-64-v3 |

The RPM architecture remains `x86_64`; the ISA baseline is enforced through
compiler flags in `MariaDB.spec`.

## Source selection

`rpmbuild/SOURCES/prep-mariadb.sh` receives three values from Jenkins:

```text
prep-mariadb.sh <branch|tag> <upstream-ref> <package-version>
```

The script prepares the requested `shatteredsilicon/mariadb-server` source,
normalizes its top-level directory to the name expected by the spec, and
includes Connector/C without bundling wolfSSL (system OpenSSL is used).

For a tag build, Jenkins updates the working spec version before running the
script. For a branch build, `PACKAGE_VERSION` selects the RPM version if set;
otherwise the existing spec default is preserved for 10.4. The selected source
ref must contain the matching source version for a release build.

**Connector/C:** Both series obtain Connector/C from the
`shatteredsilicon/mariadb-connector-c` fork. For 10.4, source preparation
fetches the fork's archive at `libmariadb_commit` (`1d99a97e`) and unpacks
it into the server source tree. For 10.6, the server's `libmariadb` Git
submodule is fetched from that fork via a local Git config override, then
checked out at the server's pinned gitlink. The tracked `.gitmodules` is
not modified. `MariaDB.spec` defines one `libmariadb_commit` macro, selected
by the `mariadb_version` series (`35c41cdd` for 10.6). The preparation
script checks the resolved full commit against the checked-out gitlink.
The spec version must match the requested package version before preparation.
When running the preparation script manually, update `mariadb_version` and
`Version` in the working spec first (Jenkins handles this automatically).

**Storage engines and other submodules:** For 10.4, source preparation retains
the existing GitHub archive and a separately pinned Connector/C archive.
The legacy 10.4 path does not populate RocksDB or wsrep-lib
submodule contents; a build requiring those engines needs separate source
and RPM-content validation. For 10.6, GitHub archives alone are insufficient:
the preparation script clones the selected server ref and initializes all
submodules except `extra/wolfssl/wolfssl` recursively (`libmariadb`, RocksDB,
wsrep-lib, ColumnStore and libmarias3), then bundles them in Source0.
No separate pre-download of those storage engines is required.
The 10.6 `.git` metadata is excluded;
exact submodule revisions and the intentionally uninitialized wolfSSL
gitlink are recorded in `PACKAGING-SUBMODULES.txt` inside the source tarball.
The build requires `WITH_SSL=system`; bundled wolfSSL is not packaged.
Including source does not mean an engine is enabled or
shipped in the resulting RPM; verify the CMake configuration and RPM payload.

The 10.6 libmariadb gitlink is currently pinned to
`35c41cddb3c16e9d80dee55158a59118a8fd831d`
(`v3.3.19-49-g35c41cdd`, an intermediate 3.3-series revision). This is **not**
verified as the official Connector/C 3.3.20 release. Do not report it as such;
if a precise 3.3.20 release is mandatory, obtain and review its immutable
upstream commit and update the server gitlink and the corresponding spec pin
before building.

`0001-Allow-building-with-flto-flag.patch` and the EL10 CONNECT libxml2 patch
remain 10.4-only. MariaDB 10.6 retains its upstream per-file LTO settings
and already includes the libxml2 const-correctness fix, so it does not
need either patch.
The `%check` stage selects distinct focused tests for the two release families;
these packaging tests do not replace full Debug/ASAN regression qualification.

## Publishing rules

Publishing uses `rpm.publishViaSigner(...)` from the shared library. The signer
configuration credential ID is:

```text
packagesigner-mysql.conf
```

The effective publication rule is:

```text
publish = PUSH_TO_SS_MISC && source_is_tag
```

Therefore:

- branch + unchecked: build only
- branch + checked: build only
- tag + unchecked: build only
- tag + checked: publish through SS misc package signer

Build-only runs archive the generated RPMs in Jenkins so they can be downloaded
without publishing them to a package repository.

## Shared-library compatibility

No shared-library change is required. The pipeline uses the existing public
operations:

- `ci.validateRequiredParameters`
- `ci.validateBuildNode`
- `ci.prepareWorkspace`
- `ci.archiveDiagnostics`
- `ci.cleanup`
- `rpm.resolveTarget`
- `rpm.updateSpec`
- `rpm.mockBuild`
- `rpm.publishViaSigner`

Keeping MariaDB-specific policy in this repository avoids changing behavior for
Golang or the other packaging pipelines that already consume the shared
library.

## Legacy EL7, EL8 and EL10 compatibility

These Mock overrides live in this repository and are selected automatically by
`Jenkinsfile.build`, using an absolute config path. The stock `/etc/mock` files
remain unchanged. Their respective buildroots are isolated from the standard
Mock targets. The Jenkins agent must have both stock templates installed.

### EL7

`mock/mariadb-oraclelinux-7-x86_64.cfg` adds Oracle Linux's developer EPEL and
Software Collections repositories. The EL7 build still requires Judy and zstd,
including their development headers, but sources them from Oracle developer
EPEL rather than dropping features. GCC 11 from `devtoolset-11-gcc-c++` and
`cmake3`/`cpack3` are selected in the spec; the standard EL8+ Clang/LLVM/LLD
compilation settings are not used on EL7. GCC retains `-flto` and the
x86-64-v1 baseline. This is an explicit EL7 toolchain exception.

**EL7 GCC 11 LTO and SystemTap SDT probes:** The EL7 `%build` explicitly
passes `-DENABLE_DTRACE=OFF` to CMake. MariaDB 10.4 can otherwise enable
DTrace/SystemTap automatically and emit `.note.stapsdt` notes referencing
`mysql_keycache__*__semaphore` symbols. Under the EL7 GCC 11 / LTO toolchain,
these may fail to resolve when linking MyISAM utilities (for example,
`myisamlog` and `myisamchk`). Disabling tracing prevents those SDT notes from
being generated; it does **not** disable MyISAM, change the ISA target, or
remove `-flto`. The spec checks `CMakeCache.txt` immediately after configure
to fail early if DTrace was not disabled. The trade-off is that EL7 binaries
will not expose MariaDB's DTrace/SystemTap probes. EL8/9/10 CMake behavior is
unchanged. Verify the resulting EL7 binaries and database workloads before
publishing them. If EL7 SystemTap instrumentation is a firm requirement,
investigate a separate toolchain or targeted source/build-system fix instead.

For 10.4.42, all EL7/EL8/EL9/EL10 targets default to
`-DWITH_SSL=system` (system OpenSSL for the server and Connector/C). The
MDEV-25785/MDEV-41008 backports enable OpenSSL 3 on EL9/EL10; do not assume
this default is suitable for older unpatched 10.4 tags. EL7 still needs the
system backend because Connector/C 3.1.30 requires newer GnuTLS than EL7 ships.

Oracle Linux 7 is end-of-life; the package repositories may eventually be
moved or become inaccessible. Check repository access and GPG signing keys
before building. An available RPM in an Oracle archive does not guarantee all
of its transitive dependencies resolve in your selected Mock environment.

### EL8

`mock/mariadb-alma-8-x86_64.cfg` enables the `mariadb-devel:10.3` DNF
module stream before installing BuildRequires. That stream supplies
`Judy-devel` in the PowerTools/CRB repo; the pre-existing OQGraph capability
is not intentionally disabled. Ensure your base Alma+EPEL template has
PowerTools enabled and its module metadata available.

### EL10

`rpmbuild/SOURCES/0002-CONNECT-support-libxml2-2.12-errors.patch` changes
`storage/connect/libdoc.cpp` to read const error structures from
`xmlGetLastError()` and use `xmlResetLastError()`. The spec applies the
upstream-source patch only when `%{rhel} >= 10` in `%prep`. EL9 is untouched.
For another 10.4 branch/tag, verify the source patch still applies cleanly.

### Focused SSL/TLS MTR regression checks (enabled in Mock/CI)

With the 10.4.42 SPEC update, regular Jenkins/Mock builds run a bounded
`%check` using MTR from the newly compiled source tree, not a system-installed
MariaDB. The checks cover `main.ssl_cipher`, `main.ssl_crl`,
`main.tls_version`, `main.tls_version1`, `main.x509_oneline_separators`, and
`main.1st` with `--ssl`. They use two workers and stop on the first failure;
no broad `ssl*`/`tls_*` selection is used, to keep CI cost predictable.

The outer `%install` is intentionally a no-op. `%check` runs MTR first and
invokes CPack only on success. **Do not use `rpmbuild --nocheck` or a Mock
configuration that skips `%check`: no binary RPMs will be generated.** Review
PASS/FAIL/SKIP counts; skipped TLS cases do not demonstrate coverage. Passing
MTR does not replace deployed certificate, protocol-policy and client testing.

Run the commands in the same local Bash session, from the repository root.
The workflow uses a temporary copy, so it does not modify your working spec.
Set `VERSION` to the version under test; check that the copied spec's
`libmariadb_commit` already references your Connector/C 3.1.30 commit before
preparing sources.

**Step 1: Prepare a matching SRPM source tree.** The fork must contain the
requested tag and the changes. This example uses MariaDB 10.4.42.

```bash
cd /path/to/mariadb-packaging
set -euo pipefail
export VERSION=10.4.42
export TEST_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/mariadb-ssl-mtr.XXXXXX")"
cp -a rpmbuild "$TEST_ROOT/rpmbuild"
SPEC="$TEST_ROOT/rpmbuild/SPECS/MariaDB.spec"
sed -i -E \
  -e "s/^(%global mariadb_version ).*/\\1${VERSION}/" \
  -e "s/^(Version:[[:space:]]*)[0-9]+([.][0-9]+)+$/\\1${VERSION}/" \
  "$SPEC"
grep -E '^%global (mariadb_version|libmariadb_commit) ' "$SPEC"
# Verify that libmariadb_commit refers to Connector/C 3.1.30.
"$TEST_ROOT/rpmbuild/SOURCES/prep-mariadb.sh" tag "mariadb-$VERSION" "$VERSION"
```

**Step 2: Create one EL-specific SRPM for each target.** This reproduces the
`dist`/`rhel` definitions used by Jenkins. Ensure `rpmbuild` and `mock` are
installed locally and the base Mock templates are available.

```bash
mkdir -p "$TEST_ROOT/rpmbuild"/{BUILD,BUILDROOT,RPMS,SRPMS}
for EL in 7 8 9 10; do
  rpmbuild -bs \
    --define "_topdir $TEST_ROOT/rpmbuild" \
    --define "dist .el${EL}" \
    --define "rhel ${EL}" \
    "$SPEC"
done
ls -lh "$TEST_ROOT/rpmbuild/SRPMS/"
```

**Step 3: Build and run focused MTR checks inside Mock.** All four EL targets
use the updated `system` backend by default. Each Mock rebuild runs `%check`
before CPack creates binary RPMs. A failing build or MTR test blocks packaging;
EL8 `bundled` A/B testing can still be requested separately with
`--define 'mariadb_ssl_backend bundled'` if needed.

```bash
for EL in 7 8 9 10; do
  case "$EL" in
    7) MOCK_CONFIG="$PWD/mock/mariadb-oraclelinux-7-x86_64.cfg" ;;
    8) MOCK_CONFIG="$PWD/mock/mariadb-alma-8-x86_64.cfg" ;;
    9) MOCK_CONFIG='alma+epel-9-x86_64' ;;
    10) MOCK_CONFIG='alma+epel-10-x86_64' ;;
  esac
  SRPM=$(find "$TEST_ROOT/rpmbuild/SRPMS" -maxdepth 1 -type f \
    -name "MariaDB-${VERSION}-*.el${EL}.src.rpm" -print -quit)
  test -n "$SRPM"
  OUT="$TEST_ROOT/results/el${EL}-system"
  mkdir -p "$OUT"
  mock -r "$MOCK_CONFIG" --rebuild "$SRPM" --resultdir "$OUT"
done
```

**Step 4: Review the test summary and binary dependencies.** Check each
`build.log` for the two `SSL MTR:` markers and actual PASS/FAIL/SKIP counts.
Check that the selected tests executed rather than being silently skipped.
Inspect binary RPM dependencies: the `system` backend should use OpenSSL.
Retain the per-target Mock logs and validate runtime TLS behavior before
publishing; a successful build alone is not a release qualification.

```bash
for OUT in "$TEST_ROOT"/results/el*-*; do
  echo "=== $OUT ==="
  grep -E 'SSL MTR:|pass|fail|skip|tests? (were|run)' \
    "$OUT/build.log" | tail -n 60 || true
  for RPM in "$OUT"/MariaDB-*.x86_64.rpm; do
    test -f "$RPM"
    TLS_DEPS=$(rpm -qp --requires "$RPM" | grep -E 'lib(ssl|crypto|gnutls)' || true)
    if [ -n "$TLS_DEPS" ]; then
      echo "$(basename "$RPM")"
      echo "$TLS_DEPS"
    fi
  done
done
```

MTR references:
[MariaDB test-run options](https://mariadb.com/docs/server/clients-and-utilities/testing-tools/mariadb-test/mariadb-test-run-pl-options),
[MariaDB build/test instructions](https://mariadb.org/get-involved/getting-started-for-developers/get-code-build-test/),
[Mock CLI options](https://linux.die.net/man/1/mock).

### Validation before publishing

Run branch-only builds (no publication) for all targets first. On the build
node, use the exact local Mock override for dependency checks, e.g.:

```sh
mock -r "mariadb-alma-8-x86_64.cfg" --init
mock -r "mariadb-oraclelinux-7-x86_64.cfg" --init
```

For EL7 verify that `devtoolset-11-gcc-c++`, `cmake3`, `Judy-devel` and
`libzstd-devel` resolve from the configured repos. For EL8 check the
`mariadb-devel:10.3` stream is available. For EL10 test CONNECT XML parsing,
XPath and error handling, not just that the code compiles. Compare binary
packages and plugin lists with the known-good EL9 build. Keep
`PUSH_TO_SS_MISC=false` until all desired build variants pass.

## CPack warnings and RPM changelog

The spec uses `%patch -P 1` / `%patch -P 2`, which are supported by old and
modern versions of RPM. The previous `%patch1` / `%patch2` form is deprecated
(and is rejected by newer RPM versions).

Previously, the spec configured CPack debuginfo `OFF`, built in `Release`
mode, and used linker `--strip-all`, preventing production of usable debuginfo.
The debuginfo packaging changes below enable CPack debug packages and remove
stripping on all supported EL targets. The outer `%define debug_package %{nil}`
remains because the outer spec is only used to create the source RPM.

Jenkins replaces the default numeric `Release:` in the working spec with
`BUILD_RELEASE` before creating the SRPM, so Mock and CPack use the same value.
Tag builds use the shared `rpm.updateSpec()` helper to set `mariadb_version`,
`Version`, and prepend a changelog entry with that release (instead of the
helper's default of `1`). If the spec's `Release` expression changes, update
the working-spec replacement to match. Branch-only builds do not rewrite the
version or add a changelog entry; they remain build-only.

**Important:** MariaDB's outer spec creates an SRPM, while CPack generates
new RPM specs for binary components. During `%check`, after MTR passes, the
packaging spec extracts the updated `%changelog` section and passes it using
`CPACK_RPM_CHANGELOG_FILE`. This ensures the same changelog is available to
CPack-generated binary RPMs as well as the source RPM. When the source spec
has no changelog entries (for example a branch-only build), the CPack argument
is omitted to preserve the previous behavior.

Validate after a tag build using `rpm -qp --changelog artifacts/MariaDB-*.rpm`
(on an individual binary RPM) and `rpm -qp --changelog ...src.rpm`. Confirm the
entry uses the exact tag version and selected `BUILD_RELEASE` (default `4`),
plus the expected maintainer from the shared library. Check that
EL7 no longer warns about missing debuginfo; validate ELF build IDs, installed
files, package dependencies and real runtime behavior before publishing.

## MariaDB debuginfo RPMs

The MariaDB 10.4 CPack RPM generator creates **binary** RPMs independently of
`rpmbuild/SPECS/MariaDB.spec`. Disabling the outer spec's empty automatic
`%debug_package` is intentional; it does not control CPack's generated specs.

All builds now use `CMAKE_BUILD_TYPE=RelWithDebInfo`, remove linker
`--strip-all`, and explicitly enable `CPACK_RPM_DEBUGINFO_PACKAGE=ON` with
`CPACK_STRIP_FILES=OFF` at both configure and packaging time. The existing
compilers, CPU ISA targets, LTO flags and `-Wl,--gc-sections` remain selected
by EL generation. `RelWithDebInfo` may change optimization defaults compared to
`Release`, so run normal workload and throughput regression tests as part of
rollout. Package creation takes more disk space and time.

Jenkins requires `MariaDB-server-debuginfo-<version>-<release>.<arch>.rpm` from
Mock and checks that its RPM header identifies the package and it contains
ELF `.debug` files below `/usr/lib/debug/`. The build fails before publishing
if the server debuginfo is missing or empty. This is a basic structural check,
**not** a substitute for validating build IDs and real GDB backtraces in the
production target environment.

Publishing remains tag-only and controlled by `PUSH_TO_SS_MISC`. The shared
library collects the additional RPMs using the existing `MariaDB*` artifact
pattern; the separate `github-releasehook/packagesigner` change classifies
packages by RPM `NAME` suffix, not by filename substring:

- `MariaDB-server-*.rpm` and other runtime binary RPMs => `RPMS/<arch>`
- `MariaDB-*.src.rpm` => `SRPMS`
- `MariaDB-*-debuginfo-*.rpm` and `MariaDB-*-debugsource-*.rpm` => `debuginfo`

Add the `DEBUGINFO=` destination in the installed `packagesigner-mysql.conf`
credential. This key is optional for old configurations with no debug packages,
but the new signer deliberately returns failure if it receives debug packages
and the destination is not configured. The debuginfo directory gets its own
`createrepo` metadata. Update the signer on the package-signing host **before**
enabling this Jenkins change in production.

### First publication and troubleshooting

1. Run a branch build with `PUSH_TO_SS_MISC=false` on EL10, then other target ELs.
   Confirm at least the server debuginfo RPM passes the Jenkins validation.
2. Inspect its contents with `rpm -qpl MariaDB-server-debuginfo-*.rpm`.
3. In an isolated EL matching the build, install a freshly built server RPM
   and the *same-build* debuginfo RPM, then verify a real `gdb` backtrace
   resolves symbols and source lines. Verify matching ELF build IDs on the
   binary and `.debug` files where present.
4. Compare normal server tests and workload performance against the old
   `Release` binaries on EL7/8/9/10 as applicable.
5. Install the corresponding `packagesigner` patch and `DEBUGINFO` config on
   the signing host; then publish a new, unique version/release tag build.
6. Check `repodata` under the new `debuginfo` directory, plus unchanged
   `RPMS/<arch>` and `SRPMS` paths. Confirm all packages are signed and
   `dnf --enablerepo=<your-debuginfo-repo> ...` can install them.

**Historical releases:** The old `Release` build stripped symbols using
`--strip-all`. Recompiling from the same tag using `RelWithDebInfo` changes
ELF build IDs and potentially runtime code. It cannot reliably supply
matching debuginfo for RPMs already installed from those old builds. Do not
overwrite historical release RPMs with a debug-enabled rebuild under the
same version/release. Preserve matching binary and debuginfo RPMs together for
every future release.

## DEB packaging (separate Jenkins job)

The existing RPM pipeline, Mock configs and RPM spec are unchanged. The new
`Jenkinsfile-deb.build` uses `debian/` and the additive `deb.publishViaSigner`
shared-library step. See [DEB builder README](debian/README.md).

Create a Pipeline job with script path `Jenkinsfile-deb.build` and the same
SCM/shared library as the RPM job. Parameters: `UPSTREAM_BRANCH`,
`UPSTREAM_TAG` (wins), `OS` (Debian11 default, Debian12),
`PUSH_TO_SS_MISC` (false default, ignored for branch-only builds), `THREAD_TS`.

Reuse the existing Secret text credentials `rpm-package-signer-host`,
`rpm-package-signer-inbox-target`, `rpm-package-signer-path`, and Slack IDs.
Create two new Secret text credentials containing absolute config paths on
the signer (not configuration file contents):

| Credential ID | Example value |
| --- | --- |
| `deb-package-signer-mysql-bullseye-config` | `/etc/packagesigner-mysql-bullseye.conf` |
| `deb-package-signer-mysql-bookworm-config` | `/etc/packagesigner-mysql-bookworm.conf` |

Deploy releasehook's new `packagesigner-deb-batch` alongside `packagesigner`
before enabling publication. Populate verified SSH known_hosts on both hops.
Keep the old RPM config unchanged. Start with build-only tests on both OSes,
then a test repository using separately scoped config credentials, and only
then point the credentials to production. Never direct legacy DEB signer
mode to the same new suites. The APT repo needs signed metadata and separate
`pool/bullseye/` and `pool/bookworm/` paths under the existing series root.
