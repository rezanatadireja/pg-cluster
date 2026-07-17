# PostgreSQL Cluster — Patroni + etcd

PostgreSQL 16 HA cluster dengan **Patroni** (auto-failover) dan **etcd** (distributed consensus).

## Arsitektur

```
                    ┌──────────────────┐
                    │       etcd        │  DCS (distributed consensus)
                    │     :2379/2380    │
                    └────────┬─────────┘
                             │
         ┌───────────────────┼───────────────────┐
         │                   │                   │
  ┌──────▼──────┐    ┌──────▼──────┐    ┌──────▼──────┐
  │   patroni1  │    │   patroni2  │    │   patroni3  │
  │   pg1       │    │   pg2       │    │   pg3       │
  │  Leader/    │    │  Replica    │    │  Replica    │
  │  Replica    │    │             │    │             │
  │  :5432      │    │  :5433      │    │  :5434      │
  │  :8008      │    │  :8009      │    │  :8010      │
  └─────────────┘    └─────────────┘    └─────────────┘
```

- **Patroni**: manage PostgreSQL HA — auto-failover, health check, leader election
- **etcd**: distributed configuration store (DCS) — menyimpan state cluster
- **PostgreSQL 16**: streaming replication (asynchronous)
- **Auto-failover**: jika leader mati, replica terpromosi jadi leader otomatis

## Prerequisites

- Docker & Docker Compose

## Quick Start

```bash
# Clone & masuk direktori
git clone <repo-url> cluster-pg
cd cluster-pg

# Build & start cluster
docker compose up -d --build

# Cek status cluster
docker compose ps

# Cek leader & replica via patronictl
docker exec patroni1 patronictl -c /etc/patroni.yml list
```

## Port Mapping

| Service | PostgreSQL | Patroni REST API |
|---------|-----------|-----------------|
| patroni1 | :5432 | :8008 |
| patroni2 | :5433 | :8009 |
| patroni3 | :5434 | :8010 |

## Testing Cluster

### 1. Test Replikasi Data

```bash
# Cari tahu siapa leader
docker exec patroni1 patronictl -c /etc/patroni.yml list

# Write ke leader (contoh: patroni1)
docker exec patroni1 psql -U postgres -c "
  CREATE TABLE IF NOT EXISTS users (
    id serial primary key,
    name text,
    created_at timestamptz default now()
  );
  INSERT INTO users (name) VALUES ('Alice'), ('Bob');
"

# Read dari replica
docker exec patroni2 psql -U postgres -c "SELECT * FROM users;"
docker exec patroni3 psql -U postgres -c "SELECT * FROM users;"
```

### 2. Test Auto-Failover

```bash
# Matikan leader
docker compose stop patroni1

# Tunggu ~30 detik (TTL), cek siapa leader baru
sleep 30
docker exec patroni2 patronictl -c /etc/patroni.yml list

# Start kembali node mati — otomatis join sebagai replica
docker compose start patroni1
sleep 10
docker exec patroni1 patronictl -c /etc/patroni.yml list
```

### 3. Cek Status Cluster

```bash
# Via patronictl
docker exec patroni1 patronictl -c /etc/patroni.yml list

# Via REST API
curl -s http://localhost:8008/leader
curl -s http://localhost:8008/cluster

# Via psql di leader
docker exec patroni1 psql -U postgres -c "
  SELECT client_addr, state, sync_state, replay_lag
  FROM pg_stat_replication;
"
```

## Environment Variables

Semua konfigurasi ada di file `config/patroni/patroni{1,2,3}.yml`.

| File | Node |
|------|------|
| `config/patroni/patroni1.yml` | pg1 (patroni1) |
| `config/patroni/patroni2.yml` | pg2 (patroni2) |
| `config/patroni/patroni3.yml` | pg3 (patroni3) |

### Key Config Parameters

| Parameter | Description |
|-----------|-------------|
| `scope` | Cluster name |
| `name` | Node name |
| `etcd3.host` | etcd endpoint |
| `postgresql.data_dir` | Data directory |
| `postgresql.authentication.replication` | Replication credentials |
| `postgresql.authentication.superuser` | Superuser credentials |
| `bootstrap.dcs.ttl` | Leader TTL in seconds (default: 30) |
| `bootstrap.dcs.loop_wait` | Loop interval in seconds (default: 10) |
| `bootstrap.dcs.retry_timeout` | Retry timeout in seconds (default: 10) |

## Deployment ke Dokploy

1. **Push ke GitHub**
2. Di Dokploy, buat project baru dengan tipe **Docker Compose**
3. Connect ke GitHub repo
4. Dokploy akan build image dan deploy 4 container (etcd + 3 patroni)
5. Set persistent volumes untuk data:
   - `pg1-data` → `/var/lib/postgresql/data`
   - `pg2-data` → `/var/lib/postgresql/data`
   - `pg3-data` → `/var/lib/postgresql/data`
   - `etcd-data` → `/etcd-data`

## Komponen

| Komponen | Image | Peran |
|----------|-------|-------|
| `etcd` | gcr.io/etcd-development/etcd:v3.5.14 | Distributed consensus store |
| `patroni` | cluster-pg-patroni (custom) | PostgreSQL HA manager |
| `gosu` | — | Step-down dari root ke postgres user |

### Custom Dockerfile

Patroni dijalankan dari image custom (`Dockerfile`) yang extends `ongres/patroni:v4.0.4-pg16.6-build-6.39`:
- Install `gosu` untuk drop privileges
- Entrypoint untuk setup direktori & permission
- Patroni dikonfigurasi via YAML file

## Perbandingan dengan Streaming Replication Manual

| Fitur | Streaming Replication (sebelumnya) | Patroni (sekarang) |
|-------|-----------------------------------|-------------------|
| **Failover** | Manual (`SELECT pg_promote()`) | **Otomatis** |
| **Health check** | Docker healthcheck | Patroni + etcd |
| **Rebuild replica** | Manual (hapus volume, restart) | **Otomatis** via `pg_rewind` / `pg_basebackup` |
| **Dependency** | Hanya PostgreSQL | Patroni + etcd |
| **CARA KERJA** | Sederhana | Lebih kompleks tapi HA-ready |

## Catatan

- etcd hanya 1 node (untuk dev). Untuk production, minimal 3 node etcd
- Gunakan `patronictl` untuk operasional cluster (restart, reinit, switchover)
- Monitoring: Patroni REST API di port `8008`, `8009`, `8010`
