"""Adapt the known MariaDB 10.4 autobake script in a disposable build tree.

Preserve the caller's DEB_BUILD_OPTIONS and use JOBS for parallel compilation.
Each expected legacy fragment must occur exactly once; otherwise abort without
writing the file so that changes to the upstream script require review.

Example (inside the builder, from the disposable source checkout)::

    python3 /usr/local/bin/adapt-legacy.py debian/autobake-deb.sh
"""

import pathlib
import sys


def main() -> None:
    """Apply the two guarded replacements to the path supplied by the caller."""
    path = pathlib.Path(sys.argv[1])
    content = path.read_text()

    replacements = (
        (
            'export DEB_BUILD_OPTIONS="nocheck"',
            'export DEB_BUILD_OPTIONS="nocheck $DEB_BUILD_OPTIONS"',
        ),
        ("-j$(nproc)", '-j"${JOBS:?}"'),
    )

    for old, new in replacements:
        if content.count(old) != 1:
            raise SystemExit(f"Legacy autobake changed; review adapter: {old}")
        content = content.replace(old, new)

    # Write only after both upstream fragments have been validated.
    path.write_text(content)


if __name__ == "__main__":
    main()
