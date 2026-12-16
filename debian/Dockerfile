ARG BASE_IMAGE=debian:bookworm
FROM ${BASE_IMAGE}
ARG SUITE
ENV LANG=C.UTF-8 LC_ALL=C.UTF-8
COPY scripts/configure-apt.sh /usr/local/bin/
RUN set -eux; . /etc/os-release; test "$VERSION_CODENAME" = "$SUITE"; \
    test "$(dpkg --print-architecture)" = amd64; \
    bash /usr/local/bin/configure-apt.sh "$SUITE"; \
    apt-get -o Acquire::Retries=3 -o APT::Update::Error-Mode=any update; DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      build-essential ca-certificates ccache devscripts equivs fakeroot git lsb-release \
      pkg-config python3 rsync xz-utils; \
    rm -rf /var/lib/apt/lists/*; \
    useradd --create-home --shell /bin/bash builder
COPY scripts/adapt-legacy.py /usr/local/bin/
COPY scripts/build-in-container.sh scripts/verify-packages.sh /usr/local/bin/
RUN chmod 0755 /usr/local/bin/build-in-container.sh /usr/local/bin/verify-packages.sh
ENTRYPOINT ["/usr/local/bin/build-in-container.sh"]
