FROM postgres:16

COPY scripts/setup-primary.sh /docker-entrypoint-initdb.d/setup-primary.sh
COPY scripts/setup-replica.sh /usr/local/bin/setup-replica.sh

RUN chmod +x /usr/local/bin/setup-replica.sh

HEALTHCHECK --interval=10s --timeout=5s --retries=5 \
  CMD pg_isready -U ${POSTGRES_USER:-postgres}
