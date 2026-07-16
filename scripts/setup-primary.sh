#!/bin/bash
set -e

if [ "$PG_ROLE" != "primary" ]; then
  exit 0
fi

PGDATA="${PGDATA:-/var/lib/postgresql/data}"

psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" <<-EOSQL
  DO \$\$
  BEGIN
    IF NOT EXISTS (SELECT FROM pg_catalog.pg_roles WHERE rolname = '${REPLICATION_USER}') THEN
      CREATE ROLE ${REPLICATION_USER} WITH REPLICATION LOGIN PASSWORD '${REPLICATION_PASSWORD}';
    END IF;
  END
  \$\$;
EOSQL

cat >> "$PGDATA/pg_hba.conf" <<-EOF

host replication ${REPLICATION_USER} 0.0.0.0/0 md5
host all ${REPLICATION_USER} 0.0.0.0/0 md5
EOF

psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" <<-EOSQL
  ALTER SYSTEM SET wal_level = 'logical';
  ALTER SYSTEM SET max_wal_senders = 5;
  ALTER SYSTEM SET wal_keep_size = '256MB';
  ALTER SYSTEM SET max_replication_slots = 5;
  ALTER SYSTEM SET hot_standby = 'on';
  ALTER SYSTEM SET listen_addresses = '*';
EOSQL
