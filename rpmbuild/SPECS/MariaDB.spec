# The outer spec only produces the SRPM. Binary RPMs and their debuginfo
# packages are built by CPack, which has independent generated specs.
# b8-10.4.42 supports system OpenSSL (including OpenSSL 3 on EL9/EL10).
# Explicit overrides remain available for testing.
%{!?mariadb_ssl_backend:%global mariadb_ssl_backend system}
%undefine _debugsource_packages
%undefine _debuginfo_subpackages

# Jenkins updates this single default before source preparation and SRPM creation.
%global mariadb_version 10.4.41

# The spec embedded in the SRPM must select the family without CLI -D macros.
# Use one Connector/C pin per selected series. For 10.6, this is the short
# form of the server's full libmariadb gitlink, not a 3.3.20 release tag.
%if "%{mariadb_version}" >= "10.6" && "%{mariadb_version}" < "10.7"
%global mariadb_10_6 1
%else
%global mariadb_10_6 0
%endif
%if 0%{?mariadb_10_6}
%global wolfssl_commit 1d363f3
%global libmariadb_commit 35c41cdd
%else
%global wolfssl_commit 8970ff4
%global libmariadb_commit 1d99a97e
%endif

# -*- rpm-spec -*-
Summary:        MariaDB: a very fast and robust SQL database server
Name:           MariaDB
%if "0%{?_version}" == "0"
Version:        10.4.41
%else
Version:        %{_version}
%endif
%if "0%{?_release}" == "0"
Release:        4%{?dist}
%else
Release:        %{_release}%{?dist}
%endif
License:        GPLv2
Group:          Applications/Databases
Vendor:         MariaDB Foundation
BuildRoot:      %_topdir/mariadb-%{version}

Source0:  mariadb-server-mariadb-%{mariadb_version}.tar.gz
%if 0%{?mariadb_10_6} == 0
Source1:  https://github.com/shatteredsilicon/mariadb-connector-c/archive/%{libmariadb_commit}/mariadb-connector-c-%{libmariadb_commit}.tar.gz
Source2:  https://github.com/wolfSSL/wolfssl/archive/%{wolfssl_commit}/wolfssl-%{wolfssl_commit}.tar.gz
Patch1: 0001-Allow-building-with-flto-flag.patch
%endif
# The CONNECT adapter needs a const-correct libxml2 error API on EL10+.
%if 0%{?mariadb_10_6} == 0 && 0%{?rhel} >= 10
Patch2: 0002-CONNECT-support-libxml2-2.12-errors.patch
%endif

BuildRequires: bison boost-devel coreutils checkpolicy binutils make
%if 0%{?rhel} == 7
# EL7's stock CMake and GCC are too old. Use the versioned toolchain.
BuildRequires: cmake3 devtoolset-11-gcc-c++
%else
BuildRequires: cmake
%endif
BuildRequires: libcurl-devel ncurses-devel systemtap-sdt-devel libevent-devel libaio-devel
BuildRequires: cracklib-devel glibc-devel zlib-devel xz-devel systemd-devel
BuildRequires: Judy-devel krb5-devel libxml2-devel unixODBC-devel unixODBC
BuildRequires: openssl-devel pam-devel readline-devel policycoreutils libzstd-devel
BuildRequires: snappy-devel lz4-devel gnutls-devel gperftools-devel
BuildRequires: pcre2-devel
%if 0%{?rhel} != 7
BuildRequires: llvm lld clang
%endif
BuildRequires: procps-ng perl

# MariaDB MTR requires Data::Dumper, which is packaged separately from
# the Perl interpreter on EL7. Ensure it is available in the Mock buildroot.
BuildRequires: perl(Data::Dumper)

# EL7 still gets crypt(3) development headers from glibc. EL8+ split them into
# libxcrypt-devel.
%if 0%{?rhel} >= 8
BuildRequires: libxcrypt-devel
%endif

# pkgconf-pkg-config replaced the legacy pkgconfig package starting with EL8.
%if 0%{?rhel} == 7
BuildRequires: pkgconfig
%else
BuildRequires: pkgconf-pkg-config
%endif

# OpenJDK 8 is available through EL9, while EL10 ships newer supported JDKs.
%if 0%{?rhel} >= 10
BuildRequires: java-21-openjdk java-21-openjdk-headless
%else
BuildRequires: java-1.8.0-openjdk java-1.8.0-openjdk-headless
%endif

# This outer spec only produces the source RPM; CPack generates binary RPMs
# using its own specs. Suppress the outer spec's empty automatic debuginfo RPM.
# CPack debuginfo generation is enabled explicitly below.
%define debug_package %{nil}

%define _rpmdir %_topdir/RPMS
%define _srcrpmdir %_topdir/SRPMS

%define _unpackaged_files_terminate_build 0


