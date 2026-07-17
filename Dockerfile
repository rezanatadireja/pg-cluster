ARG PGVERSION=16

# ============ BUILDER ============
FROM postgres:${PGVERSION}-bookworm AS builder
ARG PGVERSION

RUN apt-get update && \
    apt-get install -y --no-install-recommends \
        build-essential \
        git \
        ca-certificates \
        libssl-dev \
        libkrb5-dev \
        libselinux1-dev \
        libzstd-dev \
        liblz4-dev \
        libxslt1-dev \
        libpam0g-dev \
        zlib1g-dev \
        libreadline-dev \
        postgresql-server-dev-${PGVERSION} \
    && rm -rf /var/lib/apt/lists/*

RUN git clone --depth 1 --branch v2.2 https://github.com/hapostgres/pg_auto_failover.git /src

WORKDIR /src

ENV PG_CONFIG=/usr/lib/postgresql/${PGVERSION}/bin/pg_config

RUN make -s clean && make -s install -j$(nproc)

# ============ RUNTIME ============
FROM postgres:${PGVERSION}-bookworm
ARG PGVERSION

COPY --from=builder /usr/lib/postgresql/${PGVERSION}/lib/pgautofailover.so /usr/lib/postgresql/${PGVERSION}/lib/
COPY --from=builder /usr/share/postgresql/${PGVERSION}/extension/pgautofailover* /usr/share/postgresql/${PGVERSION}/extension/
COPY --from=builder /usr/lib/postgresql/${PGVERSION}/bin/pg_autoctl /usr/local/bin/

RUN export DEBIAN_FRONTEND=noninteractive \
    && apt-get update \
    && apt-get install -y --no-install-recommends \
        sudo \
        libncurses6 \
    && rm -rf /var/lib/apt/lists/* \
    && (userdel postgres 2>/dev/null || true) && (groupdel postgres 2>/dev/null || true) \
    && groupadd -g 999 docker \
    && adduser docker --uid 999 --gid 999 --home /var/lib/postgres \
        --disabled-password --gecos "" \
    && usermod -aG sudo docker \
    && mkdir -p /var/lib/postgres \
    && chown docker:docker /var/lib/postgres

USER docker
ENV PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/usr/lib/postgresql/${PGVERSION}/bin
ENV PGDATA=/var/lib/postgresql/data
