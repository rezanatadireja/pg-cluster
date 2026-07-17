# PostgreSQL Cluster — pg_auto_failover (arm64 Native)

PostgreSQL 16 HA cluster dengan **pg_auto_failover** v2.2 — native arm64 build dari source, auto-failover tanpa dependency eksternal (tanpa etcd/Patroni).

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
- **PostgreSQL 16**: streaming replication (async) via pgautofailover_replicator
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

> Image di-build native untuk `linux/arm64` dari source — `pg_auto_failover` v2.2 di atas PostgreSQL 16. Berjalan native di Apple Silicon tanpa emulasi QEMU.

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

> Server target bisa `linux/arm64` atau `linux/amd64` — build otomatis menyesuaikan platform Docker.

## Komponen

| Komponen | Image | Peran |
|----------|-------|-------|
| Monitor | pg-auto-failover:pg16-arm64 (build dari source) | Coordinator cluster, health check, failover decision |
| Node | pg-auto-failover:pg16-arm64 (build dari source) | PostgreSQL 16 + pgautofailover extension |
| pgAdmin | dpage/pgadmin4:latest | Management UI (opsional) |

## Perbandingan dengan Alternatif

| Fitur | Streaming Replication + Manual | Patroni + etcd | pg_auto_failover |
|-------|-------------------------------|----------------|-----------------|
| **Failover** | Manual | **Otomatis** | **Otomatis** |
| **Dependency** | None | etcd (3 node ideal) | **None** (built-in) |
| **Setup** | Sederhana | Kompleks | **Sederhana** |
| **PG Version** | 16 | 16 | **16** (v2.2, build source) |
| **Arm64 Support** | ✓ | ✓ | **✓** (native) |

## Catatan

- pg_auto_failover v2.2 menggunakan **PostgreSQL 16**, di-build native dari source via Dockerfile
- Image di-build untuk **linux/arm64** native — tanpa emulasi QEMU di Apple Silicon
- Auth: `trust` untuk seluruh Docker network (dev setup). Untuk production, gunakan `scram-sha-256` + SSL
- Superuser: `docker` (bukan `postgres`)
- Monitor berisi metadata cluster di database `pg_auto_failover`
- Aplikasi connect ke primary via port yang ter-expose (default :5434)
- Untuk connection pooling di production, tambahkan PgBouncer atau HAProxy
