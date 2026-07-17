# PostgreSQL Cluster — pg_auto_failover

PostgreSQL 15 HA cluster dengan **pg_auto_failover** — extension untuk auto-failover PostgreSQL tanpa dependency eksternal (tanpa etcd/Patroni).

## Arsitektur

```
                         ┌──────────────────┐
                         │    pgaf-monitor   │  Monitor (coordinator)
                         │   autoctl_node    │  :5432
                         └────────┬─────────┘
                                  │
          ┌───────────────────────┼───────────────────────┐
          │                       │                       │
   ┌──────▼──────┐       ┌───────▼──────┐       ┌───────▼──────┐
   │  pgaf-node1 │       │  pgaf-node2  │       │  pgaf-node3  │
   │   Standby   │       │   Primary    │       │   Standby    │
   │   :5433     │       │   :5434      │       │   :5435      │
   └─────────────┘       └──────────────┘       └──────────────┘
```

- **pg_auto_failover**: extension PostgreSQL untuk monitor, auto-failover, dan rejoin
- **Monitor**: coordinator cluster — track health, tentukan primary, trigger failover
- **PostgreSQL 15**: streaming replication (async) via pgautofailover_replicator
- **Auto-failover**: jika primary mati, monitor promosi standby dengan data terlengkap
- **Auto-rejoin**: node mati yang kembali otomatis join sebagai standby

## Prerequisites

- Docker & Docker Compose (with Compose V2)

## Quick Start

```bash
# Clone & masuk direktori
git clone <repo-url> cluster-pg
cd cluster-pg

# Set password (optional — edit .env)
cp .env.example .env

# Start cluster
docker compose up -d

# Cek status cluster via monitor
docker exec pgaf-monitor su docker -c "pg_autoctl show state --pgdata /var/lib/postgresql/data"
```

> Note: image `citusdata/pg_auto_failover:v2.0-pg15` hanya support `linux/amd64`. Di Apple Silicon (arm64) berjalan via emulasi QEMU (lebih lambat tapi fungsional).

## Port Mapping

| Service | Container | Host Port | Fungsi |
|---------|-----------|-----------|--------|
| pgaf-monitor | :5432 | :5432 | Monitor (coordinator) |
| pgaf-node1 | :5432 | :5433 | PostgreSQL node 1 |
| pgaf-node2 | :5432 | :5434 | PostgreSQL node 2 |
| pgaf-node3 | :5432 | :5435 | PostgreSQL node 3 |
| pgaf-pgadmin | :80 | :5050 | pgAdmin management UI |

## Superuser Credentials

- **User**: `docker` (default superuser, bukan `postgres`)
- **Auth**: `trust` untuk local socket & seluruh Docker network (`172.0.0.0/8`)
- Password tidak diperlukan di dev setup

## Testing Cluster

### 1. Test Replikasi Data

```bash
# Cari primary saat ini
docker exec pgaf-monitor su docker -c "pg_autoctl show state --pgdata /var/lib/postgresql/data"

# Write ke primary — gunakan dari dalam container via local socket
docker exec pgaf-node2 su docker -c "psql -U docker -d appdb -c \"
  CREATE TABLE IF NOT EXISTS users (
    id serial primary key,
    name text,
    created_at timestamptz default now()
  );
  INSERT INTO users (name) VALUES ('Alice'), ('Bob');
\""

# Read dari standby
docker exec pgaf-node1 su docker -c "psql -U docker -d appdb -c 'SELECT * FROM users;'"
docker exec pgaf-node3 su docker -c "psql -U docker -d appdb -c 'SELECT * FROM users;'"

# Remote access (dari host atau container lain)
psql -h localhost -p 5434 -U docker -d appdb -c "SELECT * FROM users;"
```

### 2. Test Auto-Failover

```bash
# Matikan primary (ganti pgaf-node2 jika berbeda)
docker stop pgaf-node2

# Tunggu failover (~20-30 detik)
sleep 30
docker exec pgaf-monitor su docker -c "pg_autoctl show state --pgdata /var/lib/postgresql/data"
# node_2 atau node_3 akan naik jadi primary (timeline 2)

# Start kembali node mati — otomatis rejoin sebagai standby
docker start pgaf-node2
sleep 20
docker exec pgaf-monitor su docker -c "pg_autoctl show state --pgdata /var/lib/postgresql/data"
# node_1 kembali sebagai secondary
```

### 3. Cek Status Cluster

```bash
# Via pg_autoctl
docker exec pgaf-monitor su docker -c "pg_autoctl show state --pgdata /var/lib/postgresql/data"

# Via psql di monitor
docker exec pgaf-monitor su docker -c "psql -U docker -d pg_auto_failover -c 'SELECT * FROM pgautofailover.node;'"

# Cek replication lag
docker exec pgaf-node2 su docker -c "psql -U docker -d appdb -c \"
  SELECT client_addr, state, sync_state,
         pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn) AS lag_bytes
  FROM pg_stat_replication;
\""
```

## Deployment ke Dokploy

1. **Push ke GitHub**
2. Di Dokploy, buat project baru tipe **Docker Compose**
3. Connect ke GitHub repo
4. Dokploy akan deploy 5 container (monitor + 3 node + pgadmin)
5. Set persistent volumes untuk data:
   - `monitor-data` → `/var/lib/postgresql/data`
   - `node1-data` → `/var/lib/postgresql/data`
   - `node2-data` → `/var/lib/postgresql/data`
   - `node3-data` → `/var/lib/postgresql/data`

> Pastikan server target adalah `linux/amd64`. Jika arm64, gunakan image multi-arch atau build dari source.

## Komponen

| Komponen | Image | Peran |
|----------|-------|-------|
| Monitor | citusdata/pg_auto_failover:v2.0-pg15 | Coordinator cluster, health check, failover decision |
| Node | citusdata/pg_auto_failover:v2.0-pg15 | PostgreSQL 15 + pgautofailover extension |
| pgAdmin | dpage/pgadmin4:latest | Management UI (opsional) |

## Perbandingan dengan Alternatif

| Fitur | Streaming Replication + Manual | Patroni + etcd | pg_auto_failover |
|-------|-------------------------------|----------------|-----------------|
| **Failover** | Manual | **Otomatis** | **Otomatis** |
| **Dependency** | None | etcd (3 node ideal) | **None** (built-in) |
| **Setup** | Sederhana | Kompleks | **Sederhana** |
| **PG Version** | 16 | 16 | **15** (v2.0) |
| **Arm64 Support** | ✓ | ✓ | **✗** (emulasi) |

## Catatan

- pg_auto_failover v2.0 menggunakan **PostgreSQL 15** (belum support PG16)
- Image hanya `linux/amd64` — di arm64 berjalan via emulasi (QEMU), ~2-5x lebih lambat
- Auth: `trust` untuk seluruh Docker network (dev setup). Untuk production, gunakan `scram-sha-256` + SSL
- Superuser: `docker` (bukan `postgres`)
- Monitor berisi metadata cluster di database `pg_auto_failover`
- Aplikasi connect ke primary via port yang ter-expose (default :5434)
- Untuk connection pooling di production, tambahkan PgBouncer atau HAProxy
