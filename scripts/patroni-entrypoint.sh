#!/bin/bash
set -e

DATA_DIR="/var/lib/postgresql/data"
mkdir -p "$DATA_DIR"
chown postgres:postgres "$DATA_DIR"
chmod 0700 "$DATA_DIR"

mkdir -p /run/postgresql
chown postgres:postgres /run/postgresql

exec gosu postgres "$@"
