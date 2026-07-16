# PostgreSQL Cluster — 1 Primary + 2 Replicas

PostgreSQL 16 cluster dengan streaming replication, siap deploy via **Docker Compose** atau **Dokploy**.

## Arsitektur

```
                    ┌──────────────────┐
                    │   postgres-primary│  :5432 (read-write)
                    │   wal_level=logical│
                    └────────┬─────────┘
                             │
              ┌──────────────┼──────────────┐
              │              │              │
     ┌────────▼──────┐ ┌────▼─────────┐ ┌──▼──────────┐
     │postgres-replica│ │postgres-replica│
     │   -1  :5433    │ │   -2  :5434    │
     │  read-only     │ │  read-only     │
     └────────────────┘ └────────────────┘
```

- **Primary**: read-write, menerima koneksi dari aplikasi
- **Replica**: read-only (hot standby), untuk read scaling / backup
- **Replikasi**: asynchronous streaming replication via WAL

## Prerequisites

- Docker & Docker Compose (atau Dokploy)
- PostgreSQL client (`psql`) untuk testing

## Quick Start

```bash
# Clone & masuk direktori
git clone <repo-url> cluster-pg
cd cluster-pg

# Buat environment file
cp .env.example .env
# Edit password di .env sesuai keinginan

# Build & start cluster
docker compose up -d --build

# Cek status
docker compose ps

# Test: buat table di primary
docker exec postgres-primary psql -U postgres -d appdb -c "
  CREATE TABLE IF NOT EXISTS ping (ts timestamptz DEFAULT now());
  INSERT INTO ping DEFAULT VALUES;
  SELECT * FROM ping;
"

# Test: baca dari replica
docker exec postgres-replica-1 psql -U postgres -d appdb -c "SELECT * FROM ping;"
```

## Testing Cluster

### 1. Status Container
```bash
docker compose ps
```

### 2. Koneksi ke Primary (read-write)
```bash
docker exec postgres-primary psql -U postgres -d appdb
```
Atau dari luar via host port:
```bash
psql -h localhost -p 5432 -U postgres -d appdb
```

### 3. Koneksi ke Replica (read-only)
```bash
docker exec postgres-replica-1 psql -U postgres -d appdb
# atau via port host
psql -h localhost -p 5433 -U postgres -d appdb
```

### 4. Test Replikasi Data
```bash
# Buat table & insert di primary
docker exec postgres-primary psql -U postgres -d appdb -c "
  CREATE TABLE IF NOT EXISTS users (
    id serial primary key,
    name text,
    created_at timestamptz default now()
  );
  INSERT INTO users (name) VALUES ('Alice'), ('Bob');
"

# Cek di replica-1 — data harus sama
docker exec postgres-replica-1 psql -U postgres -d appdb -c "SELECT * FROM users;"

# Cek di replica-2
docker exec postgres-replica-2 psql -U postgres -d appdb -c "SELECT * FROM users;"
```

### 5. Verifikasi Streaming Replication
```bash
# Dari primary — lihat 2 WAL sender (satu per replica)
docker exec postgres-primary psql -U postgres -c "
  SELECT client_addr, state, sync_state, replay_lag
  FROM pg_stat_replication;
"

# Dari replica — cek status WAL receiver
docker exec postgres-replica-1 psql -U postgres -c "
  SELECT status, receiver_lsn, last_sent_lsn
  FROM pg_stat_wal_receiver;
"
```

### 6. Test Read-Only di Replica (harus error)
```bash
# Insert ke replica harus ditolak
docker exec postgres-replica-1 psql -U postgres -d appdb -c "
  INSERT INTO users (name) VALUES ('Eve');
"
# Output: ERROR:  cannot execute INSERT in a read-only transaction
```

### 7. One-liner Lengkap
```bash
docker compose ps && \
docker exec postgres-primary psql -U postgres -d appdb -c "CREATE TABLE IF NOT EXISTS ping (ts timestamptz default now()); INSERT INTO ping DEFAULT VALUES; SELECT * FROM ping;" && \
docker exec postgres-replica-1 psql -U postgres -d appdb -c "SELECT * FROM ping;" && \
docker exec postgres-replica-2 psql -U postgres -d appdb -c "SELECT * FROM ping;" && \
echo "✅ Replication OK"
```

