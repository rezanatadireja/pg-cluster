#!/bin/bash
set -e

if [ "$PG_ROLE" != "replica" ]; then
  return 0 2>/dev/null || exit 0
fi

PGDATA="${PGDATA:-/var/lib/postgresql/data}"

if [ -f "$PGDATA/PG_VERSION" ]; then
  echo "Data directory already initialized, skipping pg_basebackup"
  return 0 2>/dev/null || exit 0
fi

export PGSSLMODE=disable

until pg_isready -h "$PRIMARY_HOST" -p "${PRIMARY_PORT:-5432}" -U "$REPLICATION_USER"; do
  echo "Waiting for primary ($PRIMARY_HOST:$PRIMARY_PORT) to be ready..."
  sleep 2
done

echo "Running pg_basebackup from $PRIMARY_HOST:$PRIMARY_PORT..."
PGPASSWORD="$REPLICATION_PASSWORD" pg_basebackup \
  -h "$PRIMARY_HOST" \
  -p "${PRIMARY_PORT:-5432}" \
  -U "$REPLICATION_USER" \
  -D "$PGDATA" \
  -Fp \
  -Xs \
  -P -v

touch "$PGDATA/standby.signal"

cat > "$PGDATA/postgresql.auto.conf" <<EOF
primary_conninfo = 'host=$PRIMARY_HOST port=${PRIMARY_PORT:-5432} user=$REPLICATION_USER password=$REPLICATION_PASSWORD sslmode=disable'
EOF

echo "Replica setup complete"