%define mysql_vendor MariaDB Foundation
%define mysqlversion %{version}
%define mysqlbasedir /usr
%define mysqldatadir /var/lib/mysql
%define mysqld_user  mysql
%define mysqld_group mysql
%define _bindir     /usr/bin
%define _sbindir    /usr/sbin
%define _sysconfdir /etc
%define restart_flag_dir %{_localstatedir}/lib/rpm-state/mariadb
%define restart_flag %{restart_flag_dir}/need-restart

%define pretrans %{nil}

%{?filter_setup:
%filter_provides_in \.\(test\|result\|h\|cc\|c\|inc\|opt\|ic\|cnf\|rdiff\|cpp\)$
%filter_requires_in \.\(test\|result\|h\|cc\|c\|inc\|opt\|ic\|cnf\|rdiff\|cpp\)$
%filter_from_provides /perl(\(mtr\|My::\)/d
%filter_from_requires /\(lib\(ft\|lzma\|tokuportability\)\)\|\(perl(\(.*mtr\|My::\|.*HandlerSocket\|Mysql\)\)/d
%filter_setup
}

%define ignore #



%description
MariaDB: a very fast and robust SQL database server

It is GPL v2 licensed, which means you can use the it free of charge under the
conditions of the GNU General Public License Version 2 (http://www.gnu.org/licenses/).

MariaDB documentation can be found at https://mariadb.com/kb
MariaDB bug reports should be submitted through https://jira.mariadb.org

# This is a shortcutted spec file generated by CMake RPM generator
# we skip _install step because CPack does that for us.
# We do only save CPack installed tree in _prepr
# and then restore it in build.
%prep
%setup -q -c
%if 0%{?mariadb_10_6}
test -f mariadb-server-mariadb-%{mariadb_version}/libmariadb/CMakeLists.txt || exit 1
test -f mariadb-server-mariadb-%{mariadb_version}/extra/wolfssl/wolfssl/CMakeLists.txt || exit 1
%else
%setup -q -T -D -a 1
mv -fT mariadb-connector-c-%{libmariadb_commit}* mariadb-server-mariadb-%{mariadb_version}/libmariadb
%setup -q -T -D -a 2
mv -fT wolfssl-%{wolfssl_commit}* mariadb-server-mariadb-%{mariadb_version}/extra/wolfssl/wolfssl
%patch -P 1 -p1 -d mariadb-server-mariadb-%{mariadb_version}/
%if 0%{?rhel} >= 10
%patch -P 2 -p1 -d mariadb-server-mariadb-%{mariadb_version}/
%endif
%endif

%build
mkdir cpack_rpm_build_dir
cd cpack_rpm_build_dir
%if 0%{?rhel} == 7
# Modern GCC and CMake 3 from OL7 Software Collections / developer EPEL.
# Keep LTO while dropping Clang-specific flags and lld on EL7.
. /opt/rh/devtoolset-11/enable
CMAKE_BIN=/usr/bin/cmake3
CPACK_BIN=/usr/bin/cpack3
C_COMPILER="$(command -v gcc)"
CXX_COMPILER="$(command -v g++)"
LINKER="$(command -v ld)"
AR="$(command -v gcc-ar)"
export CPPFLAGS='-ffunction-sections -fdata-sections -flto'
%else
CMAKE_BIN=/usr/bin/cmake
CPACK_BIN=/usr/bin/cpack
C_COMPILER=/usr/bin/clang
CXX_COMPILER=/usr/bin/clang++
LINKER=/usr/bin/lld
AR=/usr/bin/llvm-ar
export CPPFLAGS='-ffunction-sections -fdata-sections -Wl,--gc-sections -Wno-unused-command-line-argument -fuse-ld=lld -fvectorize -fslp-vectorize -fwhole-program-vtables -flto'
%endif
# Never strip the link output: CPack needs DWARF sections to extract debuginfo.
export LDFLAGS='-Wl,--gc-sections'

%ifarch x86_64
# Keep the binary ISA baseline aligned with the selected EL generation.
# GCC/Clang spell the x86-64-v1 baseline simply as "x86-64".
%if 0%{?rhel} >= 10
export CPPFLAGS="${CPPFLAGS} -march=x86-64-v3 -mtune=generic"
%else
%if 0%{?rhel} >= 9
export CPPFLAGS="${CPPFLAGS} -march=x86-64-v2 -mtune=westmere"
%else
export CPPFLAGS="${CPPFLAGS} -march=x86-64 -mtune=westmere"
%endif
%endif
%endif

# Both supported series use system OpenSSL; verify the cached selection.
"$CMAKE_BIN"  -DRPM=rh%{suffix:%dist} \
                  -DLZ4_LIBS=%{_libdir}/liblz4.so \
                  -DWITH_INNODB_LZ4=ON \
                  -DWITH_ROCKSDB_LZ4=ON \
                  -DCMAKE_BUILD_TYPE=RelWithDebInfo \
                  -DCMAKE_C_COMPILER="$C_COMPILER" \
                  -DCMAKE_CXX_COMPILER="$CXX_COMPILER" \
                  -DCMAKE_LINKER="$LINKER" \
                  -DCMAKE_AR="$AR" \
                  -DCMAKE_C_FLAGS="$CPPFLAGS" \
                  -DCMAKE_CXX_FLAGS="$CPPFLAGS" \
                  -DCMAKE_EXE_LINKER_FLAGS="-ltcmalloc_minimal $LDFLAGS" \
                  -DBUILD_CONFIG=mysql_release \
%if 0%{?rhel} == 7
                  -DENABLE_DTRACE=OFF \
%endif
                  -DCPACK_RPM_DEBUGINFO_PACKAGE=ON \
                  -DCPACK_STRIP_FILES=OFF \
                  -DWITH_EMBEDDED_SERVER=no \
                  -DWITH_SAFEMALLOC=OFF \
                  -DWITH_SSL=%{mariadb_ssl_backend} \
                  -DWITH_JEMALLOC=no \
                  -DWITH_WSREP=no \
%if 0%{?mariadb_10_6}
                  -DUPDATE_SUBMODULES=OFF \
%endif
                  -DWITH_UNIT_TESTS=no \
                  -DPLUGIN_TOKUDB=NO \
                  -DPLUGIN_SPIDER=NO \
                  -DPLUGIN_SPHINX=NO \
                  -DCPACK_PACKAGING_INSTALL_PREFIX=/ ../mariadb-server-mariadb-%{mariadb_version}
# Make the requested backend explicit and fail on unexpected CMake behavior.
grep -Eq '^WITH_SSL:[^=]+=%{mariadb_ssl_backend}$' CMakeCache.txt || {
    echo 'ERROR: WITH_SSL does not match mariadb_ssl_backend.' >&2
    exit 1
}
%if 0%{?rhel} == 7
# GCC 11 LTO can leave unresolved SDT probe semaphore relocations in MyISAM
# tools. This packaging build deliberately omits DTrace/SystemTap on EL7.
# Fail early if an upstream CMake change stops honoring that setting.
grep -Eq '^ENABLE_DTRACE:[^=]+=OFF$' CMakeCache.txt || {
    echo 'ERROR: EL7 requires ENABLE_DTRACE=OFF (GCC 11 LTO/SDT compatibility).' >&2
    exit 1
}
%endif
make %{?_smp_mflags}

%install
# The outer spec has no payload; CPack owns the binary RPMs.
:

%check
cd cpack_rpm_build_dir
[ -x ./mysql-test/mtr ] || { echo 'ERROR: built MTR runner missing.' >&2; exit 1; }
# No --force: a failed focused test must prevent CPack publication.
%if 0%{?mariadb_10_6}
echo 'MTR: 10.6 SQL/stored-routine smoke and regressions'
./mysql-test/mtr --parallel=2 --max-test-fail=1 \
    main.1st main.grant2 main.sp-bugs2 main.view_grant
%else
echo 'SSL MTR: backend=%{mariadb_ssl_backend}, focused TLS regressions'
./mysql-test/mtr --parallel=2 --max-test-fail=1 \
    main.ssl_cipher main.ssl_crl main.tls_version main.tls_version1 \
    main.x509_oneline_separators
echo 'SSL MTR: backend=%{mariadb_ssl_backend}, TLS client smoke'
./mysql-test/mtr --ssl --parallel=2 --max-test-fail=1 main.1st
%endif
# CPack runs only after MTR succeeds; do not use rpmbuild --nocheck.
%if 0%{?rhel} == 7
CPACK_BIN=/usr/bin/cpack3
%else
CPACK_BIN=/usr/bin/cpack
%endif

# The outer spec builds the SRPM; CPack creates independent binary RPM specs.
# Forward the changelog written by rpm.updateSpec() to those binary RPMs.
# A branch-only build may have no entries, in which case leave CPack unchanged.
CPACK_CHANGELOG_FILE="$PWD/cpack-rpm-changelog.txt"
awk '
    /^%changelog[[:space:]]*$/ { in_changelog = 1; next }
    in_changelog { print }
' "%{_specdir}/MariaDB.spec" > "$CPACK_CHANGELOG_FILE"

# CPack, not the outer rpmbuild spec, owns MariaDB binary RPMs. Override
# both variables here as a guard against changes in upstream CPack defaults.
set -- -D CPACK_RPM_PACKAGE_VERSION=%{version} -D CPACK_RPM_PACKAGE_RELEASE=%{release} \
       -D CPACK_RPM_DEBUGINFO_PACKAGE=ON -D CPACK_STRIP_FILES=OFF -G RPM
if grep -q '^\* ' "$CPACK_CHANGELOG_FILE"; then
    set -- -D "CPACK_RPM_CHANGELOG_FILE=$CPACK_CHANGELOG_FILE" "$@"
fi

"$CPACK_BIN" "$@"
mv *.rpm %_rpmdir

%clean

%changelog