## Environment Variables

| Variable | Default | Description |
|----------|---------|-------------|
| `POSTGRES_USER` | postgres | Superuser |
| `POSTGRES_PASSWORD` | changeme | Superuser password |
| `POSTGRES_DB` | appdb | Default database |
| `REPLICATION_USER` | replicator | User untuk streaming replication |
| `REPLICATION_PASSWORD` | replicator_changeme | Password replicator |
| `PRIMARY_HOST` | postgres-primary | Hostname primary (dari replica) |
| `PRIMARY_PORT` | 5432 | Port primary |
| `REPLICA_1_PORT` | 5433 | Exposed port replica-1 |
| `REPLICA_2_PORT` | 5434 | Exposed port replica-2 |

## Port Mapping

| Service | Internal | External (host) |
|---------|----------|-----------------|
| postgres-primary | 5432 | 5432 |
| postgres-replica-1 | 5432 | 5433 |
| postgres-replica-2 | 5432 | 5434 |

## Cara Kerja Replikasi

### Primary
1. Container start, entrypoint PostgreSQL jalan → initdb
2. Script `setup-primary.sh` dijalankan otomatis:
   - Membuat role `replicator` dengan REPLICATION LOGIN
   - `ALTER SYSTEM SET` parameter WAL (`wal_level=logical`, `max_wal_senders=5`, dll)
   - Menambahkan `pg_hba.conf` agar replicator bisa connect dari mana saja

### Replica
1. Container start, `setup-replica.sh` dijalankan via `command` di docker-compose
2. Script menunggu primary ready (`pg_isready`)
3. `pg_basebackup` mengambil snapshot data dari primary
4. File `standby.signal` dibuat → PostgreSQL start sebagai hot standby
5. `postgresql.auto.conf` diisi `primary_conninfo` → koneksi streaming otomatis

## Failover (Manual)

Jika primary mati, salah satu replica bisa di-promote menjadi primary:

```bash
# Promote replica-1 menjadi primary baru
docker exec postgres-replica-1 psql -U postgres -c "SELECT pg_promote();"

# Update aplikasi untuk connect ke replica-1 (port 5433)
# Hentikan replica-2, rebuild ulang dari primary baru
```

## Deployment ke Dokploy

### Opsi 1: Dockerfile (langsung dari GitHub)

Dokploy bisa build langsung dari Dockerfile di repo:

1. **Push ke GitHub**
2. **Buat project baru di Dokploy**
   - Pilih **Dockerfile** sebagai tipe deployment
   - Connect ke GitHub repo
   - Root directory: `/`
   - Build: Dockerfile
3. **Set Environment Variables** di Dashboard Dokploy
4. **Set Health Check**: `/`

Dokploy akan otomatis:
- Clone repo → build Docker image → deploy container
- Pasang persistent volume untuk data

### Opsi 2: Docker Compose

1. **Push ke GitHub**
2. **Buat project di Dokploy → pilih Docker Compose**
3. Dokploy akan baca `docker-compose.yml` dan deploy 3 service
4. Pastikan volume persistent sudah dikonfigurasi di Dokploy

### Opsi 3: CI/CD + Registry

Untuk production, build image via GitHub Actions, push ke registry (Docker Hub / GHCR), lalu Dokploy pull image:

```
[Push] → GitHub Actions → Build image → Push ke Registry → Dokploy deploy
```

## CI/CD

### GitHub Actions (build & push ke registry)

```yaml
name: Build and Push
on:
  push:
    branches: [main]

jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - name: Build & Push
        run: |
          docker build -t ghcr.io/${{ github.repository }}:latest .
          docker push ghcr.io/${{ github.repository }}:latest
```

Di Dokploy, set image ke `ghcr.io/username/cluster-pg:latest`, dan Dokploy akan auto-deploy tiap ada image baru (atau via webhook).

## Catatan

- **Jangan expose port 5432 langsung ke publik** tanpa firewall/SSL
- Untuk production, gunakan **synchronous replication** jika zero-data-loss diperlukan
- Monitoring: pasang `pg_stat_replication` query atau Grafana
