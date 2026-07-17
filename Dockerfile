FROM ongres/patroni:v4.0.4-pg16.6-build-6.39

USER root

RUN set -eux; \
    arch="$(uname -m)"; \
    case "$arch" in \
        x86_64) gosuUrl='https://github.com/tianon/gosu/releases/download/1.19/gosu-amd64' ;; \
        aarch64|arm64) gosuUrl='https://github.com/tianon/gosu/releases/download/1.19/gosu-arm64' ;; \
        *) echo >&2 "error: unsupported architecture '$arch'"; exit 1 ;; \
    esac; \
    curl -fsSL -o /usr/local/bin/gosu "$gosuUrl"; \
    chmod +x /usr/local/bin/gosu; \
    gosu --version

COPY scripts/patroni-entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh

ENTRYPOINT ["/entrypoint.sh"]
CMD ["patroni", "/etc/patroni.yml"]
